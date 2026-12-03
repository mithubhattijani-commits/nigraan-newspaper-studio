import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/services/pdf_export_service.dart';
import 'package:pdf/pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('presets carry exact mm and 96-dpi units, legacy A3/A4 intact', () {
    expect(PageSizes.broadsheet.widthMm, 381);
    expect(PageSizes.broadsheet.heightMm, 578);
    expect(PageSizes.broadsheet.width, 1440);
    expect(PageSizes.broadsheet.height, 2185);
    expect(PageSizes.tabloid.widthMm, 279.4);
    expect(PageSizes.tabloid.heightMm, 431.8);
    expect(PageSizes.tabloid.width, 1056);
    expect(PageSizes.tabloid.height, 1632);
    expect(PageSizes.berliner.widthMm, 315);
    expect(PageSizes.berliner.heightMm, 470);
    expect(PageSizes.berliner.width, 1191);
    expect(PageSizes.berliner.height, 1776);
    expect(PageSizes.a3.width, 1123);
    expect(PageSizes.a3.height, 1587);
    expect(PageSizes.a4.width, 794);
    expect(PageSizes.a4.height, 1123);
    expect(PageSizes.broadsheet.dimensionLabel, '381×578 mm');
    expect(PageSizes.tabloid.labelWithDimensions, 'Tabloid • 279.4×431.8 mm');
  });

  test('detect matches either orientation, custom otherwise', () {
    expect(PageSizes.detect(1440, 2185)?.id, 'broadsheet');
    expect(PageSizes.detect(2185, 1440)?.id, 'broadsheet');
    expect(PageSizes.detect(1056, 1632)?.id, 'tabloid');
    expect(PageSizes.detect(1191, 1776)?.id, 'berliner');
    expect(PageSizes.detect(794, 1123)?.id, 'a4');
    expect(PageSizes.detect(1587, 1123)?.id, 'a3');
    // Unrounded mm conversion still detects.
    expect(
      PageSizes.detect(PageSizes.mmToUnits(381), PageSizes.mmToUnits(578))?.id,
      'broadsheet',
    );
    expect(PageSizes.detect(1000, 1000), isNull);
    expect(PageSizes.labelFor(1000, 1000), 'Custom');
    expect(PageSizes.byId('Broadsheet')?.id, 'broadsheet');
    expect(PageSizes.byId('A-3')?.id, 'a3');
    expect(PageSizes.byId('custom'), isNull);
    expect(PageSizes.byId('nope'), isNull);
  });

  test('page helpers: sized/custom/apply/labels, custom clamped', () {
    final page = NewspaperPage.sized(id: 'p', preset: PageSizes.broadsheet);
    expect(page.width, 1440);
    expect(page.height, 2185);
    expect(page.sizeId, 'broadsheet');
    expect(page.sizeLabel, 'Broadsheet');
    expect(page.sizeDimensionLabel, '381×578 mm');
    expect(page.orientationLabel, 'Portrait');

    page.applyPageSize(PageSizes.tabloid, landscape: true);
    expect(page.width, 1632);
    expect(page.height, 1056);
    expect(page.sizeId, 'tabloid');
    expect(page.isLandscape, isTrue);

    page.applyCustomSizeMm(300, 400);
    expect(page.sizeId, 'custom');
    expect(page.width, closeTo(PageSizes.mmToUnits(300), 0.001));
    expect(page.sizeDimensionLabel, '300×400 mm');

    final clamped = PageSizes.custom(widthMm: 10, heightMm: 5000);
    expect(clamped.widthMm, PageSizes.minCustomMm);
    expect(clamped.heightMm, PageSizes.maxCustomMm);
    // Unified with designer target: tabloid 279.4x431.8, clamp 50-1000.
    expect(PageSizes.minCustomMm, 50);
    expect(PageSizes.maxCustomMm, 1000);
  });

  test('applyPageSize clears designer cached size keys', () {
    final page = NewspaperPage(id: 'p')
      ..extra['pageSizeId'] = 'a4'
      ..extra['pageWidthMm'] = 210
      ..extra['pageHeightMm'] = 297
      ..extra['keep'] = true;
    page.applyPageSize(PageSizes.tabloid);
    expect(page.extra.containsKey('pageSizeId'), isFalse);
    expect(page.extra.containsKey('pageWidthMm'), isFalse);
    expect(page.extra.containsKey('pageHeightMm'), isFalse);
    expect(page.extra['keep'], isTrue);
    expect(page.sizeId, 'tabloid');
    expect(page.widthMm, 279.4);
    expect(page.heightMm, 431.8);
    expect(page.sizeDimensionLabel, '279.4×431.8 mm');
  });

  test('JSON round-trip keeps size; old JSON defaults to A4', () {
    final project = NewspaperProject.create();
    project.pages.first.applyPageSize(PageSizes.berliner);
    final back = NewspaperProject.decode(project.encode());
    expect(back.pages.first.width, 1191);
    expect(back.pages.first.height, 1776);
    expect(back.pages.first.sizeId, 'berliner');

    final old = NewspaperPage.fromJson({'id': 'old', 'name': 'Old'});
    expect(old.width, 794);
    expect(old.height, 1123);
    expect(old.sizeId, 'a4');

    final corrupt = NewspaperPage.fromJson({
      'id': 'bad',
      'width': 0,
      'height': -5,
    });
    expect(corrupt.sizeId, 'a4');
  });

  test('addPage inherits size, explicit preset overrides', () {
    final project = NewspaperProject.create();
    project.pages.first.applyPageSize(PageSizes.broadsheet);
    final inherited = project.addPage();
    expect(inherited.sizeId, 'broadsheet');
    final explicit = project.addPage(preset: PageSizes.a4, landscape: true);
    expect(explicit.width, 1123);
    expect(explicit.height, 794);
    expect(explicit.sizeId, 'a4');
  });

  test('PDF formats are exact physical sizes', () {
    final broadsheet = NewspaperPage.sized(
      id: 'b',
      preset: PageSizes.broadsheet,
    );
    final format = PdfExportService.formatFor(broadsheet, 'broadsheet');
    expect(format.width, closeTo(381 * PdfPageFormat.mm, 0.01));
    expect(format.height, closeTo(578 * PdfPageFormat.mm, 0.01));

    // Auto = page's own EXACT physical size (preset mm, not rounded
    // units: 2185 units would give 1638.75pt instead of 1637.95pt).
    final auto = PdfExportService.formatFor(broadsheet, 'auto');
    expect(auto.width, closeTo(381 * PdfPageFormat.mm, 0.01));
    expect(auto.height, closeTo(578 * PdfPageFormat.mm, 0.01));
    final a4Auto = PdfExportService.formatFor(NewspaperPage(id: 'a4p'), 'auto');
    expect(a4Auto.width, closeTo(PdfPageFormat.a4.width, 0.01));
    expect(a4Auto.height, closeTo(PdfPageFormat.a4.height, 0.01));

    // Legacy names keep package constants; landscape swaps.
    final a4Landscape = NewspaperPage(id: 'l', width: 1123, height: 794);
    final a4 = PdfExportService.formatFor(a4Landscape, 'A4');
    expect(a4.width, closeTo(PdfPageFormat.a4.height, 0.01));
    expect(a4.height, closeTo(PdfPageFormat.a4.width, 0.01));
    final a3 = PdfExportService.formatFor(
      NewspaperPage(id: 'a', width: 1123, height: 1587),
      'A3',
    );
    expect(a3.width, closeTo(PdfPageFormat.a3.width, 0.01));

    final custom = PdfExportService.formatForCustomMm(300, 400);
    expect(custom.width, closeTo(300 * PdfPageFormat.mm, 0.01));
    expect(custom.height, closeTo(400 * PdfPageFormat.mm, 0.01));
  });

  test('buildPdf defaults to each page own size (broadsheet)', () async {
    final project = NewspaperProject.create();
    project.pages.first.applyPageSize(PageSizes.broadsheet);
    project.pages.first.elements.add(
      PageElement(id: 't', type: 'headline', text: 'سرخی', width: 800),
    );
    final bytes = await PdfExportService.buildPdf(project);
    expect(latin1.decode(bytes.take(4).toList()), '%PDF');
    final raw = latin1.decode(bytes, allowInvalid: true);
    final box = RegExp(r'/MediaBox\s*\[\s*0\s+0\s+([\d.]+)\s+([\d.]+)\s*\]')
        .firstMatch(raw);
    expect(box, isNotNull);
    expect(double.parse(box!.group(1)!), closeTo(1080, 1));
    expect(double.parse(box.group(2)!), closeTo(578 * PdfPageFormat.mm, 1));
  });
}
