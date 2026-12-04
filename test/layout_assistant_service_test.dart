import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/services/layout_assistant_service.dart';

PageElement el(
  String id, {
  String type = 'text',
  String text = '',
  double x = 24,
  double y = 24,
  double w = 300,
  double h = 200,
  double fontSize = 16,
  double lineHeight = 1.8,
  int fontWeight = 400,
  String fontFamily = 'Noto Nastaliq Urdu',
  int colorValue = 0xFF000000,
  int? backgroundColorValue,
  String alignment = 'right',
  String textDirection = 'rtl',
  int zIndex = 0,
  Map<String, dynamic>? extra,
}) => PageElement(
  id: id,
  type: type,
  text: text,
  x: x,
  y: y,
  width: w,
  height: h,
  fontSize: fontSize,
  lineHeight: lineHeight,
  fontWeight: fontWeight,
  fontFamily: fontFamily,
  colorValue: colorValue,
  backgroundColorValue: backgroundColorValue,
  alignment: alignment,
  textDirection: textDirection,
  zIndex: zIndex,
  extra: extra,
);

Set<AssistantCode> codes(List<AssistantIssue> issues) =>
    issues.map((i) => i.code).toSet();

void main() {
  group('text fit / overflow detect', () {
    test('word wrap honours explicit lines and detects overflow', () {
      final fit = estimateTextFit(
        'ایک دو تین\nچار پانچ',
        width: 400,
        height: 200,
        fontSize: 16,
      );
      expect(fit.linesNeeded, 2);
      expect(fit.fits, isTrue);

      final over = estimateTextFit(
        List.filled(200, 'khabar').join(' '),
        width: 200,
        height: 60,
        fontSize: 16,
      );
      expect(over.fits, isFalse);
      expect(over.overflowLines, greaterThan(0));
      expect(over.overflowChars, greaterThan(0));
      expect(over.neededHeight, greaterThan(60));
    });

    test('long single word and vocalised Urdu counting', () {
      final est = estimateTextFit(
        'a' * 80,
        width: 120,
        height: 500,
        fontSize: 16,
      );
      expect(est.hasLongWord, isTrue);
      expect(est.fits, isFalse);
      // Combining marks do not inflate visible length.
      expect(visibleLength('بِسْم'), lessThan('بِسْم'.runes.length));
      expect(hasUrduScript('خبر'), isTrue);
      expect(hasUrduScript('news'), isFalse);
    });

    test('headline size: short lead big, long headline smaller', () {
      final short = suggestHeadlineFontSize('بڑی خبر', boxWidth: 746);
      final long = suggestHeadlineFontSize(
        List.filled(18, 'خبر').join(' '),
        boxWidth: 746,
      );
      expect(short.fontSize, greaterThan(long.fontSize));
      expect(short.fits, isTrue);
      expect(long.estimatedLines, lessThanOrEqualTo(2));
      final impossible = suggestHeadlineFontSize(
        List.filled(60, 'خبر').join(' '),
        boxWidth: 160,
      );
      expect(impossible.fits, isFalse);
      expect(impossible.fontSize, 18);
    });
  });

  group('layout suggestion', () {
    test('columns scale with page width, heights from real text', () {
      final body = List.filled(160, 'khabar').join(' ');
      final a4 = suggestLayout(
        pageWidth: 794,
        pageHeight: 1123,
        headline: 'سرخی',
        body: body,
      );
      final broadsheet = suggestLayout(
        pageWidth: 1440,
        pageHeight: 2185,
        headline: 'سرخی',
        body: body,
      );
      expect(broadsheet.columns, greaterThanOrEqualTo(a4.columns));
      expect(a4.bodyHeight, greaterThan(0));
      expect(a4.storyWidth, lessThanOrEqualTo(794 - 48));
      // Longer body needs more height at same span (no fixed clip box).
      final longer = suggestLayout(
        pageWidth: 794,
        pageHeight: 1123,
        headline: 'سرخی',
        body: List.filled(900, 'khabar').join(' '),
      );
      expect(longer.bodyHeight, greaterThan(a4.bodyHeight));
      expect(longer.fitsPage, isFalse);
      expect(longer.warnings.join(), contains('continuation'));
    });

    test('photo rect preserves aspect, caption reserved, DPI warned', () {
      final s = suggestLayout(
        pageWidth: 794,
        pageHeight: 1123,
        headline: 'سرخی',
        body: List.filled(80, 'khabar').join(' '),
        hasPhoto: true,
        photoAspect: 2,
        photoPixels: (200, 100),
      );
      expect(s.photoRect, isNotNull);
      expect(s.photoRect!.width / s.photoRect!.height, closeTo(2, 0.01));
      expect(s.captionHeight, 30);
      expect(s.warnings.join(), contains('DPI'));
    });

    test('suggestion never alters content inputs', () {
      const headline = 'اصل سرخی  جوں کی توں';
      const body = 'پہلی لائن\nدوسری لائن  ';
      suggestLayout(
        pageWidth: 794,
        pageHeight: 1123,
        headline: headline,
        body: body,
      );
      expect(headline, 'اصل سرخی  جوں کی توں');
      expect(body, 'پہلی لائن\nدوسری لائن  ');
    });
  });

  group('photo placement', () {
    test('avoids masthead and headline, prefers free top area', () {
      final page = NewspaperPage(
        id: 'p',
        elements: [
          el('m', type: 'masthead', text: 'روزنامہ نگراں', w: 746, h: 110),
          el('h', type: 'headline', text: 'سرخی', y: 150, w: 746, h: 80),
        ],
      );
      final p = suggestPhotoPlacement(page, photoAspect: 4 / 3);
      expect(p.overlapsExisting, isFalse);
      expect(p.rect.y, greaterThanOrEqualTo(150 + 80));
      expect(p.rect.width / p.rect.height, closeTo(4 / 3, 0.01));
      expect(p.captionHeight, 30);
    });

    test('full page reports overlap instead of hiding it', () {
      final page = NewspaperPage(
        id: 'p',
        elements: [el('t', text: 'x', w: 746, h: 1075)],
      );
      final p = suggestPhotoPlacement(page);
      expect(p.overlapsExisting, isTrue);
      expect(p.warnings, isNotEmpty);
    });

    test('low DPI photo warned with effective dpi', () {
      final page = NewspaperPage(id: 'p');
      final p = suggestPhotoPlacement(page, photoPixels: (300, 225));
      expect(p.effectiveDpi, isNotNull);
      expect(p.effectiveDpi!, lessThan(150));
      expect(p.warnings.join(), contains('DPI'));
    });
  });

  group('auditPage typography + overflow', () {
    test('banner overflow and shape text overflow now detected', () {
      final page = NewspaperPage(
        id: 'p',
        elements: [
          el(
            'b',
            type: 'banner',
            text: List.filled(40, 'خبر').join(' '),
            w: 300,
            h: 50,
            fontSize: 36,
            fontWeight: 800,
          ),
          el(
            's',
            type: 'shape',
            text: List.filled(30, 'lafz').join(' '),
            y: 300,
            w: 160,
            h: 160,
            extra: {'shapeKind': 'star'},
            backgroundColorValue: 0xFFFFFFFF,
          ),
        ],
      );
      final c = codes(auditPage(page));
      expect(c, contains(AssistantCode.textOverflow));
      expect(c, contains(AssistantCode.shapeTextOverflow));
    });

    test('typography warnings: spacing, contrast, justify, direction', () {
      final page = NewspaperPage(
        id: 'p',
        elements: [
          el(
            't',
            text: List.filled(60, 'خبر').join(' '),
            w: 150,
            h: 600,
            fontSize: 10,
            lineHeight: 1.1,
            alignment: 'justify',
            textDirection: 'ltr',
            colorValue: 0xFFBBBBBB,
            extra: {'letterSpacing': 2.0},
          ),
        ],
      );
      final c = codes(auditPage(page));
      expect(
        c,
        containsAll([
          AssistantCode.bodyFontTooSmall,
          AssistantCode.lineHeightTooTight,
          AssistantCode.letterSpacingBreaksUrdu,
          AssistantCode.rtlDirectionMismatch,
          AssistantCode.justifyNarrowColumn,
          AssistantCode.lowContrast,
        ]),
      );
      expect(contrastRatio(0xFF000000, 0xFFFFFFFF), closeTo(21, 0.1));
      expect(contrastRatio(0xFFFFFFFF, 0xFFFFFFFF), closeTo(1, 0.01));
    });

    test('headline warnings: long, small, not bold (Gulzar exempt)', () {
      final page = NewspaperPage(
        id: 'p',
        elements: [
          el(
            'h',
            type: 'headline',
            text: List.filled(30, 'خبر').join(' '),
            w: 746,
            h: 300,
            fontSize: 18,
            fontWeight: 400,
          ),
          el(
            'g',
            type: 'headline',
            text: 'سرخی',
            y: 500,
            w: 746,
            h: 100,
            fontSize: 58,
            fontWeight: 400,
            fontFamily: 'Gulzar',
          ),
        ],
      );
      final issues = auditPage(page);
      final forH = codes(issues.where((i) => i.elementId == 'h').toList());
      expect(
        forH,
        containsAll([
          AssistantCode.headlineTooLong,
          AssistantCode.headlineTooSmall,
          AssistantCode.headlineNotBold,
        ]),
      );
      expect(
        codes(issues.where((i) => i.elementId == 'g').toList()),
        isNot(contains(AssistantCode.headlineNotBold)),
      );
    });

    test('linked baqia overflow detected only with project', () {
      final project = NewspaperProject.create();
      final page = project.pages.first;
      page.elements.addAll([
        el(
          'a',
          text: List.filled(400, 'lafz').join(' '),
          w: 200,
          h: 160,
          extra: {'linkGroup': 'g', 'linkOrder': 0},
        ),
        el(
          'b',
          text: '',
          x: 300,
          w: 200,
          h: 160,
          extra: {'linkGroup': 'g', 'linkOrder': 1},
        ),
      ]);
      expect(
        codes(auditPage(page, project: project)),
        contains(AssistantCode.linkedOverflow),
      );
      expect(
        codes(auditPage(page)),
        isNot(contains(AssistantCode.linkedOverflow)),
      );
    });

    test('clean story page has no errors and content untouched', () {
      const headline = 'شہر میں ترقی کا نیا منصوبہ';
      const body = 'یہ خبر کی تفصیل ہے جو ایڈیٹر نے خود لکھی ہے۔';
      final page = NewspaperPage(
        id: 'p',
        elements: [
          el(
            'm',
            type: 'masthead',
            text: 'روزنامہ نگراں',
            w: 500,
            h: 100,
            fontSize: 54,
            fontWeight: 800,
          ),
          el(
            'h',
            type: 'headline',
            text: headline,
            y: 150,
            w: 746,
            h: 110,
            fontSize: 40,
            fontWeight: 800,
          ),
          el('t', text: body, y: 280, w: 500, h: 200),
        ],
      );
      final issues = auditPage(page, isFirstPage: true);
      expect(
        issues.where((i) => i.severity == AssistantSeverity.error),
        isEmpty,
      );
      expect(page.elements[1].text, headline);
      expect(page.elements[2].text, body);
    });
  });

  group('auditPage photo / masthead / shapes / overlap', () {
    test('photo: missing, crop, caption, overlaps headline', () {
      final page = NewspaperPage(
        id: 'p',
        elements: [
          el(
            'h',
            type: 'headline',
            text: 'سرخی',
            w: 746,
            h: 90,
            fontSize: 40,
            fontWeight: 800,
          ),
          el(
            'ph',
            type: 'image',
            y: 60,
            w: 400,
            h: 100,
            extra: {'imagePath': '/tmp/a.jpg'},
          ),
          el('empty', type: 'image', y: 400, w: 300, h: 200),
        ],
      );
      final c = codes(auditPage(page, imagePixelSizes: {'ph': (400, 400)}));
      expect(
        c,
        containsAll([
          AssistantCode.photoMissing,
          AssistantCode.photoExcessiveCrop,
          AssistantCode.photoNoCaption,
          AssistantCode.photoOverlapsHeadline,
        ]),
      );
    });

    test('masthead: missing, duplicate, not at top, shrinks, empty', () {
      expect(
        codes(auditPage(NewspaperPage(id: 'p'), isFirstPage: true)),
        contains(AssistantCode.mastheadMissing),
      );
      expect(
        codes(auditPage(NewspaperPage(id: 'p'))),
        isNot(contains(AssistantCode.mastheadMissing)),
      );
      final page = NewspaperPage(
        id: 'p',
        elements: [
          el('m1', type: 'masthead', text: '', y: 400, w: 300, h: 80),
          el(
            'm2',
            type: 'masthead',
            text: List.filled(12, 'روزنامہ').join(' '),
            y: 520,
            w: 220,
            h: 80,
            fontSize: 60,
            fontWeight: 800,
          ),
        ],
      );
      final c = codes(auditPage(page, isFirstPage: true));
      expect(
        c,
        containsAll([
          AssistantCode.mastheadDuplicate,
          AssistantCode.mastheadNotAtTop,
          AssistantCode.mastheadEmpty,
          AssistantCode.mastheadTextShrinks,
        ]),
      );
    });

    test('shape unknown kind, obscures text; text overlap; wrap exempt', () {
      final page = NewspaperPage(
        id: 'p',
        elements: [
          el('t', text: 'خبر کی تفصیل', w: 400, h: 300),
          el(
            's',
            type: 'shape',
            w: 400,
            h: 300,
            zIndex: 5,
            backgroundColorValue: 0xFF14532D,
            extra: {'shapeKind': 'hexagon'},
          ),
          el('t2', text: 'دوسری خبر', x: 100, y: 100, w: 400, h: 300),
        ],
      );
      final c = codes(auditPage(page));
      expect(
        c,
        containsAll([
          AssistantCode.shapeUnknownKind,
          AssistantCode.shapeObscuresText,
          AssistantCode.elementOverlap,
        ]),
      );

      final wrapPage = NewspaperPage(
        id: 'p',
        elements: [
          el(
            'wt',
            text: 'خبر',
            w: 500,
            h: 400,
            extra: {'wrap': true, 'wrapPartnerId': 'wp'},
          ),
          el(
            'wp',
            type: 'image',
            text: 'caption',
            x: 300,
            y: 100,
            w: 200,
            h: 150,
            extra: {'imagePath': '/tmp/a.jpg'},
          ),
        ],
      );
      expect(
        codes(auditPage(wrapPage)),
        isNot(contains(AssistantCode.elementOverlap)),
      );
    });

    test('hidden elements are not audited', () {
      final page = NewspaperPage(
        id: 'p',
        elements: [
          el('h', type: 'headline', text: '', extra: {'hidden': true}),
        ],
      );
      expect(auditPage(page), isEmpty);
    });
  });
}
