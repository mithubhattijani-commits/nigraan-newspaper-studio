/// Offline layout assistant: layout / headline-size / photo-placement
/// suggestions, overflow detection and typography warnings.
///
/// Honest scope: this is local rule-based geometry, NOT a connected AI
/// model and NOT a news writer. It NEVER alters, rewrites, translates,
/// summarises or invents content — every function only *measures* the
/// editor's own text (length, script, line breaks) and returns sizes,
/// rectangles and warnings. Applying a suggestion changes geometry
/// only; the words stay exactly as the editor wrote them.
///
/// Why it exists (audit gaps it fills):
/// - AI helper applied fixed 70/200-high boxes at y=24, so long stories
///   silently clipped and new boxes overlapped the masthead/existing
///   elements. [suggestLayout] sizes boxes from the actual text and
///   [suggestPhotoPlacement] / the apply path start below existing
///   content.
/// - Preflight skipped overflow for banner/masthead/table/shape text
///   and for linked (baqia) columns, and had no typography checks
///   (Nastaliq line-height clipping, letter-spacing breaking Urdu
///   letter joining, low contrast, justify in a narrow column,
///   headline weight/size), no masthead checks (missing/duplicate/
///   not-at-top/silently shrunk by FittedBox) and no overlap checks.
///   [auditPage] covers those; preflight keeps its original contract.
library;

import 'dart:math' as math;

import '../models/project.dart';
import 'layout_tools.dart' show linkedOverflow;

// ---------------------------------------------------------------------------
// Value objects
// ---------------------------------------------------------------------------

enum AssistantSeverity { error, warning, info }

enum AssistantCode {
  textOverflow,
  linkedOverflow,
  longWordOverflow,
  headlineTooLong,
  headlineTooSmall,
  headlineNotBold,
  bodyFontTooSmall,
  lineHeightTooTight,
  lineHeightTooLoose,
  letterSpacingBreaksUrdu,
  lowContrast,
  justifyNarrowColumn,
  rtlDirectionMismatch,
  emptyHeadline,
  photoMissing,
  photoLowDpi,
  photoExcessiveCrop,
  photoTooSmall,
  photoNoCaption,
  photoOverlapsHeadline,
  mastheadMissing,
  mastheadDuplicate,
  mastheadNotAtTop,
  mastheadTextShrinks,
  mastheadEmpty,
  shapeUnknownKind,
  shapeTextOverflow,
  shapeObscuresText,
  elementOverlap,
}

class AssistantIssue {
  const AssistantIssue(
    this.code,
    this.severity,
    this.elementId,
    this.message, {
    this.suggestion,
  });
  final AssistantCode code;
  final AssistantSeverity severity;

  /// Element the issue belongs to; '' for page-level issues.
  final String elementId;
  final String message;

  /// Safe fix hint (geometry/style only — never a content rewrite).
  final String? suggestion;
  @override
  String toString() => '[${severity.name}] ${code.name} $elementId: $message';
}

/// Axis-aligned rectangle in page units (A4 = 794x1123 @96dpi).
class AssistantRect {
  const AssistantRect(this.x, this.y, this.width, this.height);
  final double x, y, width, height;
  double get right => x + width;
  double get bottom => y + height;
  double overlapArea(AssistantRect o) {
    final w = math.min(right, o.right) - math.max(x, o.x);
    final h = math.min(bottom, o.bottom) - math.max(y, o.y);
    return (w <= 0 || h <= 0) ? 0 : w * h;
  }

  @override
  String toString() =>
      'AssistantRect(${x.round()},${y.round()} '
      '${width.round()}x${height.round()})';
}

class TextFitEstimate {
  const TextFitEstimate({
    required this.linesNeeded,
    required this.linesFit,
    required this.charsPerLine,
    required this.visibleChars,
    required this.neededHeight,
    required this.hasLongWord,
  });
  final int linesNeeded;
  final int linesFit;
  final int charsPerLine;
  final int visibleChars;

  /// Height the text needs at this size/width (incl. vertical padding).
  final double neededHeight;

  /// A single word wider than the box (will clip / break mid-word).
  final bool hasLongWord;
  bool get fits => linesNeeded <= linesFit && !hasLongWord;
  int get overflowLines => math.max(0, linesNeeded - linesFit);

  /// Rough characters that fall outside the box.
  int get overflowChars => overflowLines == 0
      ? 0
      : math.min(visibleChars, overflowLines * charsPerLine);
}

class HeadlineSizeSuggestion {
  const HeadlineSizeSuggestion({
    required this.fontSize,
    required this.estimatedLines,
    required this.fits,
    required this.neededHeight,
  });
  final double fontSize;
  final int estimatedLines;

