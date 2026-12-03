/// Khabar Paste auto-design: parse a pasted story into
/// headline / sub-headline / summary / body and lay it out as ready
/// page elements in the chosen style.
///
/// Content rule (same as the AI layout helper): news is never
/// invented, summarised away or duplicated. Every word the editor
/// pasted appears exactly once across the parsed fields — the only
/// text removed is a recognised field label (`سرخی:` / `Headline:` /
/// `ذیلی سرخی:` / `خلاصہ:` …) and outer blank lines. No placeholder
/// headline is fabricated when the paste has none.
///
/// Layout styles are composable, covering every newspaper variant:
/// prominence (featured / standard / small / breaking / highlight)
/// × columns (single 1 / double 2 / multi 3+) × photo box or
/// no-image. Body columns are linked (`linkGroup`/`linkOrder`, full
/// text on order 0) exactly like the manual Columns/Baqia tool, so
/// display, PDF export and baqia continuation keep working.
library;

import 'dart:math' as math;

import '../models/project.dart';
import 'layout_tools.dart';

/// How prominent the story is on the page (darja).
enum KhabarProminence { featured, standard, small, breaking, highlight }

extension KhabarProminenceLabel on KhabarProminence {
  String get label => switch (this) {
    KhabarProminence.featured => 'Featured — bari khabar',
    KhabarProminence.standard => 'Standard',
    KhabarProminence.small => 'Small — chhoti khabar',
    KhabarProminence.breaking => 'Breaking',
    KhabarProminence.highlight => 'Highlight box',
  };

  /// Existing headline-hierarchy key, so Front-page Auto Layout
  /// ranks pasted stories without any extra wiring.
  String get hierarchy => switch (this) {
    KhabarProminence.featured => 'superLead',
    KhabarProminence.standard => 'lead',
    KhabarProminence.small => 'heading',
    KhabarProminence.breaking => 'blackBar',
    KhabarProminence.highlight => 'heading',
  };
}

/// User choices for one paste. [columns] 1 = single, 2 = double,
/// 3+ = multi. [withImage] adds an empty photo box (caption empty)
/// for the editor to fill; false = no-image layout, body takes the
/// full story width.
class KhabarPasteOptions {
  const KhabarPasteOptions({
    this.prominence = KhabarProminence.standard,
    this.columns = 2,
    this.withImage = false,
  });

  final KhabarProminence prominence;
  final int columns;
  final bool withImage;

  int get columnCount => columns.clamp(1, 4);

  KhabarPasteOptions copyWith({
    KhabarProminence? prominence,
    int? columns,
    bool? withImage,
  }) => KhabarPasteOptions(
    prominence: prominence ?? this.prominence,
    columns: columns ?? this.columns,
    withImage: withImage ?? this.withImage,
  );
}

/// A pasted story split into its editorial parts. Any field may be
/// empty; nothing is invented to fill a gap.
class ParsedKhabar {
  const ParsedKhabar({
    this.headline = '',
    this.subHeadline = '',
    this.summary = '',
    this.body = '',
    this.warnings = const [],
  });

  final String headline;
  final String subHeadline;

  /// Lead/summary paragraph, only when the paste carries it as its
  /// own paragraph (or a `خلاصہ:` label). Never copied out of the
  /// body, so it is never duplicated.
  final String summary;
  final String body;

  /// Machine-readable notes: `missingHeadline`, `missingBody`,
  /// `longHeadline`.
  final List<String> warnings;

  bool get isEmpty =>
      headline.isEmpty &&
      subHeadline.isEmpty &&
      summary.isEmpty &&
      body.isEmpty;

  /// All pasted words in order (labels removed) — the preservation
  /// invariant tests and callers can check against the raw paste.
  String get allText => [
    headline,
    subHeadline,
    summary,
    body,
  ].where((s) => s.isNotEmpty).join('\n');
}

const _headlineLabels = ['سرخی', 'ہیڈ لائن', 'ہیڈلائن', 'headline', 'title'];
const _subLabels = [
  'ذیلی سرخی',
  'سب ہیڈنگ',
  'sub-headline',
  'subheadline',
  'sub headline',
  'deck',
];
const _summaryLabels = ['خلاصہ', 'لیڈ', 'summary', 'lead'];

