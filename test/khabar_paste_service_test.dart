import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/services/khabar_paste_service.dart';
import 'package:nigraan_newspaper_studio/services/layout_tools.dart';

List<String> words(String s) =>
    s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

const headline = 'شہر میں ترقیاتی منصوبے کا آغاز';
const sub = 'وزیر اعلیٰ نے افتتاح کیا، شہریوں کا خیرمقدم';
const summary =
    'شہر میں نئے ترقیاتی منصوبے کا باقاعدہ آغاز کر دیا گیا ہے '
    'جس سے ہزاروں شہریوں کو سہولت ملے گی۔';
const bodyPara1 =
    'تفصیلات کے مطابق منصوبے کے پہلے مرحلے میں سڑکوں کی تعمیر '
    'اور نکاسی آب کے نظام کو بہتر بنایا جائے گا۔ حکام کا کہنا ہے '
    'کہ کام مقررہ مدت میں مکمل کر لیا جائے گا۔';
const bodyPara2 =
    'شہریوں نے منصوبے کا خیرمقدم کرتے ہوئے مطالبہ کیا کہ کام کے '
    'معیار پر کوئی سمجھوتہ نہ کیا جائے اور نگرانی کا مؤثر نظام '
    'بنایا جائے تاکہ عوام کو حقیقی ریلیف مل سکے۔';

String fullStory() => '$headline\n$sub\n$summary\n\n$bodyPara1\n\n$bodyPara2';

KhabarLayoutResult layout(ParsedKhabar parsed, KhabarPasteOptions options) {
  var n = 0;
  return buildKhabarElements(
    parsed: parsed,
    options: options,
    pageWidth: 794, // A4
    pageHeight: 1123,
    topY: 130,
    idFactory: (prefix) => '$prefix-${n++}',
  );
}

PageElement byKind(KhabarLayoutResult r, String kind) =>
    r.elements.firstWhere((e) => e.extra['kind'] == kind);

