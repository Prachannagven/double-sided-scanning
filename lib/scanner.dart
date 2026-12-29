import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:xml/xml.dart';

enum ScanMode {
  color('Color', 'RGB24'),
  gray('Grayscale', 'Grayscale8'),
  mono('Black & White', 'BlackAndWhite1');

  const ScanMode(this.label, this.protocolName);
  final String label;
  final String protocolName;
}

Iterable<XmlElement> elements(XmlNode node, String name) =>
    node.descendants.whereType<XmlElement>().where((e) => e.name.local == name);

class Scanner {
  Scanner(String address) : base = _endpoint(address);
  final Uri base;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  Uri? _job;
  bool _cancelled = false;
  int width = 0;
  int height = 0;
  String format = '';
  final _nativeMono = <int>{};
  final resolutions = <ScanMode, Set<int>>{};

  static Uri _endpoint(String address) {
    final input = address.trim();
    final uri = Uri.parse(input.contains('://') ? input : 'http://$input');
    if (!['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty || uri.userInfo.isNotEmpty ||
        uri.hasQuery || uri.hasFragment) {
      throw const FormatException('Enter a printer IP address or eSCL URL.');
    }
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    return uri.replace(path: path.isEmpty ? '/eSCL/' : '$path/');
  }

  Future<HttpClientResponse> _request(String method, Uri uri, [String? body]) async {
    final request = await _client.openUrl(method, uri);
    request.followRedirects = false;
    if (body != null) {
      request.headers.contentType = ContentType('text', 'xml', charset: 'utf-8');
      request.write(body);
    }
    return request.close().timeout(const Duration(seconds: 90));
  }

  Future<XmlDocument> _xml(String resource) async {
    final response = await _request('GET', base.resolve(resource));
    final body = await response.transform(utf8.decoder)
        .join().timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw StateError('$resource returned HTTP ${response.statusCode}.');
    }
    return XmlDocument.parse(body);
  }

  Future<void> connect() async {
    final xml = await _xml('ScannerCapabilities');
    final adf = elements(xml, 'AdfSimplexInputCaps').firstOrNull;
    if (adf == null) throw StateError('The scanner did not advertise a simplex ADF.');
    int dimension(String key, int fallback) =>
        int.tryParse(elements(adf, key).firstOrNull?.innerText ?? '') ?? fallback;
    width = dimension('MaxWidth', 2550);
    height = dimension('MaxHeight', 3508);
    final profiles = elements(adf, 'SettingProfile').toList();
    final supported = profiles.isEmpty ? [adf] : profiles;
    for (final candidate in ['image/png', 'image/jpeg']) {
      final options = <ScanMode, Set<int>>{};
      for (final profile in supported) {
        final formats = [...elements(profile, 'DocumentFormat'),
          ...elements(profile, 'DocumentFormatExt')].map((e) => e.innerText.trim());
        if (!formats.contains(candidate)) continue;
        final modes = elements(profile, 'ColorMode').map((e) => e.innerText.trim());
        final dpi = <int>{};
        for (final resolution in elements(profile, 'DiscreteResolution')) {
          final x = int.tryParse(elements(resolution, 'XResolution').firstOrNull?.innerText ?? '');
          final y = int.tryParse(elements(resolution, 'YResolution').firstOrNull?.innerText ?? '');
          if (x != null && x > 0 && x == y) dpi.add(x);
        }
        for (final mode in ScanMode.values.where((mode) => modes.contains(mode.protocolName))) {
          if (dpi.isNotEmpty) options.putIfAbsent(mode, () => {}).addAll(dpi);
        }
      }
      if (options.isNotEmpty &&
          (format.isEmpty || options.length > resolutions.length)) {
        format = candidate;
        resolutions
          ..clear()
          ..addAll(options);
      }
    }
    if (resolutions.isEmpty) throw StateError('No supported ADF image settings were advertised.');
    _nativeMono.addAll(resolutions[ScanMode.mono] ?? const <int>{});
    if (resolutions[ScanMode.gray] case final gray?) {
      resolutions.putIfAbsent(ScanMode.mono, () => {}).addAll(gray);
    }
  }