  /// False when even the minimum size needs more than maxLines.
  final bool fits;
  final double neededHeight;
}

class LayoutSuggestion {
  const LayoutSuggestion({
    required this.columns,
    required this.storyWidth,
    required this.headlineFontSize,
    required this.headlineHeight,
    required this.headlineLines,
    required this.bodyFontSize,
    required this.bodyHeight,
    required this.photoRect,
    required this.captionHeight,
    required this.totalHeight,
    required this.fitsPage,
    required this.warnings,
  });

  /// Column span suggested for this story on this page width.
  final int columns;
  final double storyWidth;
  final double headlineFontSize;
  final double headlineHeight;
  final int headlineLines;
  final double bodyFontSize;

  /// Height the body actually needs — never a fixed clip height.
  final double bodyHeight;

  /// Photo box relative to the story block origin, or null.
  final AssistantRect? photoRect;
  final double captionHeight;
  final double totalHeight;

  /// True when the whole block fits between topY and the bottom margin.
  final bool fitsPage;
  final List<String> warnings;
}

class PhotoPlacement {
  const PhotoPlacement({
    required this.rect,
    required this.captionHeight,
    required this.overlapsExisting,
    required this.effectiveDpi,
    required this.warnings,
  });
  final AssistantRect rect;

  /// Space to reserve under the photo for its caption.
  final double captionHeight;
  final bool overlapsExisting;

  /// Null when the source pixel size is unknown.
  final double? effectiveDpi;
  final List<String> warnings;
  double get totalHeight => rect.height + captionHeight;
}

// ---------------------------------------------------------------------------
// Text measurement (measure only — content is never modified)
// ---------------------------------------------------------------------------

bool _isCombining(int r) =>
    (r >= 0x064B && r <= 0x0652) || // Arabic vowel marks
    r == 0x0670 ||
    r == 0x200C || // ZWNJ
    r == 0x200D; // ZWJ

/// Visible character count: runes minus combining marks / joiners,
/// so vocalised Urdu is not over-counted.
int visibleLength(String text) =>
    text.runes.where((r) => !_isCombining(r)).length;

bool hasUrduScript(String text) => text.runes.any(
  (r) =>
      (r >= 0x0600 && r <= 0x06FF) ||
      (r >= 0x0750 && r <= 0x077F) ||
      (r >= 0xFB50 && r <= 0xFDFF) ||
      (r >= 0xFE70 && r <= 0xFEFF),
);

/// Average glyph width as a fraction of font size. Nastaliq/Gulzar run
/// wider than Naskh/Latin; bold adds a little. Calibrated to the
/// existing capacity estimators (0.48–0.50) so warnings agree with
/// preflight instead of contradicting it.
double _charWidthFactor(String text, String fontFamily, int fontWeight) {
  final urdu = hasUrduScript(text);
  var f = switch (fontFamily) {
    'Noto Nastaliq Urdu' || 'Gulzar' => 0.50,
    'Noto Naskh Arabic' => 0.46,
    _ => urdu ? 0.48 : 0.50,
  };
  if (fontWeight >= 700) f *= 1.04;
  return f;
}

/// Word-wrap simulation: how many lines [text] needs in a box of
/// [width]x[height] at [fontSize]/[lineHeight]. Explicit line breaks
/// are honoured; a word wider than the box counts as wrapped lines
/// and sets [TextFitEstimate.hasLongWord].
TextFitEstimate estimateTextFit(
  String text, {
  required double width,
  required double height,
  required double fontSize,
  double lineHeight = 1.8,
  String fontFamily = 'Noto Nastaliq Urdu',
  int fontWeight = 400,
  double horizontalPadding = 16,
  double verticalPadding = 12,
}) {
  final size = fontSize <= 0 ? 16.0 : fontSize;
  final lh = math.max(0.9, lineHeight);
  final usableW = math.max(10.0, width - horizontalPadding);
  final factor = _charWidthFactor(text, fontFamily, fontWeight);
  final charsPerLine = math.max(1, (usableW / (size * factor)).floor());
  var lines = 0;
  var longWord = false;
  final trimmed = text.trim();
  if (trimmed.isNotEmpty) {
    for (final paragraph in trimmed.split('\n')) {
      final words = paragraph
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .toList();
      if (words.isEmpty) {
        lines++; // blank line still takes a line
        continue;
      }
      var lineLen = 0;
      var paraLines = 1;
      for (final word in words) {
        final wl = visibleLength(word);
        if (wl > charsPerLine) {
          longWord = true;
          if (lineLen > 0) paraLines++;
          paraLines += (wl / charsPerLine).ceil() - 1;
          lineLen = wl % charsPerLine;
          continue;
        }
        final add = lineLen == 0 ? wl : wl + 1;
        if (lineLen + add > charsPerLine) {
          paraLines++;
          lineLen = wl;
        } else {
          lineLen += add;
        }
      }
      lines += paraLines;
    }
  }
  final linePx = size * lh;
  final linesFit = height.isFinite
      ? math.max(0, ((height - verticalPadding) / linePx).floor())
      : 1 << 30;
  return TextFitEstimate(
    linesNeeded: lines,
    linesFit: linesFit,
    charsPerLine: charsPerLine,
    visibleChars: visibleLength(trimmed),
    neededHeight: lines * linePx + verticalPadding,
    hasLongWord: longWord,
  );
}