/// Returns (field, value) when [line] starts with a recognised
/// label, else null. Only the label itself is stripped.
(String, String)? _labelled(String line) {
  final lower = line.toLowerCase();
  for (final (field, labels) in [
    ('headline', _headlineLabels),
    ('sub', _subLabels),
    ('summary', _summaryLabels),
  ]) {
    for (final label in labels) {
      if (!lower.startsWith(label)) continue;
      final rest = line.substring(label.length).trimLeft();
      if (rest.startsWith(':') ||
          rest.startsWith('：') ||
          rest.startsWith('-')) {
        return (field, rest.substring(1).trim());
      }
    }
  }
  return null;
}

bool _endsSentence(String s) =>
    s.endsWith('۔') ||
    s.endsWith('.') ||
    s.endsWith('!') ||
    s.endsWith('؟') ||
    s.endsWith('?');

/// Splits [raw] into headline / sub-headline / summary / body.
///
/// Heuristics, in order (explicit labels always win):
/// 1. Leading labelled lines (`سرخی:` etc.) fill their field.
/// 2. Otherwise a first line of ≤90 chars with more content after
///    it is the headline. A lone short line is headline-only; a
///    lone long paragraph is body-only (no fake headline).
/// 3. The next line is the sub-headline when it is short (≤110),
///    more content follows, and it does not end a sentence — so a
///    short first body sentence is never stolen as a sub-head.
/// 4. The next paragraph is the summary when it is ≤320 chars and
///    at least one more paragraph follows; with only one paragraph
///    left it stays body (no empty body, no duplication).
/// 5. Everything else is body, paragraph breaks preserved.
ParsedKhabar parseKhabar(String raw) {
  final lines = raw
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n')
      .map((l) => l.trim())
      .toList();
  var i = 0;
  void skipBlanks() {
    while (i < lines.length && lines[i].isEmpty) {
      i++;
    }
  }

  bool hasMoreAfter(int index) =>
      lines.skip(index + 1).any((l) => l.isNotEmpty);

  var headline = '';
  var sub = '';
  var summary = '';

  // 1. Explicit labels at the top, any order, each field once.
  skipBlanks();
  while (i < lines.length && lines[i].isNotEmpty) {
    final hit = _labelled(lines[i]);
    if (hit == null) break;
    final (field, value) = hit;
    if (field == 'headline' && headline.isEmpty) {
      headline = value;
    } else if (field == 'sub' && sub.isEmpty) {
      sub = value;
    } else if (field == 'summary' && summary.isEmpty) {
      summary = value;
    } else {
      break; // duplicate label: keep the line as body content
    }
    i++;
    skipBlanks();
  }

  // 2. Headline from the first line.
  skipBlanks();
  if (headline.isEmpty && i < lines.length) {
    final first = lines[i];
    if (first.length <= 90 && (hasMoreAfter(i) || sub.isNotEmpty)) {
      headline = first;
      i++;
    } else if (!hasMoreAfter(i) && first.length <= 90) {
      headline = first; // lone short line: headline only
      i++;
    }
    // else: long first line stays body; missingHeadline warning.
  }

  // 3. Sub-headline: short, non-sentence line with content after.
  skipBlanks();
  if (sub.isEmpty && headline.isNotEmpty && i < lines.length) {
    final candidate = lines[i];
    if (candidate.length <= 110 &&
        hasMoreAfter(i) &&
        !_endsSentence(candidate) &&
        _labelled(candidate) == null) {
      sub = candidate;
      i++;
    }
  }

  // 4. Summary: a short paragraph with another paragraph after it.
  skipBlanks();
  if (summary.isEmpty && headline.isNotEmpty && i < lines.length) {
    var j = i;
    final para = <String>[];
    while (j < lines.length && lines[j].isNotEmpty) {
      para.add(lines[j]);
      j++;
    }
    final text = para.join('\n');
    if (text.length <= 320 && hasMoreAfter(j - 1)) {
      summary = text;
      i = j;
    }
  }

  // 5. Body: the rest, blank-line paragraph breaks preserved
  // (runs of blanks collapse to one; outer blanks trimmed).
  final bodyLines = <String>[];
  var pendingBlank = false;
  for (; i < lines.length; i++) {
    if (lines[i].isEmpty) {
      pendingBlank = bodyLines.isNotEmpty;
    } else {
      if (pendingBlank) bodyLines.add('');
      pendingBlank = false;
      bodyLines.add(lines[i]);
    }
  }
  final body = bodyLines.join('\n');

  return ParsedKhabar(
    headline: headline,
    subHeadline: sub,
    summary: summary,
    body: body,
    warnings: [
      if (headline.isEmpty && (body.isNotEmpty || summary.isNotEmpty))
        'missingHeadline',
      if (body.isEmpty && headline.isNotEmpty) 'missingBody',
      if (headline.length > 90) 'longHeadline',
    ],
  );
}