  ScanMode captureMode(ScanMode mode, int dpi) {
    if (mode == ScanMode.mono && !_nativeMono.contains(dpi)) {
      return ScanMode.gray;
    }
    return mode;
  }

  Future<List<File>> scan(Directory directory, ScanMode mode, int dpi,
      void Function(int) progress) async {
    _cancelled = false;
    final pages = <File>[];
    final acquisitionMode = captureMode(mode, dpi);
    final ticket = '''<?xml version="1.0" encoding="UTF-8"?>
<scan:ScanSettings xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03"
 xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
 <pwg:Version>2.0</pwg:Version>
 <pwg:ScanRegions><pwg:ScanRegion>
 <pwg:ContentRegionUnits>escl:ThreeHundredthsOfInches</pwg:ContentRegionUnits>
 <pwg:XOffset>0</pwg:XOffset><pwg:YOffset>0</pwg:YOffset>
 <pwg:Width>$width</pwg:Width><pwg:Height>$height</pwg:Height>
 </pwg:ScanRegion></pwg:ScanRegions>
 <pwg:InputSource>Feeder</pwg:InputSource><scan:Duplex>false</scan:Duplex>
 <scan:ColorMode>${acquisitionMode.protocolName}</scan:ColorMode>
 <scan:XResolution>$dpi</scan:XResolution><scan:YResolution>$dpi</scan:YResolution>
 <pwg:DocumentFormat>$format</pwg:DocumentFormat>
 <scan:DocumentFormatExt>$format</scan:DocumentFormatExt>
</scan:ScanSettings>''';
    try {
      final response = await _request('POST', base.resolve('ScanJobs'), ticket);
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>().timeout(const Duration(seconds: 10));
      if (response.statusCode != 201 || location == null) {
        throw StateError('Could not start ADF scan (HTTP ${response.statusCode}). Check paper and scanner status.');
      }
      final job = base.resolve(location);
      if (job.origin != base.origin || !job.path.startsWith('${base.path}ScanJobs/')) {
        throw StateError('The scanner returned an invalid job URL.');
      }
      _job = job;
      final next = job.replace(path: '${job.path.replaceFirst(RegExp(r'/+$'), '')}/NextDocument');
      while (!_cancelled) {
        final page = await _request('GET', next);
        if (page.statusCode != 200) {
          await page.drain<void>().timeout(const Duration(seconds: 10));
          if (_cancelled) break;
          if (page.statusCode == 404 || page.statusCode == 410) {
            final status = await _xml('ScannerStatus');
            final states = elements(status, 'AdfState').map((e) => e.innerText.toLowerCase());
            if (states.any((value) => value.contains('jam') ||
                value.contains('cover') || value.contains('misfeed'))) {
              throw StateError('Check the feeder for a paper jam or open cover.');
            }
            if (pages.isNotEmpty) return pages;
            throw StateError('No sheets scanned. Load the ADF and try again.');
          }
          throw StateError('ADF scan interrupted (HTTP ${page.statusCode}).');
        }
        final file = File('${directory.path}/${pages.length}.scan');
        final output = file.openWrite();
        try {
          await output.addStream(page.timeout(const Duration(seconds: 45)));
        } finally {
          await output.close();
        }
        pages.add(file);
        progress(pages.length);
      }
      throw StateError('Scan cancelled.');
    } finally {
      await _deleteJob();
    }
  }

  Future<void> _deleteJob() async {
    final job = _job;
    _job = null;
    if (job != null) {
      try {
        final response = await _request('DELETE', job).timeout(const Duration(seconds: 5));
        await response.drain<void>().timeout(const Duration(seconds: 5));
      } catch (_) {
        // Some scanners remove finished jobs automatically.
      }
    }
  }

  Future<void> cancel() async {
    _cancelled = true;
    await _deleteJob();
  }

  void close() => _client.close(force: true);
}

List<T> interleave<T>(List<T> fronts, List<T> backs) {
  if (fronts.length != backs.length) {
    throw StateError('Scanned ${fronts.length} fronts and ${backs.length} backs. Reload the complete stack and retry.');
  }
  return [
    for (var i = 0; i < fronts.length; i++) ...[fronts[i], backs[backs.length - 1 - i]],
  ];
}