/// Largest headline size (step 2) that fits [headline] in [boxWidth]
/// within [maxLines]. Long headlines automatically get a smaller
/// size instead of overflowing; short lead headlines can go large.
HeadlineSizeSuggestion suggestHeadlineFontSize(
  String headline, {
  required double boxWidth,
  int maxLines = 2,
  double minSize = 18,
  double maxSize = 72,
  double lineHeight = 1.5,
  String fontFamily = 'Noto Nastaliq Urdu',
}) {
  HeadlineSizeSuggestion at(double size, bool fits) {
    final est = estimateTextFit(
      headline,
      width: boxWidth,
      height: double.infinity,
      fontSize: size,
      lineHeight: lineHeight,
      fontFamily: fontFamily,
      fontWeight: 800,
    );
    return HeadlineSizeSuggestion(
      fontSize: size,
      estimatedLines: est.linesNeeded,
      fits: fits,
      neededHeight: est.neededHeight,
    );
  }

  if (headline.trim().isEmpty) return at(minSize, true);
  for (var size = maxSize; size >= minSize; size -= 2) {
    final est = estimateTextFit(
      headline,
      width: boxWidth,
      height: double.infinity,
      fontSize: size,
      lineHeight: lineHeight,
      fontFamily: fontFamily,
      fontWeight: 800,
    );
    if (est.linesNeeded <= maxLines && !est.hasLongWord) {
      return at(size, true);
    }
  }
  return at(minSize, false);
}

/// WCAG contrast ratio between two ARGB colours (1.0–21.0).
double contrastRatio(int fgArgb, int bgArgb) {
  double lum(int argb) {
    double chan(int v) {
      final s = v / 255;
      return s <= 0.03928
          ? s / 12.92
          : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
    }

    return 0.2126 * chan((argb >> 16) & 0xFF) +
        0.7152 * chan((argb >> 8) & 0xFF) +
        0.0722 * chan(argb & 0xFF);
  }

  final a = lum(fgArgb);
  final b = lum(bgArgb);
  final hi = math.max(a, b);
  final lo = math.min(a, b);
  return (hi + 0.05) / (lo + 0.05);
}

// ---------------------------------------------------------------------------
// Layout suggestion for one story
// ---------------------------------------------------------------------------

