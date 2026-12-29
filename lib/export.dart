import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:image/image.dart' as image;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pdf;

enum OutputFormat { pdf, png, jpg }

Future<Uint8List> renderPage(File file, int dpi, bool mono, bool rotate,
    {bool jpeg = false}) async {
  var page = image.decodeImage(await file.readAsBytes());
  if (page == null) throw const FormatException('The scanner returned an invalid image.');
  if (rotate) page = image.copyRotate(page, angle: 180);
  if (mono) {
    final binary = image.Image(width: page.width, height: page.height,
        numChannels: 1);
    for (final pixel in page) {
      binary.setPixelRgb(pixel.x, pixel.y,
          pixel.luminance >= 128 ? 255 : 0,
          pixel.luminance >= 128 ? 255 : 0,
          pixel.luminance >= 128 ? 255 : 0);
    }
    page = binary;
  }
  final data = jpeg ? image.encodeJpg(page, quality: 95) : image.encodePng(page);
  if (jpeg) {
    // Insert JFIF density, or update the existing JFIF segment.
    if (data.length > 18 && data[2] == 0xff && data[3] == 0xe0 &&
        String.fromCharCodes(data.sublist(6, 11)) == 'JFIF\x00') {
      data[13] = 1;
      ByteData.sublistView(data).setUint16(14, dpi);
      ByteData.sublistView(data).setUint16(16, dpi);
      return data;
    }
    return Uint8List.fromList([
      ...data.take(2), 255, 224, 0, 16, 74, 70, 73, 70, 0, 1, 1,
      1, dpi >> 8, dpi & 255, dpi >> 8, dpi & 255, 0, 0, ...data.skip(2),
    ]);
  }
  final density = ByteData(13)
    ..setUint32(0, 0x70485973)
    ..setUint32(4, (dpi / 0.0254).round())
    ..setUint32(8, (dpi / 0.0254).round())
    ..setUint8(12, 1);
  final chunk = ByteData(21)
    ..setUint32(0, 9)
    ..setUint32(17, getCrc32(density.buffer.asUint8List()));
  chunk.buffer.asUint8List().setRange(4, 17, density.buffer.asUint8List());
  return (BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(data, 0, 33))
    ..add(chunk.buffer.asUint8List())
    ..add(Uint8List.sublistView(data, 33))).takeBytes();
}

Future<Uint8List> exportPages(List<File> pages, OutputFormat format, int dpi,
    bool mono, bool rotateBacks) async {
  final document = pdf.Document();
  final archive = Archive();
  for (var i = 0; i < pages.length; i++) {
    final bytes = await renderPage(pages[i], dpi, mono, rotateBacks && i.isOdd,
        jpeg: format == OutputFormat.jpg);
    if (format == OutputFormat.pdf) {
      final raster = pdf.MemoryImage(bytes);
      final size = PdfPageFormat(raster.width! * 72 / dpi, raster.height! * 72 / dpi,
          marginAll: 0);
      document.addPage(pdf.Page(pageFormat: size, build: (_) => pdf.Image(raster)));
    } else if (pages.length == 1) {
      return bytes;
    } else {
      final name = (i + 1).toString().padLeft(4, '0');
      archive.addFile(ArchiveFile('page-$name.${format.name}', bytes.length, bytes));
    }
  }
  return format == OutputFormat.pdf
      ? document.save()
      : Uint8List.fromList(ZipEncoder().encode(archive));
}
