import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'export.dart';
import 'scanner.dart';

void main() => runApp(MaterialApp(
    title: 'Brother Scanner',
    theme: ThemeData(colorSchemeSeed: const Color(0xff185c55)),
    home: const ScanScreen()));

enum Stage { setup, fronts, reload, preview }

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final address = TextEditingController();
  Scanner? scanner;
  Directory? session;
  List<File> fronts = [];
  List<File> pages = [];
  Stage stage = Stage.setup;
  ScanMode mode = ScanMode.color;
  int dpi = 300;
  int count = 0;
  bool busy = false;
  bool scanning = false;
  bool duplex = false;
  bool rotate = false;
  String? error;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((preferences) {
      if (mounted && address.text.isEmpty) {
        address.text = preferences.getString('scannerAddress') ?? '';
      }
    });
  }

  @override
  void dispose() {
    scanner?.close();
    address.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() { busy = true; error = null; });
    try {
      await operation();
    } catch (failure) {
      if (mounted) setState(() => error = failure.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() { busy = false; scanning = false; });
    }
  }

  List<int> get dpiOptions => (scanner?.resolutions[mode]?.toList() ?? [])..sort();

  void selectDpi() {
    final options = dpiOptions;
    dpi = options.reduce((a, b) => (a - 300).abs() <= (b - 300).abs() ? a : b);
  }

  Future<void> connect() async {
    final input = address.text.trim();
    final candidate = Scanner(input);
    try {
      await candidate.connect();
      if (!mounted) {
        candidate.close();
        return;
      }
      scanner?.close();
      setState(() {
        scanner = candidate;
        mode = candidate.resolutions.keys.first;
        selectDpi();
      });
      await (await SharedPreferences.getInstance()).setString('scannerAddress', input);
    } catch (_) {
      if (scanner != candidate) candidate.close();
      rethrow;
    }
  }

  Future<void> reset() async {
    final previous = session;
    if (previous != null && await previous.exists()) await previous.delete(recursive: true);
    if (!mounted) return;
    setState(() {
      session = null;
      fronts = [];
      pages = [];
      stage = Stage.setup;
      duplex = false;
      rotate = false;
    });
  }

  Future<void> scan({required bool back}) async {
    final device = scanner!;
    if (!back) {
      await reset();
      final temp = await getTemporaryDirectory();
      session = await temp.createTemp('brother-scan-');
    }
    final folder = Directory('${session!.path}/${back ? 'backs' : 'fronts'}');
    if (await folder.exists()) await folder.delete(recursive: true);
    await folder.create();
    if (!mounted) return;
    setState(() { count = 0; scanning = true; });
    final captured = await device.scan(folder, mode, dpi, (value) {
      if (mounted) setState(() => count = value);
    });
    if (!mounted) return;
    if (back) {
      final ordered = interleave(fronts, captured);
      setState(() { pages = ordered; duplex = true; stage = Stage.preview; });
    } else {
      setState(() { fronts = captured; stage = Stage.fronts; });
    }
  }

  void previewFronts() => setState(() {
    pages = fronts;
    duplex = false;
    stage = Stage.preview;
  });

  Future<void> save(OutputFormat format) async {
    final selectedPages = List<File>.of(pages);
    final selectedDpi = dpi;
    final mono = mode == ScanMode.mono;
    final rotateBacks = duplex && rotate;
    final bytes = await Isolate.run(() =>
        exportPages(selectedPages, format, selectedDpi, mono, rotateBacks));
    final extension = format != OutputFormat.pdf && pages.length > 1 ? 'zip' : format.name;
    final path = await FilePicker.platform.saveFile(
        fileName: 'scan.$extension', bytes: Platform.isAndroid ? bytes : null);
    if (path != null && !Platform.isAndroid) {
      await File(path).writeAsBytes(bytes, flush: true);
    }
    if (path != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Scan saved')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Brother Scanner')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(padding: const EdgeInsets.all(24), children: [
            if (stage == Stage.setup) ...[
              TextField(controller: address, enabled: !busy,
                onChanged: (_) {
                  scanner?.close();
                  setState(() => scanner = null);
                },
                decoration: const InputDecoration(
                  labelText: 'Printer IP address or eSCL URL',
                  hintText: '192.168.1.100', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: busy ? null : () => run(connect),
                  child: const Text('Connect scanner')),
              if (scanner != null) ...[
                DropdownButtonFormField<ScanMode>(value: mode,
                  decoration: const InputDecoration(labelText: 'Color mode'),
                  items: ScanMode.values.where(scanner!.resolutions.containsKey)
                      .map((m) => DropdownMenuItem(value: m, child: Text(m.label))).toList(),
                  onChanged: busy ? null : (value) => setState(() {
                    mode = value!;
                    selectDpi();
                  })),
                DropdownButtonFormField<int>(key: ValueKey(mode), value: dpi,
                  decoration: const InputDecoration(labelText: 'Resolution'),
                  items: dpiOptions.map((n) =>
                    DropdownMenuItem(value: n, child: Text('$n DPI'))).toList(),
                  onChanged: busy ? null : (value) => setState(() => dpi = value!)),
                if (mode == ScanMode.mono && scanner!.captureMode(mode, dpi) == ScanMode.gray)
                  const Text('Black & White is generated from the grayscale scan.'),
                const SizedBox(height: 24),
                const Text('Load the stack fronts face up, top edge first.'),
                FilledButton(onPressed: busy ? null : () => run(() => scan(back: false)),
                    child: const Text('Start')),
              ],
            ],
            if (stage == Stage.fronts) ...[
              Text('${fronts.length} fronts scanned. Scan the backs?'),
              FilledButton(onPressed: busy ? null : () => setState(() => stage = Stage.reload),
                  child: const Text('Scan backs')),
              OutlinedButton(onPressed: busy ? null : previewFronts,
                  child: const Text('Export fronts')),
            ],
            if (stage == Stage.reload) ...[
              Text('Reload all ${fronts.length} sheets with their backs face up. '
                  'Feed the last sheet from the front pass first, with the top edge leading.'),
              FilledButton(onPressed: busy ? null : () => run(() => scan(back: true)),
                  child: Text(error == null ? 'Go' : 'Retry backs')),
              OutlinedButton(onPressed: busy ? null : previewFronts,
                  child: const Text('Export fronts')),
            ],
            if (stage == Stage.preview) ...[
              Text('${pages.length} pages', style: Theme.of(context).textTheme.headlineSmall),
              if (duplex)
                SwitchListTile(title: const Text('Rotate backs 180°'), value: rotate,
                    onChanged: busy ? null : (value) => setState(() => rotate = value)),
              Wrap(spacing: 8, children: [
                for (final format in OutputFormat.values)
                  FilledButton(onPressed: busy ? null : () => run(() => save(format)),
                      child: Text('Save ${format.name.toUpperCase()}')),
              ]),
              const SizedBox(height: 16),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: pages.length,
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 170, mainAxisSpacing: 12, crossAxisSpacing: 12,
                    childAspectRatio: 0.72),
                itemBuilder: (_, index) => Column(children: [
                  Expanded(child: Transform.rotate(
                    angle: duplex && rotate && index.isOdd ? math.pi : 0,
                    child: Image.file(pages[index], cacheWidth: 240,
                        color: mode == ScanMode.color ? null : Colors.grey,
                        colorBlendMode: BlendMode.saturation))),
                  Text('Page ${index + 1}'),
                ]),
              ),
            ],
            if (stage != Stage.setup && !busy)
              TextButton(onPressed: () => run(reset), child: const Text('New scan')),
            if (busy) ...[
              const LinearProgressIndicator(),
              if (scanning) ...[
                Text('$count pages scanned'),
                TextButton(onPressed: () => scanner?.cancel(), child: const Text('Cancel scan')),
              ],
            ],
            if (error != null)
              Padding(padding: const EdgeInsets.only(top: 12),
                child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          ]),
        ),
      ),
    );
  }
}