/// Suggests column span, headline size, body height and (optionally)
/// photo placement for one story. [topY] is where the block would
/// start; [fitsPage] is judged against the bottom margin. Geometry
/// only — headline/body text is measured, never changed.
LayoutSuggestion suggestLayout({
  required double pageWidth,
  required double pageHeight,
  required String headline,
  required String body,
  double margin = 24,
  double topY = 24,
  bool hasPhoto = false,
  double photoAspect = 4 / 3, // width / height
  (int, int)? photoPixels,
}) {
  final warnings = <String>[];
  final usableW = math.max(120.0, pageWidth - margin * 2);
  final usableH = math.max(120.0, pageHeight - margin * 2);
  const gutter = 16.0;
  // A readable Urdu column is ~150–230 units wide on any page size;
  // broadsheet therefore gets more columns than A4 (the old helper
  // divided every page by 3).
  final targetColW = (pageWidth * 0.23).clamp(150.0, 230.0);
  final maxColumns = math.max(
    1,
    ((usableW + gutter) / (targetColW + gutter)).floor(),
  );
  final colW = (usableW - gutter * (maxColumns - 1)) / maxColumns;

  const bodySize = 16.0;
  const bodyLineHeight = 1.8;
  double storyWidthFor(int span) => colW * span + gutter * (span - 1);
  double bodyHeightFor(int span) => body.trim().isEmpty
      ? 0
      : estimateTextFit(
          body,
          width: storyWidthFor(span),
          height: double.infinity,
          fontSize: bodySize,
          lineHeight: bodyLineHeight,
        ).neededHeight;

  // Smallest span that keeps the body within ~55% of the page height;
  // very short items stay 1 column, leads may span wider.
  var columns = maxColumns;
  for (var span = 1; span <= maxColumns; span++) {
    if (bodyHeightFor(span) <= usableH * 0.55) {
      columns = span;
      break;
    }
  }
  if (body.trim().isEmpty) columns = math.min(2, maxColumns);
  // Prominence floor: a medium/long story should not sit in one narrow
  // column just because a tall page can fit its height there.
  final bodyChars = visibleLength(body);
  final minSpan = bodyChars > 900 ? 3 : (bodyChars > 250 ? 2 : 1);
  columns = math.max(columns, math.min(minSpan, maxColumns));
  final storyWidth = storyWidthFor(columns);

  final headlineSug = suggestHeadlineFontSize(
    headline,
    boxWidth: storyWidth,
    maxLines: 2,
    maxSize: columns >= 3 ? 64 : (columns == 2 ? 48 : 36),
  );
  if (visibleLength(headline) > 90) {
    warnings.add(
      'Headline is very long (${visibleLength(headline)} characters) — '
      'set at ${headlineSug.fontSize.round()}pt it still takes '
      '${headlineSug.estimatedLines} line(s).',
    );
  }
  if (!headlineSug.fits) {
    warnings.add(
      'Headline will take more than 2 lines at this column width — '
      'give it more columns or let the editor shorten the headline.',
    );
  }

  final bodyHeight = bodyHeightFor(columns);
  if (body.trim().isEmpty) {
    warnings.add('Only a headline; no body text found.');
  }

  AssistantRect? photoRect;
  var captionHeight = 0.0;
  if (hasPhoto) {
    captionHeight = 30;
    final aspect = photoAspect <= 0 ? 4 / 3 : photoAspect;
    var pw = math.min(storyWidth * 0.55, usableW * 0.45);
    var ph = pw / aspect;
    final maxPh = usableH * 0.32;
    if (ph > maxPh) {
      ph = maxPh;
      pw = ph * aspect;
    }
    // RTL page: photo sits on the left of the story block, text right.
    photoRect = AssistantRect(0, headlineSug.neededHeight + 10, pw, ph);
    if (photoPixels != null && pw > 0) {
      final dpi = math.min(
        photoPixels.$1 / (pw / 96),
        photoPixels.$2 / (ph / 96),
      );
      if (dpi < 150) {
        warnings.add(
          'Photo is ~${dpi.round()} DPI at this size (below 150) — '
          'it may print blurry; keep it smaller or use a larger photo.',
        );
      }
    }
  }

  final belowHeadline = photoRect == null
      ? bodyHeight
      : math.max(bodyHeight, photoRect.height + captionHeight);
  final totalHeight = headlineSug.neededHeight + 10 + belowHeadline;
  final fitsPage = topY + totalHeight <= pageHeight - margin;
  if (!fitsPage) {
    warnings.add(
      'This story will not fit fully on this page '
      '(needs ~${totalHeight.round()} units) — move the continuation to another page '
      'or add columns. No text was cut.',
    );
  }
  return LayoutSuggestion(
    columns: columns,
    storyWidth: storyWidth,
    headlineFontSize: headlineSug.fontSize,
    headlineHeight: headlineSug.neededHeight,
    headlineLines: headlineSug.estimatedLines,
    bodyFontSize: bodySize,
    bodyHeight: bodyHeight,
    photoRect: photoRect,
    captionHeight: captionHeight,
    totalHeight: totalHeight,
    fitsPage: fitsPage,
    warnings: warnings,
  );
}

// ---------------------------------------------------------------------------
// Photo placement on an existing page
// ---------------------------------------------------------------------------

bool _isHidden(PageElement e) => e.extra['hidden'] == true;