/// Sensible defaults from story length; the editor can override
/// every choice in the paste dialog.
KhabarPasteOptions suggestKhabarOptions(ParsedKhabar parsed) {
  final len = parsed.body.length + parsed.summary.length;
  return KhabarPasteOptions(columns: len < 350 ? 1 : (len < 1000 ? 2 : 3));
}

/// Result of laying out one story: elements ready to add to a page
/// (caller owns undo/selection), plus overflow for baqia handling.
class KhabarLayoutResult {
  const KhabarLayoutResult({
    required this.elements,
    required this.bodyElements,
    required this.linkGroup,
    required this.overflowChars,
    required this.bottomY,
  });

  final List<PageElement> elements;

  /// Linked body columns in flow order (full text on the first).
  final List<PageElement> bodyElements;

  /// Group id for baqia linking (set whenever there is a body,
  /// even single-column, whose box only gets `linkGroup` in its
  /// extra if a continuation page is actually needed).
  final String? linkGroup;

  /// Body characters that do not fit the columns at this height —
  /// caller adds baqia continuation boxes on the next page(s).
  final int overflowChars;

  /// Y just below the story block.
  final double bottomY;
}

double _textHeight(String text, double width, double fontSize, double lh) {
  if (text.isEmpty || width <= 0) return 0;
  final charsPerLine = math.max(1, (width / (fontSize * 0.48)).floor());
  var lines = 0;
  for (final segment in text.split('\n')) {
    lines += segment.isEmpty
        ? 1
        : math.max(1, (segment.length / charsPerLine).ceil());
  }
  return lines * fontSize * lh + 10;
}

