import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/services/word_features_service.dart';

void main() {
  group('Urdu digits', () {
    test('converts both ways', () {
      expect(toUrduDigits(123), '۱۲۳');
      expect(toUrduDigits('صفحہ 4'), 'صفحہ ۴');
      expect(fromUrduDigits('۱۲۳'), '123');
      expect(fromUrduDigits('٤٥'), '45');
    });
  });

  group('Paragraph styles', () {
    test('registry has all seven styles', () {
      expect(ParagraphStyles.all.length, 7);
      expect(
        ParagraphStyles.all.map((s) => s.id),
        containsAll(ParagraphStyleId.values),
      );
    });

    test('headline is big, bold, centred; body is justified', () {
      final h = ParagraphStyles.byId(ParagraphStyleId.headline);
      expect(h.bold, isTrue);
      expect(h.alignment, 'center');
      expect(
        h.fontSize,
        greaterThan(ParagraphStyles.byId(ParagraphStyleId.body).fontSize),
      );
      final b = ParagraphStyles.byId(ParagraphStyleId.body);
      expect(b.alignment, 'justify');
      expect(b.bold, isFalse);
      expect(b.lineHeight, greaterThan(h.lineHeight));
    });

    test('apply writes element fields + extra and returns map', () {
      final e = PageElement.textBox('خبر');
      final map = ParagraphStyles.apply(ParagraphStyleId.quote, e);
      expect(e.fontSize, 20);
      expect(e.fontWeight, 600);
      expect(e.alignment, 'center');
      expect(e.extra['paragraphStyle'], 'quote');
      expect(e.extra['italic'], isTrue);
      expect(map['spaceBefore'], 8);
      expect(ParagraphStyles.ofElement(e)?.id, ParagraphStyleId.quote);
    });

    test('lookup by english/urdu name, json round-trip', () {
      expect(ParagraphStyles.byName('Sub-head')?.id, ParagraphStyleId.subHead);
      expect(ParagraphStyles.byName('سرخی')?.id, ParagraphStyleId.headline);
      expect(ParagraphStyles.byName('nope'), isNull);
      final s = ParagraphStyles.byId(ParagraphStyleId.sidebar);
      final back = NewspaperParagraphStyle.fromJson(s.toJson());
      expect(back.backgroundColorValue, s.backgroundColorValue);
      expect(back.fontSize, s.fontSize);
    });
  });

  group('Lists', () {
    test('bullets for Urdu lines', () {
      expect(
        WordListFormatter.formatText('پہلی خبر\nدوسری خبر'),
        '• پہلی خبر\n• دوسری خبر',
      );
    });

    test('urdu numbering, blank lines do not consume numbers', () {
      const o = WordListOptions(kind: WordListKind.numbered);
      expect(WordListFormatter.format(['الف', '', 'ب'], o), [
        '۱۔ الف',
        '',
        '۲۔ ب',
      ]);
    });

    test('western numbering with start offset', () {
      const o = WordListOptions(
        kind: WordListKind.numbered,
        numbering: NumberingStyle.western,
        numberSuffix: '.',
        start: 3,
      );
      expect(WordListFormatter.format(['a', 'b'], o), ['3. a', '4. b']);
    });

    test('re-formatting is idempotent and switches kind', () {
      final bulleted = WordListFormatter.formatText('الف\nب');
      expect(WordListFormatter.formatText(bulleted), bulleted);
      const numbered = WordListOptions(kind: WordListKind.numbered);
      expect(WordListFormatter.formatText(bulleted, numbered), '۱۔ الف\n۲۔ ب');
      expect(WordListFormatter.removeList(bulleted), 'الف\nب');
      expect(WordListFormatter.isListLine('• الف'), isTrue);
      expect(WordListFormatter.isListLine('الف'), isFalse);
    });
  });

  group('Headers/footers', () {
    final project = NewspaperProject(
      id: 'p1',
      date: '2026-12-03', // Thursday
      edition: 'لاہور ایڈیشن',
      issueNumber: '42',
    );

    test('urdu date + edition line', () {
      expect(
        HeaderFooterGenerator.formatUrduDate(DateTime(2026, 12, 3)),
        'جمعرات، ۳ دسمبر ۲۰۲۶ء',
      );
      final line = HeaderFooterGenerator.dateEditionText(project);
      expect(line, contains('لاہور ایڈیشن'));
      expect(line, contains('شمارہ ۴۲'));
    });

    test('page number styles', () {
      expect(HeaderFooterGenerator.pageNumberText(2, 6), 'صفحہ ۲');
      expect(
        HeaderFooterGenerator.pageNumberText(
          2,
          6,
          style: PageNumberStyle.urduOfTotal,
        ),
        'صفحہ ۲ از ۶',
      );
      expect(
        HeaderFooterGenerator.pageNumberText(
          2,
          6,
          style: PageNumberStyle.plain,
          urduDigits: false,
        ),
        '2',
      );
    });

    test('header/footer templates fill placeholders', () {
      expect(
        HeaderFooterGenerator.headerFor(project, 2, 6),
        contains('روزنامہ نگراں'),
      );
      expect(
        HeaderFooterGenerator.footerFor(project, 2, 6),
        'صفحہ ۲ | nigraantv.xyz',
      );
      const noFirst = HeaderFooterConfig(showOnFirstPage: false);
      expect(HeaderFooterGenerator.headerFor(project, 1, 6, noFirst), '');
      expect(HeaderFooterGenerator.render('{unknown}', const {}), '{unknown}');
    });

    test('header/footer elements sit at page edges', () {
      final page = NewspaperPage(id: 'pg', pageNumber: 3);
      final h = HeaderFooterGenerator.headerElement(project, page, 6);
      final f = HeaderFooterGenerator.footerElement(project, page, 6);
      expect(h.y, lessThan(24));
      expect(f.y, greaterThan(page.height - 60));
      expect(f.text, contains('صفحہ ۳'));
      expect(h.extra['role'], 'header');
    });
  });

  group('Sections', () {
    test('defaults are valid for 6 pages and find pages', () {
      final s = SectionPlanner.defaults();
      expect(SectionPlanner.validate(s, 6), isEmpty);
      expect(SectionPlanner.sectionForPage(s, 5)?.id, 'sports');
      expect(SectionPlanner.sectionForPage(s, 9), isNull);
    });

    test('assignPages splits evenly without gaps', () {
      final s = SectionPlanner.assignPages(const [
        (id: 'a', name: 'A', urduName: ''),
        (id: 'b', name: 'B', urduName: ''),
        (id: 'c', name: 'C', urduName: ''),
      ], 7);
      expect(s.map((e) => e.pageCount).fold(0, (a, b) => a + b), 7);
      expect(s.first.startPage, 1);
      expect(s.last.endPage, 7);
      expect(SectionPlanner.validate(s, 7), isEmpty);
    });

    test('validate catches overlap and out-of-range', () {
      const bad = [
        NewspaperSection(id: 'a', name: 'A', startPage: 1, endPage: 3),
        NewspaperSection(id: 'a', name: 'B', startPage: 3, endPage: 9),
      ];
      final errors = SectionPlanner.validate(bad, 6);
      expect(errors.length, greaterThanOrEqualTo(3));
    });

    test('json round-trip', () {
      final s = SectionPlanner.defaults().first;
      final back = NewspaperSection.fromJson(s.toJson());
      expect(back.id, s.id);
      expect(back.pageCount, 1);
    });
  });

  group('AutoText', () {
    test('dateline and agency credit', () {
      expect(
        AutoTextLibrary.render('dateline', {
          'city': 'لاہور',
          'agency': 'اے پی پی',
        }),
        'لاہور (اے پی پی): ',
      );
      expect(
        AutoTextLibrary.render('agency-credit', {'agency': 'رائٹرز'}),
        '(رائٹرز)',
      );
    });

    test('baqia safha continuation lines use Urdu page digits', () {
      expect(
        AutoTextLibrary.render('continuation-to', {'page': '5'}),
        '(بقیہ صفحہ نمبر ۵ پر ملاحظہ فرمائیں)',
      );
      expect(
        AutoTextLibrary.render('continuation-from', {'page': '1'}),
        '(بقیہ از صفحہ نمبر ۱)',
      );
    });

    test('placeholders, missing handling, unknown id', () {
      expect(AutoTextLibrary.byId('dateline')!.placeholders, [
        'city',
        'agency',
      ]);
      expect(
        AutoTextLibrary.render('dateline', {'city': 'کراچی'}),
        contains('{agency}'),
      );
      expect(
        AutoTextLibrary.render('dateline', {
          'city': 'کراچی',
        }, dropMissing: true),
        isNot(contains('{')),
      );
      expect(() => AutoTextLibrary.render('nope', {}), throwsArgumentError);
      expect(AutoTextLibrary.byCategory('continuation').length, 2);
    });
  });

  group('Tables', () {
    test('create + set/get cell, header row flagged', () {
      final t = NewspaperTable.create(2, 3);
      t.setCell(0, 0, 'ٹیم');
      expect(t.cellAt(0, 0).text, 'ٹیم');
      expect(t.cellAt(0, 0).isHeader, isTrue);
      expect(t.cellAt(1, 0).isHeader, isFalse);
      expect(() => t.cellAt(9, 0), throwsRangeError);
      expect(() => NewspaperTable.create(0, 2), throwsArgumentError);
    });

    test('add/remove rows and columns', () {
      final t = NewspaperTable.create(2, 2);
      t.addRow(values: ['a', 'b']);
      t.addColumn(at: 0, values: ['h', 'x', 'y']);
      expect(t.rowCount, 3);
      expect(t.colCount, 3);
      expect(t.cellAt(2, 0).text, 'y');
      t.removeRow(2);
      t.removeColumn(0);
      expect(t.rowCount, 2);
      expect(t.colCount, 2);
      final one = NewspaperTable.create(1, 1);
      expect(() => one.removeRow(0), throwsStateError);
      expect(() => one.removeColumn(0), throwsStateError);
    });

    test('merge marks covered cells; unmerge restores', () {
      final t = NewspaperTable.create(3, 3);
      t.mergeCells(0, 0, colSpan: 3);
      expect(t.cellAt(0, 0).isMergedAnchor, isTrue);
      expect(t.cellAt(0, 1).isCovered, isTrue);
      expect(t.cellAt(0, 1).coveredByCol, 0);
      expect(t.visibleCells.length, 7);
      expect(() => t.mergeCells(2, 2, rowSpan: 2), throwsRangeError);
      t.unmerge(0, 0);
      expect(t.visibleCells.length, 9);
      expect(t.cellAt(0, 0).colSpan, 1);
    });

    test('structural edit breaking a merge cleans it up', () {
      final t = NewspaperTable.create(2, 3);
      t.mergeCells(0, 1, colSpan: 2);
      t.removeColumn(2);
      expect(t.cellAt(0, 1).isMergedAnchor, isFalse);
      expect(t.visibleCells.length, t.rowCount * t.colCount);
    });

    test('presets and element/json round-trip', () {
      final score = NewspaperTable.scoreTable();
      expect(score.title, 'اسکور بورڈ');
      expect(score.cellAt(1, 0).text, 'پاکستان');
      final rates = NewspaperTable.marketRates();
      expect(rates.cellAt(0, 0).text, 'اشیا');
      expect(rates.rowCount, 6);

      score.mergeCells(0, 0, colSpan: 2);
      final e = score.toPageElement();
      final back = NewspaperTable.fromElement(e)!;
      expect(back.cellAt(0, 1).isCovered, isTrue);
      expect(back.title, score.title);
      expect(NewspaperTable.fromElement(PageElement.textBox('x')), isNull);
    });
  });

  group('Format painter', () {
    test('copies formatting, not text or position', () {
      final source = PageElement.textBox('سرخی', x: 10, y: 10);
      ParagraphStyles.apply(ParagraphStyleId.headline, source);
      source.extra['letterSpacing'] = 1.5;

      final target = PageElement.textBox('متن', x: 99, y: 99);
      final painter = FormatPainter();
      expect(painter.paint(target), isFalse); // nothing picked up yet
      painter.pickUp(source);
      expect(painter.hasFormat, isTrue);
      expect(painter.paint(target), isTrue);

      expect(target.fontSize, source.fontSize);
      expect(target.fontWeight, 800);
      expect(target.alignment, 'center');
      expect(target.extra['paragraphStyle'], 'headline');
      expect(target.extra['letterSpacing'], 1.5);
      expect(target.text, 'متن'); // untouched
      expect(target.x, 99); // untouched

      painter.clear();
      expect(painter.hasFormat, isFalse);
    });

    test('static copy/apply clears stale format extras', () {
      final plain = PageElement.textBox('a');
      final fancy = PageElement.textBox('b')..extra['strokeWidth'] = 2.0;
      FormatPainter.applyTo(fancy, FormatPainter.copyFrom(plain));
      expect(fancy.extra.containsKey('strokeWidth'), isFalse);
    });
  });

  group('Image export', () {
    img.Image sample() {
      final image = img.Image(width: 4, height: 3);
      img.fill(image, color: img.ColorRgb8(200, 30, 30));
      return image;
    }

    test('png/jpg encode with signatures', () {
      final png = ImageExportHelper.encodePng(sample());
      expect(ImageExportHelper.isPng(png), isTrue);
      expect(ImageExportHelper.isJpg(png), isFalse);
      final jpg = ImageExportHelper.encodeJpg(sample(), quality: 80);
      expect(ImageExportHelper.isJpg(jpg), isTrue);
      // Out-of-range quality is clamped, not an error.
      expect(
        ImageExportHelper.isJpg(
          ImageExportHelper.encode(
            sample(),
            ExportImageFormat.jpg,
            quality: 500,
          ),
        ),
        isTrue,
      );
    });

    test('rgba buffer encodes; bad buffer throws', () {
      final rgba = Uint8List(2 * 2 * 4);
      for (var i = 0; i < rgba.length; i += 4) {
        rgba.setAll(i, [0, 128, 255, 255]);
      }
      final png = ImageExportHelper.encodeRgba(
        2,
        2,
        rgba,
        ExportImageFormat.png,
      );
      expect(ImageExportHelper.isPng(png), isTrue);
      expect(
        () => ImageExportHelper.imageFromRgba(4, 4, Uint8List(8)),
        throwsArgumentError,
      );
    });

    test('filename generator sanitizes titles', () {
      expect(
        ImageExportHelper.pageFilename(
          newspaperTitle: 'Roznama Nigraan!',
          pageNumber: 1,
          format: ExportImageFormat.png,
          date: DateTime(2026, 12, 3),
        ),
        'roznama-nigraan-page-01-2026-12-03.png',
      );
      expect(
        ImageExportHelper.pageFilename(
          newspaperTitle: 'روزنامہ نگراں',
          pageNumber: 12,
          format: ExportImageFormat.jpg,
        ),
        'newspaper-page-12.jpg',
      );
      expect(ImageExportHelper.sanitizeFilename('  A  B__c '), 'a-b-c');
    });
  });
}