/// Finds a photo box that avoids existing content (headline, masthead,
/// text, other photos), preferring the top of the page below the
/// masthead and the left side (RTL reading order). Aspect is always
/// preserved; if no free spot exists the least-overlapping spot is
/// returned with [PhotoPlacement.overlapsExisting] set — the caller
/// decides, nothing is moved automatically.
PhotoPlacement suggestPhotoPlacement(
  NewspaperPage page, {
  double photoAspect = 4 / 3,
  (int, int)? photoPixels,
  double margin = 24,
  double? preferredWidth,
  String? ignoreElementId,
}) {
  final warnings = <String>[];
  final usableW = math.max(80.0, page.width - margin * 2);
  final usableH = math.max(80.0, page.height - margin * 2);
  final aspect = photoAspect <= 0 ? 4 / 3 : photoAspect;
  var pw = (preferredWidth ?? math.min(usableW * 0.42, 380))
      .clamp(60.0, usableW)
      .toDouble();
  var ph = pw / aspect;
  final maxPh = usableH * 0.38;
  if (ph > maxPh) {
    ph = maxPh;
    pw = ph * aspect;
  }

  final obstacles = <AssistantRect>[];
  var belowMasthead = margin;
  for (final e in page.elements) {
    if (_isHidden(e) || e.id == ignoreElementId) continue;
    if (e.type == 'masthead' || e.extra['kind'] == 'peshani') {
      belowMasthead = math.max(belowMasthead, e.y + e.height + 12);
    }
    // Shapes/lines are background furniture; text-like boxes and
    // photos are what a new photo must not cover.
    if (const {
      'text',
      'headline',
      'banner',
      'masthead',
      'image',
      'table',
    }.contains(e.type)) {
      obstacles.add(AssistantRect(e.x, e.y, e.width, e.height));
    }
  }

  const gap = 12.0;
  final xs = <double>{margin, page.width - margin - pw, (page.width - pw) / 2};
  final ys = <double>{belowMasthead, margin};
  for (final o in obstacles) {
    xs.add(o.right + gap);
    xs.add(o.x - gap - pw);
    ys.add(o.bottom + gap);
    ys.add(o.y - gap - ph);
  }

  AssistantRect? best;
  var bestOverlap = double.infinity;
  var bestScore = double.infinity;
  for (final rawY in ys) {
    for (final rawX in xs) {
      final x = rawX.clamp(margin, math.max(margin, page.width - margin - pw));
      final y = rawY.clamp(margin, math.max(margin, page.height - margin - ph));
      final rect = AssistantRect(x.toDouble(), y.toDouble(), pw, ph);
      var overlap = 0.0;
      for (final o in obstacles) {
        overlap += rect.overlapArea(o);
      }
      // Prefer: no overlap, then near the top (below masthead), then left.
      final score = overlap * 1000 + (y - belowMasthead).abs() + x * 0.1;
      if (overlap < bestOverlap ||
          (overlap == bestOverlap && score < bestScore)) {
        best = rect;
        bestOverlap = overlap;
        bestScore = score;
      }
    }
  }
  final rect = best ?? AssistantRect(margin, belowMasthead, pw, ph);
  final overlaps = bestOverlap > 0;
  if (overlaps) {
    warnings.add(
      'No free space for a photo on the page — this spot has the '
      'least overlap; free up some space first.',
    );
  }
  double? dpi;
  if (photoPixels != null) {
    dpi = math.min(photoPixels.$1 / (pw / 96), photoPixels.$2 / (ph / 96));
    if (dpi < 150) {
      warnings.add(
        'Photo is ~${dpi.round()} DPI at this size (below 150) — '
        'keep it smaller or use a higher-resolution photo.',
      );
    }
  }
  return PhotoPlacement(
    rect: rect,
    captionHeight: 30,
    overlapsExisting: overlaps,
    effectiveDpi: dpi,
    warnings: warnings,
  );
}

// ---------------------------------------------------------------------------
// Page audit: overflow + typography + headline/photo/masthead/shapes
// ---------------------------------------------------------------------------

const _knownShapeKinds = {
  'rectangle',
  'circle',
  'star',
  'arrow',
  'ribbon',
  'line',
};

/// Usable fraction of a shape box for its text (circle/star/ribbon
/// corners are not usable, so full-box capacity over-promises).
(double, double) _shapeTextFraction(String? kind) => switch (kind) {
  'circle' => (0.70, 0.70),
  'star' => (0.55, 0.55),
  'ribbon' => (0.75, 0.60),
  'arrow' => (0.70, 0.70),
  _ => (0.92, 0.92),
};