void main() {
  group('parseKhabar', () {
    test('headline/sub/summary/body split, words preserved exactly', () {
      final raw = fullStory();
      final p = parseKhabar(raw);
      expect(p.headline, headline);
      expect(p.subHeadline, sub);
      expect(p.summary, summary);
      expect(p.body, '$bodyPara1\n\n$bodyPara2');
      // Content preserve: same words, same order, nothing added.
      expect(words(p.allText), words(raw));
      expect(p.warnings, isEmpty);
    });

    test('explicit Urdu/English labels win, only labels stripped', () {
      final raw =
          'سرخی: $headline\n'
          'ذیلی سرخی: $sub\n'
          'خلاصہ: $summary\n\n'
          '$bodyPara1';
      final p = parseKhabar(raw);
      expect(p.headline, headline);
      expect(p.subHeadline, sub);
      expect(p.summary, summary);
      expect(p.body, bodyPara1);
      expect(words(p.allText), words('$headline $sub $summary $bodyPara1'));

      final en = parseKhabar(
        'Headline: City project starts\nSummary: Work began today.\n\n'
        'Officials said the first phase covers roads and drainage.',
      );
      expect(en.headline, 'City project starts');
      expect(en.summary, 'Work began today.');
      expect(en.body, startsWith('Officials said'));
    });

    test('paragraph breaks and inner lines preserved in body', () {
      // First paragraph >320 chars, so it is body, not summary.
      final longPara = '$bodyPara1 $bodyPara1';
      final p = parseKhabar(
        '$headline\n\n$longPara\nدوسری سطر اسی پیرے کی\n\n\n$bodyPara2',
      );
      expect(p.summary, isEmpty);
      expect(p.body, '$longPara\nدوسری سطر اسی پیرے کی\n\n$bodyPara2');
    });

    test('CRLF paste parses the same', () {
      final p = parseKhabar(fullStory().replaceAll('\n', '\r\n'));
      expect(p.headline, headline);
      expect(p.body, '$bodyPara1\n\n$bodyPara2');
    });

    test('no invented placeholder: lone short line is headline only', () {
      final p = parseKhabar(headline);
      expect(p.headline, headline);
      expect(p.body, isEmpty);
      expect(p.warnings, contains('missingBody'));
    });

    test('lone long paragraph is body only, no fake headline', () {
      final long = List.filled(40, 'لفظ').join(' ');
      final p = parseKhabar(long);
      expect(p.headline, isEmpty);
      expect(p.body, long);
      expect(p.warnings, contains('missingHeadline'));
      expect(words(p.allText), words(long));
    });

    test('headline + one paragraph: paragraph stays body, '
        'summary never duplicated', () {
      final p = parseKhabar('$headline\n\n$bodyPara1');
      expect(p.summary, isEmpty);
      expect(p.body, bodyPara1);
    });

    test('short first body sentence is not stolen as sub-headline', () {
      const firstSentence = 'حکام نے منصوبے کا جائزہ لیا۔';
      final p = parseKhabar('$headline\n$firstSentence\n\n$bodyPara2');
      expect(p.subHeadline, isEmpty);
      expect(words(p.allText), words('$headline $firstSentence $bodyPara2'));
    });

    test('empty paste parses empty', () {
      expect(parseKhabar('  \n\n ').isEmpty, isTrue);
    });

    test('suggested columns grow with story length', () {
      expect(
        suggestKhabarOptions(parseKhabar('$headline\n\nمختصر')).columns,
        1,
      );
      expect(
        suggestKhabarOptions(parseKhabar(fullStory())).columns,
        greaterThanOrEqualTo(2),
      );
      final long = parseKhabar(
        '$headline\n\n${List.filled(400, 'خبر').join(' ')}',
      );
      expect(suggestKhabarOptions(long).columns, 3);
    });
  });

  group('buildKhabarElements styles', () {
    final parsed = parseKhabar(fullStory());

    test('featured: biggest headline, full width, summary deck', () {
      final featured = layout(
        parsed,
        const KhabarPasteOptions(prominence: KhabarProminence.featured),
      );
      final standard = layout(parsed, const KhabarPasteOptions());
      final small = layout(
        parsed,
        const KhabarPasteOptions(prominence: KhabarProminence.small),
      );
      final fh = byKind(featured, 'story-headline');
      expect(
        fh.fontSize,
        greaterThan(byKind(standard, 'story-headline').fontSize),
      );
      expect(fh.width, 794 - 48);
      expect(fh.extra['hierarchy'], 'superLead');
      expect(byKind(featured, 'summary').text, summary);
      expect(byKind(featured, 'deck').text, sub);
      // Small: narrower module, smaller headline, right anchored.
      final sh = byKind(small, 'story-headline');
      expect(sh.width, lessThan(fh.width));
      expect(sh.fontSize, lessThan(fh.fontSize));
      expect(sh.x + sh.width, closeTo(794 - 24, 0.01));
    });

    test('breaking: red tag + white-on-red headline', () {
      final r = layout(
        parsed,
        const KhabarPasteOptions(prominence: KhabarProminence.breaking),
      );
      final tag = byKind(r, 'breaking-tag');
      expect(tag.backgroundColorValue, 0xFFB71C1C);
      final h = byKind(r, 'story-headline');
      expect(h.backgroundColorValue, 0xFFB71C1C);
      expect(h.colorValue, 0xFFFFFFFF);
      expect(h.y, greaterThan(tag.y));
    });

    test('highlight: yellow headline bar, highlighted summary/body', () {
      final r = layout(
        parsed,
        const KhabarPasteOptions(prominence: KhabarProminence.highlight),
      );
      expect(byKind(r, 'story-headline').backgroundColorValue, 0xFFF9A825);
      expect(byKind(r, 'summary').extra['highlightMode'], 'bg');
      expect(r.bodyElements.first.backgroundColorValue, 0xFFFFF8E1);
      expect(r.bodyElements.first.extra['borderPreset'], 6);
    });

    test('every prominence keeps pasted content exactly once', () {
      for (final prominence in KhabarProminence.values) {
        final r = layout(parsed, KhabarPasteOptions(prominence: prominence));
        final texts = [
          for (final e in r.elements)
            if (e.extra['kind'] != 'breaking-tag' && e.text.isNotEmpty) e.text,
        ];
        expect(
          words(texts.join('\n')),
          words(parsed.allText),
          reason: '$prominence altered content',
        );
      }
    });
  });

  group('columns and image', () {
    final parsed = parseKhabar(fullStory());

    test('single/double/multi column counts, RTL order, linked text', () {
      for (final columns in [1, 2, 3]) {
        final r = layout(parsed, KhabarPasteOptions(columns: columns));
        expect(r.bodyElements, hasLength(columns));
        // Full text lives on order 0 only; slices never duplicate it.
        expect(r.bodyElements.first.text, parsed.body);
        for (final box in r.bodyElements.skip(1)) {
          expect(box.text, isEmpty);
          expect(box.extra['linkGroup'], r.linkGroup);
        }
        if (columns > 1) {
          // First column rightmost (RTL), all same top/width.
          expect(r.bodyElements.first.x, greaterThan(r.bodyElements.last.x));
          expect(r.bodyElements.map((e) => e.y).toSet(), hasLength(1));
          // Linked display slices reconstruct the body words.
          final project = NewspaperProject.create();
          project.pages.first.elements.addAll(r.bodyElements);
          final shown = [
            for (final box in r.bodyElements) displayText(project, box),
          ].join(' ');
          expect(words(shown), words(parsed.body));
        }
      }
    });

    test('no-image: no placeholder, body uses full story width', () {
      final r = layout(parsed, const KhabarPasteOptions(columns: 2));
      expect(r.elements.where((e) => e.type == 'image'), isEmpty);
      final totalBodyW =
          r.bodyElements.fold<double>(0, (a, e) => a + e.width) + 10;
      expect(totalBodyW, closeTo(794 - 48, 0.01));
    });

    test('with image: empty photo box, body beside it (double)', () {
      final r = layout(
        parsed,
        const KhabarPasteOptions(columns: 2, withImage: true),
      );
      final image = byKind(r, 'khabar-image');
      expect(image.type, 'image');
      expect(image.imagePath, isNull);
      expect(image.text, isEmpty); // caption left for the editor
      // Body starts right of the photo, no overlap.
      for (final box in r.bodyElements) {
        expect(box.x, greaterThanOrEqualTo(image.x + image.width));
      }
    });

    test('featured + image: full-width photo above body', () {
      final r = layout(
        parsed,
        const KhabarPasteOptions(
          prominence: KhabarProminence.featured,
          columns: 3,
          withImage: true,
        ),
      );
      final image = byKind(r, 'khabar-image');
      expect(image.width, 794 - 48);
      expect(r.bodyElements.first.y, greaterThan(image.y + image.height));
    });

    test('geometry stays inside the A4 page', () {
      for (final prominence in KhabarProminence.values) {
        final r = layout(
          parsed,
          KhabarPasteOptions(
            prominence: prominence,
            columns: 3,
            withImage: true,
          ),
        );
        for (final e in r.elements) {
          expect(e.x, greaterThanOrEqualTo(24), reason: '$prominence ${e.id}');
          expect(e.x + e.width, lessThanOrEqualTo(794 - 24 + 0.01));
          expect(e.y + e.height, lessThanOrEqualTo(1123 - 24 + 0.01));
        }
        expect(r.bottomY, lessThanOrEqualTo(1123 - 24 + 0.01));
      }
    });

    test('very long body reports overflow instead of clipping silently', () {
      final long = parseKhabar(
        '$headline\n\n${List.filled(3000, 'خبر').join(' ')}',
      );
      final r = layout(long, const KhabarPasteOptions(columns: 3));
      expect(r.overflowChars, greaterThan(0));
      expect(r.linkGroup, isNotNull); // baqia can link continuation
      expect(r.bottomY, lessThanOrEqualTo(1123 - 24 + 0.01));
    });

    test('style metadata survives JSON round-trip (save/template)', () {
      final r = layout(
        parsed,
        const KhabarPasteOptions(
          prominence: KhabarProminence.highlight,
          columns: 2,
          withImage: true,
        ),
      );
      for (final e in r.elements) {
        final back = PageElement.fromJson(e.toJson());
        expect(back.text, e.text);
        expect(back.extra['khabarStyle'], 'highlight');
        expect(back.extra['khabarColumns'], 2);
        expect(back.extra['khabarWithImage'], isTrue);
      }
    });
  });
}