/// Builds the styled elements for [parsed] inside a page of
/// [pageWidth]×[pageHeight], starting at [topY] (below the
/// masthead). Narrow styles (small/highlight) anchor to the right,
/// the RTL start side. Nothing is added to any page here.
KhabarLayoutResult buildKhabarElements({
  required ParsedKhabar parsed,
  required KhabarPasteOptions options,
  required double pageWidth,
  required double pageHeight,
  double margin = 24,
  double topY = 130,
  String Function(String prefix)? idFactory,
}) {
  final newIdFn = idFactory ?? newId;
  final prominence = options.prominence;
  final columns = options.columnCount;
  final contentW = math.max(120.0, pageWidth - margin * 2);
  final storyW = switch (prominence) {
    KhabarProminence.small => contentW * 0.48,
    KhabarProminence.highlight => contentW * 0.64,
    _ => contentW,
  };
  final storyX = margin + contentW - storyW; // RTL: right anchored
  final group = newIdFn('khabar');
  final elements = <PageElement>[];
  final bodyElements = <PageElement>[];
  var y = topY;

  Map<String, dynamic> extra(String kind) => {
    'kind': kind,
    'khabarStyle': prominence.name,
    'khabarColumns': columns,
    'khabarGroup': group,
    'khabarWithImage': options.withImage,
  };

  // Breaking chrome: red tag above the headline. This is style
  // furniture chosen by the editor, not pasted content.
  if (prominence == KhabarProminence.breaking) {
    const tagH = 34.0;
    elements.add(
      PageElement(
        id: newIdFn('banner'),
        type: 'banner',
        text: 'بریکنگ نیوز',
        x: storyX,
        y: y,
        width: storyW,
        height: tagH,
        fontSize: 22,
        fontWeight: 800,
        alignment: 'center',
        colorValue: 0xFFFFFFFF,
        backgroundColorValue: 0xFFB71C1C,
        extra: extra('breaking-tag'),
      ),
    );
    y += tagH + 6;
  }

  if (parsed.headline.isNotEmpty) {
    final font = switch (prominence) {
      KhabarProminence.featured => (pageWidth * 0.075).clamp(34.0, 96.0),
      KhabarProminence.standard => (pageWidth * 0.052).clamp(28.0, 72.0),
      KhabarProminence.small => (pageWidth * 0.034).clamp(20.0, 44.0),
      KhabarProminence.breaking => (pageWidth * 0.045).clamp(24.0, 60.0),
      KhabarProminence.highlight => (pageWidth * 0.042).clamp(24.0, 56.0),
    };
    final h = math.max(
      font * 1.5,
      _textHeight(parsed.headline, storyW - 16, font, 1.45),
    );
    elements.add(
      PageElement(
        id: newIdFn('headline'),
        type: 'headline',
        text: parsed.headline,
        x: storyX,
        y: y,
        width: storyW,
        height: h,
        fontSize: font,
        fontWeight: 800,
        alignment: 'center',
        lineHeight: 1.45,
        colorValue: prominence == KhabarProminence.breaking
            ? 0xFFFFFFFF
            : 0xFF000000,
        backgroundColorValue: switch (prominence) {
          KhabarProminence.breaking => 0xFFB71C1C,
          KhabarProminence.highlight => 0xFFF9A825,
          _ => null,
        },
        extra: {
          ...extra('story-headline'),
          'hierarchy': prominence.hierarchy,
          'autoFit': true,
          // Featured: double rule box. Highlight: yellow border.
          // (borderPresets indices in layout_tools.)
          if (prominence == KhabarProminence.featured) 'borderPreset': 3,
          if (prominence == KhabarProminence.highlight) 'borderPreset': 6,
        },
      ),
    );
    y += h + 6;
  }

  if (parsed.subHeadline.isNotEmpty) {
    final font = switch (prominence) {
      KhabarProminence.featured => 26.0,
      KhabarProminence.small => 18.0,
      _ => 22.0,
    };
    final h = math.max(
      font * 1.5,
      _textHeight(parsed.subHeadline, storyW - 16, font, 1.5),
    );
    elements.add(
      PageElement(
        id: newIdFn('banner'),
        type: 'banner',
        text: parsed.subHeadline,
        x: storyX,
        y: y,
        width: storyW,
        height: h,
        fontSize: font,
        fontWeight: 700,
        alignment: 'center',
        lineHeight: 1.5,
        colorValue: prominence == KhabarProminence.highlight
            ? 0xFF000000
            : 0xFFB71C1C,
        backgroundColorValue: prominence == KhabarProminence.highlight
            ? 0xFFFFF8E1
            : null,
        extra: extra('deck'),
      ),
    );
    y += h + 6;
  }

  if (parsed.summary.isNotEmpty) {
    final font = prominence == KhabarProminence.featured ? 19.0 : 17.0;
    final h = math.max(
      font * 1.7,
      _textHeight(parsed.summary, storyW - 20, font, 1.6),
    );
    elements.add(
      PageElement(
        id: newIdFn('text'),
        type: 'text',
        text: parsed.summary,
        x: storyX,
        y: y,
        width: storyW,
        height: h,
        fontSize: font,
        fontWeight: 700,
        alignment: 'justify',
        lineHeight: 1.6,
        backgroundColorValue: switch (prominence) {
          KhabarProminence.highlight => 0xFFFFF8E1,
          KhabarProminence.featured => 0xFFF5F5F5,
          _ => null,
        },
        extra: {
          ...extra('summary'),
          'inset': 8.0,
          if (prominence == KhabarProminence.highlight)
            'borderPreset': 6
          else if (prominence == KhabarProminence.featured)
            'borderPreset': 1,
          if (prominence == KhabarProminence.highlight) ...{
            'highlightMode': 'bg',
            'highlightColorValue': 0xFFFFF8E1,
          },
        },
      ),
    );
    y += h + 8;
  }

  // Photo box + body area. Featured/small: photo full story width
  // above the body. Others: photo on the left, body columns in the
  // remaining right-hand area. No-image: body takes the full width.
  final bodyTop = y;
  var bodyX = storyX;
  var bodyW = storyW;
  var imageBottom = y;
  if (options.withImage) {
    final fullWidthPhoto =
        prominence == KhabarProminence.featured ||
        prominence == KhabarProminence.small ||
        columns == 1;
    final imageW = fullWidthPhoto ? storyW : storyW * 0.42;
    final imageH = fullWidthPhoto
        ? (imageW * 0.42).clamp(110.0, pageHeight * 0.30)
        : (imageW * 0.75).clamp(110.0, pageHeight * 0.30);
    elements.add(
      PageElement(
        id: newIdFn('image'),
        type: 'image',
        text: '', // caption: editor writes it after adding the photo
        x: storyX,
        y: y,
        width: imageW,
        height: imageH,
        extra: {...extra('khabar-image'), 'placeholder': true},
      ),
    );
    imageBottom = y + imageH + 8;
    if (fullWidthPhoto) {
      y = imageBottom;
    } else {
      bodyX = storyX + imageW + 12;
      bodyW = storyW - imageW - 12;
    }
  }

  var overflowChars = 0;
  var bottomY = math.max(y, imageBottom);
  if (parsed.body.isNotEmpty) {
    final font = switch (prominence) {
      KhabarProminence.featured => 17.0,
      KhabarProminence.small => 14.5,
      _ => 16.0,
    };
    const lh = 1.6;
    const gutter = 10.0;
    final colW = (bodyW - gutter * (columns - 1)) / columns;
    // Height the columns need vs height left on the page.
    final charsPerLine = math.max(1, (colW / (font * 0.48)).floor());
    var totalLines = 0;
    for (final segment in parsed.body.split('\n')) {
      totalLines += segment.isEmpty
          ? 1
          : math.max(1, (segment.length / charsPerLine).ceil());
    }
    final double neededH = (totalLines / columns).ceil() * font * lh + 12;
    final availableH = pageHeight - margin - y;
    final double bodyH = neededH
        .clamp(60.0, math.max(60.0, availableH))
        .toDouble();
    final linkGroup = columns > 1 ? group : null;
    for (var c = 0; c < columns; c++) {
      // RTL: first column is the rightmost.
      final x = bodyX + (columns - 1 - c) * (colW + gutter);
      final box = PageElement(
        id: newIdFn('text'),
        type: 'text',
        text: c == 0 ? parsed.body : '',
        x: x,
        y: y,
        width: colW,
        height: bodyH,
        fontSize: font,
        fontWeight: 400,
        alignment: 'justify',
        lineHeight: lh,
        backgroundColorValue: prominence == KhabarProminence.highlight
            ? 0xFFFFF8E1
            : null,
        extra: {
          ...extra('khabar-body'),
          'linkGroup': ?linkGroup,
          if (linkGroup != null) 'linkOrder': c,
          if (prominence == KhabarProminence.highlight) ...{
            'borderPreset': 6,
            'highlightMode': 'bg',
            'highlightColorValue': 0xFFFFF8E1,
          },
        },
      );
      bodyElements.add(box);
      elements.add(box);
    }
    overflowChars = splitByCapacities(
      parsed.body,
      bodyElements.map(elementCapacity).toList(),
    ).overflow.length;
    bottomY = math.max(bottomY, y + bodyH);
    // Side photo taller than the body still bounds the story block.
    if (imageBottom > bottomY) bottomY = imageBottom;
  } else if (options.withImage) {
    bottomY = imageBottom;
  }
  // bodyTop is where columns start; kept for readability of the
  // side-photo geometry above (body y == bodyTop when side photo).
  assert(bodyTop <= bottomY || elements.isEmpty);

  return KhabarLayoutResult(
    elements: elements,
    bodyElements: bodyElements,
    linkGroup: bodyElements.isNotEmpty ? group : null,
    overflowChars: overflowChars,
    bottomY: bottomY,
  );
}