/// Audits one page. Read-only: no element, text or style is changed.
/// [project] enables linked-column (baqia) overflow detection;
/// [isFirstPage] enables the missing-masthead check (inner pages
/// legitimately may not carry one).
List<AssistantIssue> auditPage(
  NewspaperPage page, {
  NewspaperProject? project,
  Map<String, (int, int)> imagePixelSizes = const {},
  double margin = 24,
  double minDpi = 150,
  bool isFirstPage = false,
}) {
  final issues = <AssistantIssue>[];
  void add(
    AssistantCode c,
    AssistantSeverity s,
    PageElement? e,
    String m, {
    String? suggestion,
  }) =>
      issues.add(AssistantIssue(c, s, e?.id ?? '', m, suggestion: suggestion));

  final visible = page.elements.where((e) => !_isHidden(e)).toList();
  final bodySizes =
      visible
          .where((e) => e.type == 'text' && e.text.trim().isNotEmpty)
          .map((e) => e.fontSize)
          .toList()
        ..sort();
  final medianBody = bodySizes.isEmpty
      ? 16.0
      : bodySizes[bodySizes.length ~/ 2];

  // --- Masthead -------------------------------------------------------
  final mastheads = visible
      .where((e) => e.type == 'masthead' || e.extra['kind'] == 'peshani')
      .toList();
  if (isFirstPage && mastheads.isEmpty) {
    add(
      AssistantCode.mastheadMissing,
      AssistantSeverity.warning,
      null,
      'No masthead on the first page.',
      suggestion: 'Add a masthead from Masthead Maker or the master page.',
    );
  }
  if (mastheads.length > 1) {
    add(
      AssistantCode.mastheadDuplicate,
      AssistantSeverity.warning,
      mastheads.last,
      'Page has ${mastheads.length} mastheads — there should be only one.',
    );
  }
  for (final m in mastheads) {
    if (m.text.trim().isEmpty) {
      add(
        AssistantCode.mastheadEmpty,
        AssistantSeverity.warning,
        m,
        'Masthead is empty — the default name will print.',
      );
    }
    if (m.y > math.max(140.0, page.height * 0.16)) {
      add(
        AssistantCode.mastheadNotAtTop,
        AssistantSeverity.warning,
        m,
        'Masthead is not at the top of the page (y=${m.y.round()}).',
        suggestion: 'Always keep the masthead at the very top.',
      );
    }
    // Renderer uses FittedBox(scaleDown) + maxLines 1: an over-wide
    // name silently shrinks instead of overflowing visibly.
    final estWidth =
        visibleLength(m.text) *
            m.fontSize *
            _charWidthFactor(m.text, m.fontFamily, m.fontWeight) +
        20;
    if (m.text.trim().isNotEmpty && estWidth > m.width && m.width > 0) {
      final effective = m.fontSize * m.width / estWidth;
      add(
        AssistantCode.mastheadTextShrinks,
        effective < 28 ? AssistantSeverity.error : AssistantSeverity.warning,
        m,
        'Masthead name is wider than its box — in print it will shrink to '
        'about ~${effective.round()}pt.',
        suggestion: 'Widen the masthead box or reduce the font size.',
      );
    }
  }

  // --- Per-element checks ---------------------------------------------
  for (final e in visible) {
    final isTextLike = const {
      'text',
      'headline',
      'banner',
      'table',
      'shape',
    }.contains(e.type);
    final letterSpacing = (e.extra['letterSpacing'] as num?)?.toDouble() ?? 0;

    if (e.type == 'image') {
      if ((e.imagePath ?? '').isEmpty) {
        add(
          AssistantCode.photoMissing,
          AssistantSeverity.error,
          e,
          'Photo box is empty — add a photo or remove the box.',
        );
      } else {
        final px = imagePixelSizes[e.id];
        if (px != null && e.width > 0 && e.height > 0) {
          final dpi = math.min(px.$1 / (e.width / 96), px.$2 / (e.height / 96));
          if (dpi < minDpi) {
            add(
              AssistantCode.photoLowDpi,
              AssistantSeverity.warning,
              e,
              'Photo is ~${dpi.round()} DPI (minimum ${minDpi.round()}).',
              suggestion:
                  'Make the photo smaller or use a higher-resolution one.',
            );
          }
          // Cover-fit crops the mismatch away; flag heavy silent crop.
          final srcAspect = px.$1 / px.$2;
          final boxAspect = e.width / e.height;
          final crop =
              1 -
              math.min(srcAspect, boxAspect) / math.max(srcAspect, boxAspect);
          if (crop > 0.35 && e.imageZoom <= 1.001) {
            add(
              AssistantCode.photoExcessiveCrop,
              AssistantSeverity.warning,
              e,
              'About ~${(crop * 100).round()}% of the photo will be cropped due to the box size'
              '.',
              suggestion: 'Match the box ratio to the photo (crop tool).',
            );
          }
        }
        if (e.width < 80 || e.height < 60) {
          add(
            AssistantCode.photoTooSmall,
            AssistantSeverity.info,
            e,
            'Photo is very small (${e.width.round()}x${e.height.round()}) '
            '— detail will not show in print.',
          );
        }
        if (e.text.trim().isEmpty) {
          add(
            AssistantCode.photoNoCaption,
            AssistantSeverity.info,
            e,
            'Photo has no caption.',
          );
        }
      }
      continue;
    }
    if (!isTextLike) continue;

    // Shapes: unknown kind renders as rectangle silently.
    if (e.type == 'shape') {
      final kind = e.extra['shapeKind']?.toString();
      if (kind == null || !_knownShapeKinds.contains(kind)) {
        add(
          AssistantCode.shapeUnknownKind,
          AssistantSeverity.warning,
          e,
          'Shape type not recognised (${kind ?? 'empty'}) — '
          'it will print as a rectangle.',
        );
      }
    }

    final text = e.text;
    if ((e.type == 'headline' || e.type == 'banner') && text.trim().isEmpty) {
      add(
        AssistantCode.emptyHeadline,
        AssistantSeverity.warning,
        e,
        'Empty ${e.type} box will leave blank space in print.',
      );
      continue;
    }
    // Overflow (banner/table/shape included — preflight skipped them).
    // Linked baqia box itself is empty — check it before the empty skip.
    final linked = e.extra['linkGroup'] != null;
    if (linked && project != null && linkedOverflow(project, e)) {
      add(
        AssistantCode.linkedOverflow,
        AssistantSeverity.error,
        e,
        'Text still remains after the linked columns (continuation) — '
        'another column/page is needed. No text was cut.',
      );
    }
    if (text.trim().isEmpty) continue;
    if (!linked) {
      var w = e.width;
      var h = e.height;
      if (e.type == 'shape') {
        final (fw, fh) = _shapeTextFraction(e.extra['shapeKind']?.toString());
        w *= fw;
        h *= fh;
      }
      final est = estimateTextFit(
        e.type == 'table' ? text.replaceAll('|', ' ') : text,
        width: w,
        height: h,
        fontSize: e.fontSize,
        lineHeight: e.lineHeight,
        fontFamily: e.fontFamily,
        fontWeight: e.fontWeight,
      );
      if (e.extra['overflow'] == true || !est.fits) {
        add(
          e.type == 'shape'
              ? AssistantCode.shapeTextOverflow
              : AssistantCode.textOverflow,
          AssistantSeverity.error,
          e,
          'Text is overflowing the box '
          '(${est.linesNeeded} lines needed, ${est.linesFit} fit'
          '${est.overflowChars > 0 ? ', ~${est.overflowChars} characters outside' : ''}).',
          suggestion:
              'Enlarge the box, add columns or reduce the font size — '
              'do not cut the text yourself.',
        );
      } else if (est.hasLongWord) {
        add(
          AssistantCode.longWordOverflow,
          AssistantSeverity.warning,
          e,
          'One word is wider than the box — the line may break.',
        );
      }
    }

    // Typography warnings.
    if (e.type == 'text' && e.fontSize < 11) {
      add(
        AssistantCode.bodyFontTooSmall,
        AssistantSeverity.warning,
        e,
        'Body font is ${e.fontSize.round()}pt — for a newspaper '
        'keep at least 11–12pt.',
      );
    }
    if (e.type == 'headline') {
      if (visibleLength(text) > 90) {
        add(
          AssistantCode.headlineTooLong,
          AssistantSeverity.warning,
          e,
          'Headline is ${visibleLength(text)} characters long — '
          'it will be hard to read.',
        );
      }
      if (e.fontSize < 22 || e.fontSize < medianBody * 1.4) {
        add(
          AssistantCode.headlineTooSmall,
          AssistantSeverity.warning,
          e,
          'Headline is ${e.fontSize.round()}pt and does not look clearly larger than the body'
          '.',
          suggestion:
              'About ~${suggestHeadlineFontSize(text, boxWidth: e.width).fontSize.round()}pt suits this width.',
        );
      }
      // Gulzar ships regular-only; do not nag for its weight.
      if (e.fontWeight < 600 && e.fontFamily != 'Gulzar') {
        add(
          AssistantCode.headlineNotBold,
          AssistantSeverity.info,
          e,
          'Headline is not bold (weight ${e.fontWeight}).',
        );
      }
    }
    final nastaliqLike =
        e.fontFamily == 'Noto Nastaliq Urdu' || e.fontFamily == 'Gulzar';
    final minLineHeight = nastaliqLike
        ? 1.35
        : (e.fontFamily == 'Noto Naskh Arabic' ? 1.2 : 1.1);
    if (e.lineHeight < minLineHeight) {
      add(
        AssistantCode.lineHeightTooTight,
        AssistantSeverity.warning,
        e,
        'Line spacing is ${e.lineHeight.toStringAsFixed(2)} — '
        '${e.fontFamily} lines may be clipped (keep at least '
        '$minLineHeight).',
      );
    } else if (e.lineHeight > 2.6) {
      add(
        AssistantCode.lineHeightTooLoose,
        AssistantSeverity.info,
        e,
        'Line spacing ${e.lineHeight.toStringAsFixed(2)} is very high '
        '— space is being wasted.',
      );
    }
    if (letterSpacing > 0.2 && hasUrduScript(text)) {
      add(
        AssistantCode.letterSpacingBreaksUrdu,
        AssistantSeverity.warning,
        e,
        'Letter spacing breaks Urdu letter joins — '
        'keep it at 0 for Urdu text.',
      );
    }
    if (hasUrduScript(text) && e.textDirection == 'ltr') {
      add(
        AssistantCode.rtlDirectionMismatch,
        AssistantSeverity.warning,
        e,
        'Urdu text is in LTR direction — the order may reverse.',
      );
    }
    if (e.alignment == 'justify' &&
        e.width < 170 &&
        visibleLength(text) > 120) {
      add(
        AssistantCode.justifyNarrowColumn,
        AssistantSeverity.info,
        e,
        'Justifying a narrow column creates large gaps between words '
        '— right align is better.',
      );
    }
    // Contrast (skip gradient fills — no single background colour).
    if (e.extra['gradient'] == null) {
      final bg = e.backgroundColorValue ?? page.backgroundColorValue;
      // Shape text colour is colorValue only when explicitly set for
      // text; stroke colour defaults black on a coloured fill, which
      // is exactly the unreadable case worth flagging.
      final ratio = contrastRatio(e.colorValue, bg);
      final needed = e.type == 'text' ? 4.5 : 3.0;
      if (ratio < needed) {
        add(
          AssistantCode.lowContrast,
          AssistantSeverity.warning,
          e,
          'Text and background contrast is low '
          '(${ratio.toStringAsFixed(1)}:1, at least $needed:1).',
          suggestion: 'Darken the text or lighten the background.',
        );
      }
    }
  }

  // --- Overlaps ---------------------------------------------------------
  AssistantRect rect(PageElement e) =>
      AssistantRect(e.x, e.y, e.width, e.height);
  bool wrapPair(PageElement a, PageElement b) =>
      a.extra['wrapPartnerId']?.toString() == b.id ||
      b.extra['wrapPartnerId']?.toString() == a.id;
  final textBoxes = visible
      .where(
        (e) =>
            const {'text', 'headline', 'banner', 'table'}.contains(e.type) &&
            e.extra['master'] != true,
      )
      .toList();
  for (var i = 0; i < textBoxes.length; i++) {
    for (var j = i + 1; j < textBoxes.length; j++) {
      final a = textBoxes[i];
      final b = textBoxes[j];
      if (wrapPair(a, b)) continue;
      if (a.extra['linkGroup'] != null &&
          a.extra['linkGroup'] == b.extra['linkGroup']) {
        continue;
      }
      final overlap = rect(a).overlapArea(rect(b));
      final smaller = math.min(a.width * a.height, b.width * b.height);
      if (smaller > 0 && overlap > 400 && overlap / smaller > 0.2) {
        add(
          AssistantCode.elementOverlap,
          AssistantSeverity.warning,
          b,
          'This box overlaps another text box '
          '(${(overlap / smaller * 100).round()}% overlap) — '
          'text will be clipped in print.',
        );
      }
    }
  }
  for (final photo in visible.where((e) => e.type == 'image')) {
    for (final h in visible.where(
      (e) => e.type == 'headline' || e.type == 'masthead',
    )) {
      if (wrapPair(photo, h)) continue;
      final overlap = rect(photo).overlapArea(rect(h));
      final smaller = math.min(photo.width * photo.height, h.width * h.height);
      if (smaller > 0 && overlap / smaller > 0.1) {
        add(
          AssistantCode.photoOverlapsHeadline,
          AssistantSeverity.error,
          photo,
          'Photo is over the ${h.type} — the headline/masthead will be hidden.',
          suggestion: 'Move the photo to empty space.',
        );
      }
    }
  }
  for (final shape in visible.where((e) => e.type == 'shape')) {
    final opacity = (shape.extra['opacity'] as num?)?.toDouble() ?? 1;
    if (opacity < 0.5) continue;
    for (final t in textBoxes) {
      if (shape.zIndex <= t.zIndex) continue; // shape behind text = bg
      final overlap = rect(shape).overlapArea(rect(t));
      final area = t.width * t.height;
      if (area > 0 && overlap / area > 0.3) {
        add(
          AssistantCode.shapeObscuresText,
          AssistantSeverity.warning,
          shape,
          'Shape is over the text and '
          'hides ${(overlap / area * 100).round()}% of it.',
          suggestion: 'Send the shape to the back.',
        );
      }
    }
  }

  issues.sort((a, b) {
    final s = a.severity.index.compareTo(b.severity.index);
    return s != 0 ? s : a.code.index.compareTo(b.code.index);
  });
  return issues;
}
