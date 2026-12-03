import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/services/pdf_export_service.dart';
import 'package:pdf/pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('elementRect maps saved position exactly to PDF points', () {
    final page = NewspaperPage(id: 'p', width: 794, height: 1123);
    final e = PageElement(
      id: 'e',
      type: 'banner',
      x: 79.4,
      y: 112.3,
      width: 397,
      height: 56.15,
    );
    final rect = PdfExportService.elementRect(e, page, PdfPageFormat.a4);
    expect(rect.left, closeTo(PdfPageFormat.a4.width * 0.1, 0.001));
    expect(rect.top, closeTo(PdfPageFormat.a4.height * 0.1, 0.001));
    expect(rect.width, closeTo(PdfPageFormat.a4.width * 0.5, 0.001));
    expect(rect.height, closeTo(PdfPageFormat.a4.height * 0.05, 0.001));
  });

  test('editedImageBytes applies crop, rotation and colour edits', () {
    final source = img.Image(width: 40, height: 20);
    img.fill(source, color: img.ColorRgb8(100, 120, 140));
    final edited = PdfExportService.editedImageBytes(img.encodePng(source), {
      'aspectRatio': 1.0,
      'quarterTurns': 1,
      'brightness': 0.2,
      'contrast': 1.2,
      'saturation': 0.0,
    });
    final decoded = img.decodeImage(edited)!;
    expect(decoded.width, 20);
    expect(decoded.height, 20);
    final pixel = decoded.getPixel(10, 10);
    // Saturation 0 => grey (channels equal, allowing JPEG rounding).
    expect((pixel.r - pixel.g).abs(), lessThan(4));
    expect((pixel.g - pixel.b).abs(), lessThan(4));
  });

  test('editedImageBytes crops the chosen pan/zoom region for PDF', () {
    // Left half red, right half blue; pan to right edge at zoom 2 in a
    // square box must yield only blue.
    final source = img.Image(width: 80, height: 40);
    img.fill(source, color: img.ColorRgb8(255, 0, 0));
    img.fillRect(
      source,
      x1: 40,
      y1: 0,
      x2: 79,
      y2: 39,
      color: img.ColorRgb8(0, 0, 255),
    );
    final edited = PdfExportService.editedImageBytes(img.encodePng(source), {
      'imageZoom': 2.0,
      'imageOffsetX': 1.0,
      'imageOffsetY': 0.0,
    }, boxAspect: 1.0);
    final decoded = img.decodeImage(edited)!;
    expect(decoded.width, decoded.height);
    final pixel = decoded.getPixel(decoded.width ~/ 2, decoded.height ~/ 2);
    expect(pixel.b, greaterThan(200));
    expect(pixel.r, lessThan(60));
  });

  test('buildPdf keeps masthead/banner/line with shaped Urdu text', () async {
    final dir = await Directory.systemTemp.createTemp('nigraan-pdf-test');
    addTearDown(() => dir.delete(recursive: true));
    final photo = img.Image(width: 60, height: 30);
    img.fill(photo, color: img.ColorRgb8(180, 40, 40));
    final photoFile = File('${dir.path}/photo.png');
    await photoFile.writeAsBytes(img.encodePng(photo));

    final project = NewspaperProject.create(title: 'Test Paper');
    project.pages.first.elements.addAll([
      PageElement(
        id: 'masthead',
        type: 'masthead',
        text: 'روزنامہ نگراں',
        x: 450,
        y: 18,
        width: 320,
        height: 95,
        fontSize: 64,
        fontWeight: 800,
        colorValue: 0xFFFFFFFF,
        backgroundColorValue: 0xFF14532D,
        extra: {'banner': 'عوام کی آواز'},
      ),
      PageElement(
        id: 'banner',
        type: 'banner',
        text: 'تازہ ترین خبر',
        x: 24,
        y: 130,
        width: 746,
        height: 56,
        fontSize: 34,
        fontWeight: 800,
        colorValue: 0xFFFFFFFF,
        backgroundColorValue: 0xFFB71C1C,
      ),
      PageElement(
        id: 'line',
        type: 'line',
        x: 24,
        y: 200,
        width: 746,
        height: 4,
      ),
      PageElement(
        id: 'headline',
        type: 'headline',
        text: 'بڑی خبر، ٹھیک ہے',
        x: 24,
        y: 220,
        width: 500,
        height: 120,
        fontFamily: 'Gulzar',
        fontSize: 48,
      ),
      PageElement(
        id: 'body',
        type: 'text',
        text: 'یہ خبر کا متن ہے۔ ۱۲۳۴۵',
        x: 24,
        y: 360,
        width: 360,
        height: 160,
        fontFamily: 'Noto Naskh Arabic',
        fontSize: 18,
      ),
      PageElement(
        id: 'photo',
        type: 'image',
        text: 'تصویر کا کیپشن',
        x: 420,
        y: 360,
        width: 320,
        height: 220,
        extra: {
          'imagePath': photoFile.path,
          'brightness': 0.1,
          'contrast': 1.1,
          'saturation': 0.5,
          'quarterTurns': 0,
          'aspectRatio': 4 / 3,
        },
      ),
    ]);

    // Video tools: wrap photo+text, oval shape, border, table,
    // black-bar auto-fit headline — PDF must keep all of them.
    project.pages.first.elements.addAll([
      PageElement(
        id: 'wrap-text',
        type: 'text',
        text: List.filled(60, 'خبر').join(' '),
        x: 24,
        y: 620,
        width: 500,
        height: 260,
        fontSize: 16,
        extra: {
          'wrap': true,
          'wrapPartnerId': 'wrap-photo',
          'wrapOffset': 12.0,
          'borderPreset': 3,
        },
      ),
      PageElement(
        id: 'wrap-photo',
        type: 'image',
        text: 'گول تصویر',
        x: 320,
        y: 680,
        width: 180,
        height: 140,
        zIndex: 5,
        extra: {
          'imagePath': photoFile.path,
          'wrap': true,
          'wrapPartnerId': 'wrap-text',
          'wrapOffset': 12.0,
          'shape': 'oval',
          'borderPreset': 4,
        },
      ),
      PageElement(
        id: 'black-bar',
        type: 'headline',
        text: 'کالی پٹی والی سرخی',
        x: 24,
        y: 900,
        width: 746,
        height: 56,
        fontSize: 40,
        fontWeight: 800,
        alignment: 'center',
        colorValue: 0xFFFFFFFF,
        backgroundColorValue: 0xFF111111,
        extra: {'hierarchy': 'blackBar', 'autoFit': true},
      ),
      PageElement(
        id: 'namaz-table',
        type: 'table',
        text: 'نماز | وقت\nفجر | ۵:۳۰\nعشاء | ۸:۰۰',
        x: 420,
        y: 620,
        width: 320,
        height: 150,
        fontSize: 20,
        alignment: 'center',
      ),
    ]);

    final bytes = await PdfExportService.buildPdf(project, size: 'A4');
    expect(bytes.length, greaterThan(10000));
    expect(latin1.decode(bytes.take(4).toList()), '%PDF');
    final raw = latin1.decode(bytes, allowInvalid: true);
    // Urdu text is rasterised with HarfBuzz shaping (pdf package
    // has no OpenType GSUB): image XObjects carry the text blocks.
    expect(
      RegExp(r'/Subtype\s*/Image').allMatches(raw).length,
      greaterThanOrEqualTo(5),
    );
  });
}
