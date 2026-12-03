import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/services/pdf_export_service.dart';
import 'package:nigraan_newspaper_studio/services/word_features_service.dart';
import 'package:pdf/pdf.dart';

List<double> mediaBoxes(String raw) =>
    RegExp(r'/MediaBox\s*\[\s*0\s+0\s+([\d.]+)\s+([\d.]+)\s*\]')
        .allMatches(raw)
        .expand((m) => [double.parse(m.group(1)!), double.parse(m.group(2)!)])
        .toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('duplicate/move/remove renumber and deep-copy', () {
    final project = NewspaperProject.create();
    project.pages.first.elements.add(
      PageElement(
        id: 'e1',
        type: 'text',
        text: 'خبر',
        extra: {
          'gradient': {
            'colors': [1, 2],
          },
        },
      ),
    );
    project.addPage();
    project.addPage();
    final copy = project.duplicatePage(0)!;
    expect(project.pages.length, 4);
    expect(copy.name, contains('copy'));
    expect(project.pages.map((p) => p.pageNumber), [1, 2, 3, 4]);
    // Deep copy: nested extra + element ids are independent.
    (copy.elements.first.extra['gradient'] as Map)['colors'] = [9];
    expect(
      (project.pages.first.elements.first.extra['gradient'] as Map)['colors'],
      [1, 2],
    );
    expect(copy.elements.first.id, isNot('e1'));
    expect(project.movePage(3, 0), isTrue);
    expect(project.pages.map((p) => p.pageNumber), [1, 2, 3, 4]);
    expect(project.movePage(0, 0), isFalse);
    expect(project.removePage(0), isTrue);
    expect(project.pages.map((p) => p.pageNumber), [1, 2, 3]);
    final single = NewspaperProject.create();
    expect(single.removePage(0), isFalse);
    expect(single.duplicatePage(9), isNull);
  });

  test('bleed + crop marks grow sheet exactly, trim stays true', () async {
    final project = NewspaperProject.create();
    project.pages.first.elements.add(
      PageElement(id: 't', type: 'headline', text: 'سرخی', width: 500),
    );
    const options = PdfExportOptions(bleedMm: 3, cropMarks: true);
    // inset = 3mm bleed + 7mm mark space per side.
    expect(options.insetPt, closeTo(10 * PdfPageFormat.mm, 0.01));
    final bytes = await PdfExportService.buildPdf(project, options: options);
    final boxes = mediaBoxes(latin1.decode(bytes, allowInvalid: true));
    expect(
      boxes[0],
      closeTo(PdfPageFormat.a4.width + 20 * PdfPageFormat.mm, 1),
    );
    expect(
      boxes[1],
      closeTo(PdfPageFormat.a4.height + 20 * PdfPageFormat.mm, 1),
    );
    // No options = exact A4 trim, no growth.
    final plain = await PdfExportService.buildPdf(project);
    final plainBoxes = mediaBoxes(latin1.decode(plain, allowInvalid: true));
    expect(plainBoxes[0], closeTo(PdfPageFormat.a4.width, 1));
    expect(plainBoxes[1], closeTo(PdfPageFormat.a4.height, 1));
  });

  test(
    'header/footer numbering stamps every page, master not doubled',
    () async {
      final project = NewspaperProject.create();
      for (var i = 0; i < 2; i++) {
        final page = i == 0 ? project.pages.first : project.addPage();
        page.elements.add(
          PageElement(id: 't$i', type: 'headline', text: 'سرخی $i', width: 500),
        );
      }
      // Page 2 already has master page-number furniture (stale text).
      project.pages[1].elements.add(
        PageElement(
          id: 'pn',
          type: 'text',
          text: 'صفحہ ۹۹',
          y: 1060,
          width: 700,
          extra: {'master': true, 'kind': 'page-number'},
        ),
      );
      const options = PdfExportOptions(
        headerFooter: HeaderFooterConfig(
          headerTemplate: '{newspaper} — {date}',
          footerTemplate: '{pageLabel}',
        ),
      );
      final bytes = await PdfExportService.buildPdf(project, options: options);
      final raw = latin1.decode(bytes, allowInvalid: true);
      expect(latin1.decode(bytes.take(4).toList()), '%PDF');
      expect(mediaBoxes(raw).length, 4); // 2 pages
      // Header+footer rasters: page1 headline+header+footer, page2
      // headline+header+master-number (no extra footer) = 6 images.
      expect(
        RegExp(r'/Subtype\s*/Image').allMatches(raw).length,
        greaterThanOrEqualTo(6),
      );
      // Numbering text itself is correct per position (generator level).
      expect(
        HeaderFooterGenerator.footerFor(project, 2, 2, options.headerFooter!),
        contains('۲'),
      );
    },
  );

  test('font check: used/unknown families, embedded scan honest', () async {
    final project = NewspaperProject.create();
    project.pages.first.elements.addAll([
      PageElement(id: 'a', type: 'text', text: 'خبر'),
      PageElement(
        id: 'b',
        type: 'text',
        text: 'خبر',
        fontFamily: 'My Custom Font',
      ),
      PageElement(id: 'c', type: 'line', text: ''),
    ]);
    final before = PdfExportService.checkFonts(project);
    expect(before.usedFamilies, contains('Noto Nastaliq Urdu'));
    expect(before.unknownFamilies, ['My Custom Font']);
    expect(before.embeddedFontCount, isNull);
    final withCustom = PdfExportService.checkFonts(
      project,
      customFamilies: {'My Custom Font'},
    );
    expect(withCustom.unknownFamilies, isEmpty);

    final bytes = await PdfExportService.buildPdf(project);
    final after = PdfExportService.checkFonts(project, pdfBytes: bytes);
    // Text is HarfBuzz-rasterised: zero embedded fonts is correct.
    expect(after.embeddedFontCount, 0);
    expect(after.textRasterised, isTrue);
  });
}
