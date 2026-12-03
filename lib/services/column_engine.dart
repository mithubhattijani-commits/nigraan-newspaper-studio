/// Urdu newspaper column engine: one-click column format, balanced
/// columns and baqia (overflow continuation).
///
/// Pure Dart over the shared project model — no Flutter — so the
/// designer, PDF export and unit tests all flow text identically.
/// [layout_tools.displayText] delegates here; old linked groups (no
/// `columnFlow` in extra) keep the legacy fill behaviour.
///
/// What this fixes over the old char-capacity flow:
/// * column counts 2/3/4/5/6/8 everywhere (8 was clamped to 6),
/// * balanced columns (even line counts) instead of fill-first,
/// * paragraph breaks survive column splits,
/// * widow/orphan control at column breaks,
/// * width estimate per script/font (diacritics and ZWJ/ZWNJ are
///   zero-width, digits/Latin differ from Nastaliq letters),
/// * box inset is subtracted before measuring (text was clipped),
/// * a long word is only hard-split at a grapheme-safe boundary
///   (never inside a combining mark / ZWJ sequence / surrogate),
/// * overflow continues in the same column count on following
///   pages with Urdu-digit baqia tags, not one narrow column
///   capped at three pages,
/// * an already-linked story can be re-formatted to another
///   column count instead of hitting a dead end.
library;

import 'dart:math' as math;

import '../models/project.dart';

/// Column counts offered by the one-click format and page setup.
const supportedColumnCounts = <int>[2, 3, 4, 5, 6, 8];

/// Default column count for a NEW page/masthead (broadsheet-first:
/// 8 columns). Legacy projects keep their saved count — the
/// [normalizeColumnCount] fallback stays 6 so a masthead saved
/// without a count does not silently change on open.
const defaultColumnCount = 8;

/// UI chip order: 8 samne (front), baqi sab counts bhi maujood.
/// [supportedColumnCounts] stays ascending for snap/auto logic.
const columnCountsFrontFirst = <int>[8, 2, 3, 4, 5, 6];

/// Snaps any stored/requested count to a supported one (7 -> 8,
/// 1 -> 2, 99 -> 8). Null/invalid falls back to [fallback].
int normalizeColumnCount(Object? value, {int fallback = 6}) {
  final n = value is num ? value.toInt() : int.tryParse('${value ?? ''}');
  if (n == null) return normalizeColumnCount(fallback, fallback: 6);
  var best = supportedColumnCounts.first;
  for (final c in supportedColumnCounts) {
    // Ties snap up: a stored 7 came from an 8-column template.
    if ((c - n).abs() <= (best - n).abs()) best = c;
  }
  return best;
}

/// Sensible column count for a story box of [width] at [fontSize]:
/// the largest supported count whose column stays readable
/// (>= ~11em wide), else 2.
int autoColumnCount({required double width, required double fontSize}) {
  final minColW = math.max(90.0, fontSize * 11);
  var best = supportedColumnCounts.first;
  for (final c in supportedColumnCounts) {
    if ((width - 10 * (c - 1)) / c >= minColW) best = c;
  }
  return best;
}

enum ColumnFlowMode {
  /// Fill each column to the bottom before the next (legacy).
  fill,

  /// Spread lines evenly across a column set.
  balanced,
}

ColumnFlowMode columnFlowModeOf(PageElement e) =>
    e.extra['columnFlow']?.toString() == 'balanced'
    ? ColumnFlowMode.balanced
    : ColumnFlowMode.fill;

String columnFlowModeName(ColumnFlowMode mode) =>
    mode == ColumnFlowMode.balanced ? 'balanced' : 'fill';

/// Urdu (Eastern Arabic) digits, for baqia tags and page numbers.
String toUrduDigits(Object value) {
  const digits = '۰۱۲۳۴۵۶۷۸۹';
  return '$value'.replaceAllMapped(
    RegExp(r'[0-9]'),
    (m) => digits[int.parse(m.group(0)!)],
  );
}

/// Tag on the source page: "بقیہ: صفحہ ۲".
String baqiaToTag(int pageNumber) => 'بقیہ: صفحہ ${toUrduDigits(pageNumber)}';

/// Tag on a continuation page: "بقیہ از صفحہ ۱".
String baqiaFromTag(int pageNumber) =>
    'بقیہ از صفحہ ${toUrduDigits(pageNumber)}';

// ---------------------------------------------------------------------------
// Geometry
// ---------------------------------------------------------------------------

class ColumnRect {
  const ColumnRect(this.x, this.y, this.width, this.height);
  final double x, y, width, height;
  double get right => x + width;
  double get bottom => y + height;
  @override
  String toString() => 'ColumnRect($x,$y ${width}x$height)';
}

/// [columns] rects inside the given box, in reading order: for an
/// Urdu page the first column is the rightmost. The gutter shrinks
/// if the box is too narrow to honour it, so columns never overlap
/// or go negative.
List<ColumnRect> rtlColumnRects({
  required double x,
  required double y,
  required double width,
  required double height,
  required int columns,
  double gutter = 10,
}) {
  final cols = math.max(1, columns);
  var g = math.max(0.0, gutter);
  if (cols > 1 && width - g * (cols - 1) < cols * 20) {
    g = math.max(0.0, (width - cols * 20) / (cols - 1));
  }
  final colW = math.max(1.0, (width - g * (cols - 1)) / cols);
  return [
    for (var i = 0; i < cols; i++)
      ColumnRect(x + (cols - 1 - i) * (colW + g), y, colW, height),
  ];
}

// ---------------------------------------------------------------------------
// Urdu typesetting measure (estimate; renderer still clips to the box)
// ---------------------------------------------------------------------------

bool _isCombining(int r) =>
    (r >= 0x0300 && r <= 0x036F) ||
    (r >= 0x064B && r <= 0x065F) ||
    r == 0x0670 ||
    (r >= 0x06D6 && r <= 0x06DC) ||
    (r >= 0x06DF && r <= 0x06E4) ||
    r == 0x06E7 ||
    r == 0x06E8 ||
    (r >= 0x06EA && r <= 0x06ED);

bool _isZeroWidth(int r) =>
    _isCombining(r) ||
    r == 0x200C || // ZWNJ
    r == 0x200D || // ZWJ
    r == 0x200E ||
    r == 0x200F ||
    r == 0xFEFF;

/// Estimated advance of one rune, in em, for Nastaliq body text.
/// Joining letters are narrower than isolated forms; diacritics,
/// ZWJ/ZWNJ and bidi marks add no width.
double advanceEm(int rune) {
  if (_isZeroWidth(rune)) return 0;
  if (rune == 0x20 || rune == 0x09 || rune == 0x00A0) return 0.28;
  if (rune == 0x0640) return 0.35; // tatweel / kashida
  // Digits: Western, Arabic-Indic, Eastern Arabic (Urdu).
  if ((rune >= 0x30 && rune <= 0x39) ||
      (rune >= 0x0660 && rune <= 0x0669) ||
      (rune >= 0x06F0 && rune <= 0x06F9)) {
    return 0.55;
  }
  // Urdu / Arabic punctuation.
  if (rune == 0x060C || // ،
      rune == 0x061B || // ؛
      rune == 0x061F || // ؟
      rune == 0x06D5) {
    return 0.30;
  }
  if (rune == 0x06BE) return 0.42; // ھ
  if (rune >= 0x0600 && rune <= 0x06FF ||
      rune >= 0xFB50 && rune <= 0xFDFF ||
      rune >= 0xFE70 && rune <= 0xFEFF) {
    // Narrow letters (alif/lam family, ra/waw/dal family, bari ye).
    const narrow = {
      0x0627, 0x0622, 0x0623, 0x0625, 0x0671, 0x0644, // ا آ أ إ ٱ ل
      0x0631, 0x0632, 0x0698, 0x0691, // ر ز ژ ڑ
      0x0648, 0x0624, // و ؤ
      0x062F, 0x0630, 0x0688, // د ذ ڈ
      0x06D2, 0x06D3, // ے ۓ
      0x0626, 0x06CC, 0x064A, // ئ ی ي
    };
    if (narrow.contains(rune)) return 0.30;
    // Wide letters (seen/sad/toe/ain/meem family).
    const wide = {
      0x0633, 0x0634, 0x0635, 0x0636, 0x0637, 0x0638, // س ش ص ض ط ظ
      0x0639, 0x063A, 0x0645, 0x06C1, // ع غ م ہ
    };
    if (wide.contains(rune)) return 0.62;
    return 0.46;
  }
  if (rune >= 0x41 && rune <= 0x5A) return 0.66; // Latin upper
  if (rune >= 0x61 && rune <= 0x7A) return 0.50; // Latin lower
  if ('.,:;!?()[]{}"\'«»-–—/\\|'.contains(String.fromCharCode(rune))) {
    return 0.32;
  }
  return 0.50;
}

/// Relative width of a bundled font family (Nastaliq = 1).
double fontWidthFactor(String fontFamily, {int fontWeight = 400}) {
  final f = fontFamily.toLowerCase();
  var factor = 1.0;
  if (f.contains('gulzar')) {
    factor = 0.95;
  } else if (f.contains('naskh')) {
    factor = 0.92;
  }
  if (fontWeight >= 700) factor *= 1.03;
  return factor;
}

/// Estimated width of [text] in em (before font size / factor).
double textWidthEm(String text) {
  var sum = 0.0;
  for (final r in text.runes) {
    sum += advanceEm(r);
  }
  return sum;
}

/// Splits [word] into a head of at most [maxRunes] runes and the
/// rest, never cutting before a combining mark/ZWJ/ZWNJ or after a
/// ZWJ, and never inside a surrogate pair (runes, not code units).
({String head, String rest}) safeSplitWord(String word, int maxRunes) {
  final runes = word.runes.toList();
  if (runes.length <= maxRunes) return (head: word, rest: '');
  var cut = math.max(1, maxRunes);
  bool unsafe(int at) =>
      at < runes.length && (_isZeroWidth(runes[at]) || runes[at - 1] == 0x200D);
  while (cut > 1 && unsafe(cut)) {
    cut--;
  }
  // If the first cluster itself is longer than the budget, keep the
  // whole cluster together rather than orphaning its marks.
  while (cut < runes.length && unsafe(cut)) {
    cut++;
  }
  return (
    head: String.fromCharCodes(runes.sublist(0, cut)),
    rest: String.fromCharCodes(runes.sublist(cut)),
  );
}

// ---------------------------------------------------------------------------
// Flow
// ---------------------------------------------------------------------------

/// Box metrics the flow needs. [inset] is the renderer padding on
/// every side (layout_tools.insetOf), subtracted before measuring.
class ColumnBoxSpec {
  const ColumnBoxSpec({
    required this.width,
    required this.height,
    required this.fontSize,
    required this.lineHeight,
    this.fontFamily = 'Noto Nastaliq Urdu',
    this.fontWeight = 400,
    this.inset = 4,
    this.letterSpacing = 0,
  });

  factory ColumnBoxSpec.fromElement(PageElement e, {required double inset}) =>
      ColumnBoxSpec(
        width: e.width,
        height: e.height,
        fontSize: e.fontSize,
        lineHeight: e.lineHeight,
        fontFamily: e.fontFamily,
        fontWeight: e.fontWeight,
        inset: inset,
        letterSpacing: (e.extra['letterSpacing'] as num?)?.toDouble() ?? 0,
      );

  final double width, height, fontSize, lineHeight, inset, letterSpacing;
  final String fontFamily;
  final int fontWeight;

  double get innerWidth => math.max(0.0, width - inset * 2);
  double get innerHeight => math.max(0.0, height - inset * 2);
  double get lineHeightUnits => fontSize * math.max(1.0, lineHeight);

  int get maxLines =>
      fontSize <= 0 ? 0 : (innerHeight / lineHeightUnits).floor();

  /// Usable line width in em. The 0.97 factor is deliberate: a
  /// slightly short column beats a clipped last line.
  double get lineWidthEm => fontSize <= 0
      ? 0
      : innerWidth /
            fontSize *
            0.97 /
            fontWidthFactor(fontFamily, fontWeight: fontWeight);

  double wordEm(String word) =>
      textWidthEm(word) +
      (fontSize <= 0 ? 0 : word.runes.length * letterSpacing / fontSize);
}

class ColumnFlowResult {
  const ColumnFlowResult(this.slices, this.overflow, this.linesPerSlice);
  final List<String> slices;

  /// Text that did not fit any box (baqia), paragraphs preserved.
  final String overflow;
  final List<int> linesPerSlice;
  bool get hasOverflow => overflow.isNotEmpty;
}

class _State {
  _State(this.para, this.word, [this.charOffset = 0]);
  int para, word, charOffset;
  _State clone() => _State(para, word, charOffset);
}

class _Line {
  _Line(
    this.text,
    this.para,
    this.isFirstOfPara,
    this.endsPara,
    this.joinerBefore,
    this.endState,
  );
  final String text;
  final int para;
  final bool isFirstOfPara, endsPara;

  /// How this line joins to the previous line in a slice:
  /// ' ' normally, '\n' for a new paragraph, '' after a hard-split
  /// fragment of the same word.
  final String joinerBefore;
  final _State endState;
}

List<List<String>> _paragraphs(String text) => [
  for (final p in text.split(RegExp(r'\n+')))
    if (p.trim().isNotEmpty)
      p.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList(),
];

String _remainingText(List<List<String>> paras, _State s) {
  if (s.para >= paras.length) return '';
  final parts = <String>[];
  for (var p = s.para; p < paras.length; p++) {
    final words = <String>[];
    for (var w = p == s.para ? s.word : 0; w < paras[p].length; w++) {
      var word = paras[p][w];
      if (p == s.para && w == s.word && s.charOffset > 0) {
        word = safeSplitWord(word, s.charOffset).rest;
      }
      if (word.isNotEmpty) words.add(word);
    }
    if (words.isNotEmpty) parts.add(words.join(' '));
  }
  return parts.join('\n');
}

/// Greedy-wraps up to [limit] lines from [start] at [spec]'s width.
List<_Line> _wrap(
  List<List<String>> paras,
  _State start,
  ColumnBoxSpec spec,
  int limit,
) {
  final lines = <_Line>[];
  if (limit <= 0 || spec.lineWidthEm <= 0) return lines;
  final spaceEm = advanceEm(0x20);
  var s = start.clone();
  var firstLineOfPara = s.word == 0 && s.charOffset == 0;
  var joiner = s.charOffset > 0 ? '' : ' ';
  while (lines.length < limit && s.para < paras.length) {
    final words = paras[s.para];
    final buf = <String>[];
    var widthEm = 0.0;
    var endsPara = false;
    while (s.word < words.length) {
      var word = words[s.word];
      if (s.charOffset > 0) word = safeSplitWord(word, s.charOffset).rest;
      final wordEm = spec.wordEm(word);
      final add = buf.isEmpty ? wordEm : spaceEm + wordEm;
      if (widthEm + add <= spec.lineWidthEm) {
        buf.add(word);
        widthEm += add;
        s.word++;
        s.charOffset = 0;
        continue;
      }
      if (buf.isNotEmpty) break;
      // One word wider than the column: hard-split it safely.
      var budget = (spec.lineWidthEm / 0.46).floor();
      var split = safeSplitWord(word, math.max(1, budget));
      while (split.rest.isNotEmpty &&
          spec.wordEm(split.head) > spec.lineWidthEm &&
          split.head.runes.length > 1) {
        budget = split.head.runes.length - 1;
        split = safeSplitWord(word, budget);
      }
      buf.add(split.head);
      if (split.rest.isEmpty) {
        s.word++;
        s.charOffset = 0;
      } else {
        s.charOffset += split.head.runes.length;
      }
      break;
    }
    if (s.word >= words.length) {
      endsPara = true;
      s.para++;
      s.word = 0;
      s.charOffset = 0;
    }
    lines.add(
      _Line(
        buf.join(' '),
        endsPara ? s.para - 1 : s.para,
        firstLineOfPara,
        endsPara,
        lines.isEmpty ? '' : joiner,
        s.clone(),
      ),
    );
    firstLineOfPara = endsPara;
    joiner = endsPara ? '\n' : (s.charOffset > 0 ? '' : ' ');
  }
  return lines;
}

/// Lines [text] needs in a column of [spec]'s width (height ignored).
int estimateLines(String text, ColumnBoxSpec spec) =>
    _wrap(_paragraphs(text), _State(0, 0), spec, 1 << 30).length;

/// Wrapped lines of [text] at [spec]'s width, for previews/tests.
List<String> wrapLines(String text, ColumnBoxSpec spec) => [
  for (final l in _wrap(_paragraphs(text), _State(0, 0), spec, 1 << 30)) l.text,
];

/// Flows [text] through [specs] in order. Boxes sharing a set id
/// (default: one set) balance together in balanced mode; a set the
/// text overflows is filled, and the rest continues in the next set
/// (baqia page), which balances on its own.
ColumnFlowResult flowTextIntoBoxes(
  String text,
  List<ColumnBoxSpec> specs, {
  ColumnFlowMode mode = ColumnFlowMode.fill,
  List<int>? setIds,
  bool widowOrphanControl = true,
}) {
  final paras = _paragraphs(text);
  final slices = List<String>.filled(specs.length, '');
  final linesPerSlice = List<int>.filled(specs.length, 0);
  if (specs.isEmpty) {
    return ColumnFlowResult(slices, _remainingText(paras, _State(0, 0)), []);
  }
  final sets = setIds ?? List<int>.filled(specs.length, 0);
  var state = _State(0, 0);
  var i = 0;
  while (i < specs.length) {
    var setEnd = i;
    while (setEnd < specs.length && sets[setEnd] == sets[i]) {
      setEnd++;
    }
    // Does the rest fit in this set? Simulate a fill flow.
    var fitsInSet = true;
    var totalLines = 0;
    if (mode == ColumnFlowMode.balanced) {
      var sim = state.clone();
      for (var b = i; b < setEnd; b++) {
        final ls = _wrap(paras, sim, specs[b], specs[b].maxLines);
        totalLines += ls.length;
        if (ls.isNotEmpty) sim = ls.last.endState.clone();
      }
      fitsInSet = sim.para >= paras.length;
    }
    var linesLeft = totalLines;
    for (var b = i; b < setEnd; b++) {
      final spec = specs[b];
      if (state.para >= paras.length || spec.maxLines <= 0) continue;
      var desired = spec.maxLines;
      if (mode == ColumnFlowMode.balanced && fitsInSet) {
        final boxesLeft = setEnd - b;
        desired = math.min(
          spec.maxLines,
          math.max(1, (linesLeft / boxesLeft).ceil()),
        );
      }
      final wrapped = _wrap(paras, state, spec, desired + 2);
      var take = math.min(desired, wrapped.length);
      if (widowOrphanControl && take > 1 && b + 1 < specs.length) {
        final last = wrapped[take - 1];
        final next = take < wrapped.length ? wrapped[take] : null;
        if (next != null && !next.isFirstOfPara) {
          // Orphan: first line of a paragraph stranded at the foot.
          if (last.isFirstOfPara && !last.endsPara) {
            take--;
          } else if (next.endsPara &&
              wrapped[take - 2].para == last.para &&
              !wrapped[take - 2].isFirstOfPara) {
            // Widow: only the paragraph's last line would carry
            // over; carry two lines instead.
            take--;
          }
        }
      }
      if (take <= 0) continue;
      final buf = StringBuffer();
      for (var l = 0; l < take; l++) {
        if (l > 0) buf.write(wrapped[l].joinerBefore);
        buf.write(wrapped[l].text);
      }
      slices[b] = buf.toString();
      linesPerSlice[b] = take;
      linesLeft -= take;
      state = wrapped[take - 1].endState.clone();
    }
    i = setEnd;
  }
  return ColumnFlowResult(slices, _remainingText(paras, state), linesPerSlice);
}

// ---------------------------------------------------------------------------
// One-click format on the project model
// ---------------------------------------------------------------------------

class ColumnFormatResult {
  const ColumnFormatResult({
    required this.columns,
    required this.mode,
    required this.boxes,
    required this.continuationPages,
    required this.overflow,
  });

  final int columns;
  final ColumnFlowMode mode;

  /// All linked boxes in flow order (source page + baqia pages).
  final List<PageElement> boxes;

  /// 0-based page indices that received continuation columns.
  final List<int> continuationPages;

  /// Still-unplaced text after the continuation cap ('' normally).
  final String overflow;
  bool get hasOverflow => overflow.isNotEmpty;
}

/// One-click column format: splits [anchor]'s story into [columns]
/// RTL linked columns inside its current box (or the bounding box
/// of its existing linked group when re-formatting), balances or
/// fills them, and flows any overflow into same-column-count baqia
/// columns on following pages with tags both ways.
///
/// Returns null when [anchor] is not in [project]. The caller owns
/// undo snapshots and setState; [ensurePage] lets it add a masthead
/// to pages this creates/reuses. [insetOf] is layout_tools' inset.
ColumnFormatResult? applyColumnFormat(
  NewspaperProject project,
  PageElement anchor, {
  required int columns,
  ColumnFlowMode mode = ColumnFlowMode.balanced,
  double gutter = 10,
  double margin = 24,
  required String Function(String prefix) idFactory,
  required double Function(PageElement e) insetOf,
  void Function(NewspaperPage page)? ensurePage,
  int maxContinuationPages = 20,
}) {
  final cols = normalizeColumnCount(columns);
  // Locate anchor + existing group.
  var anchorPageIndex = -1;
  for (var p = 0; p < project.pages.length; p++) {
    if (project.pages[p].elements.any((e) => e.id == anchor.id)) {
      anchorPageIndex = p;
      break;
    }
  }
  if (anchorPageIndex < 0) return null;
  final groupId = anchor.extra['linkGroup']?.toString();
  final group =
      <PageElement>[
        if (groupId != null && groupId.isNotEmpty)
          for (final page in project.pages)
            for (final e in page.elements)
              if (e.extra['linkGroup']?.toString() == groupId) e,
      ]..sort(
        (a, b) => ((a.extra['linkOrder'] as num?)?.toInt() ?? 0).compareTo(
          (b.extra['linkOrder'] as num?)?.toInt() ?? 0,
        ),
      );
  final source = group.isEmpty ? anchor : group.first;
  var sourcePageIndex = anchorPageIndex;
  for (var p = 0; p < project.pages.length; p++) {
    if (project.pages[p].elements.any((e) => e.id == source.id)) {
      sourcePageIndex = p;
      break;
    }
  }
  final sourcePage = project.pages[sourcePageIndex];

  // Anchor geometry: bounding box of the group on the source page.
  final onSourcePage = [
    for (final e in sourcePage.elements)
      if (e.id == source.id || group.any((g) => g.id == e.id)) e,
  ];
  var left = source.x, top = source.y;
  var right = source.x + source.width, bottom = source.y + source.height;
  for (final e in onSourcePage) {
    left = math.min(left, e.x);
    top = math.min(top, e.y);
    right = math.max(right, e.x + e.width);
    bottom = math.max(bottom, e.y + e.height);
  }

  // Remove old group boxes (keep the source element object/id) and
  // baqia tags this engine created for the group.
  final removeIds = {
    for (final e in group)
      if (e.id != source.id) e.id,
  };
  for (final page in project.pages) {
    page.elements.removeWhere(
      (e) =>
          removeIds.contains(e.id) ||
          (groupId != null &&
              e.extra['kind'] == 'baqia-tag' &&
              e.extra['linkGroup']?.toString() == groupId),
    );
  }

  final newGroup = idFactory('link');
  final boxes = <PageElement>[];
  void styleBox(PageElement box, int order, int set) {
    box.alignment = 'justify';
    box.extra['linkGroup'] = newGroup;
    box.extra['linkOrder'] = order;
    box.extra['columnSet'] = set;
    box.extra['columns'] = cols;
    box.extra['columnFlow'] = columnFlowModeName(mode);
    box.extra['columnGutter'] = gutter;
    box.extra.remove('wrap');
    box.extra.remove('wrapPartnerId');
    boxes.add(box);
  }

  PageElement cloneBox() =>
      PageElement.fromJson(source.toJson()..['id'] = idFactory('text'))
        ..text = '';

  final rects = rtlColumnRects(
    x: left,
    y: top,
    width: right - left,
    height: bottom - top,
    columns: cols,
    gutter: gutter,
  );
  for (var i = 0; i < cols; i++) {
    final box = i == 0 ? source : cloneBox();
    box
      ..x = rects[i].x
      ..y = rects[i].y
      ..width = rects[i].width
      ..height = rects[i].height;
    styleBox(box, i, 0);
    if (i > 0) sourcePage.elements.add(box);
  }

  ColumnFlowResult flow() => flowTextIntoBoxes(
    source.text,
    [for (final b in boxes) ColumnBoxSpec.fromElement(b, inset: insetOf(b))],
    mode: mode,
    setIds: [
      for (final b in boxes) (b.extra['columnSet'] as num?)?.toInt() ?? 0,
    ],
  );

  // Overflow -> baqia columns on following pages, same column count.
  final continuationPages = <int>[];
  var result = flow();
  var pageIndex = sourcePageIndex;
  while (result.hasOverflow &&
      continuationPages.length < maxContinuationPages) {
    pageIndex++;
    while (project.pages.length <= pageIndex) {
      project.addPage();
    }
    final page = project.pages[pageIndex];
    ensurePage?.call(page);
    final contentW = page.width - margin * 2;
    final tagY = math.max(margin, page.height * 0.12);
    final boxesY = tagY + 36;
    final boxesH = math.max(60.0, page.height - margin - boxesY);
    final contRects = rtlColumnRects(
      x: margin,
      y: boxesY,
      width: contentW,
      height: boxesH,
      columns: cols,
      gutter: gutter,
    );
    final tagW = math.min(contentW, math.max(contRects.first.width, 190.0));
    page.elements.add(
      PageElement(
        id: idFactory('banner'),
        type: 'banner',
        text: baqiaFromTag(sourcePageIndex + 1),
        x: page.width - margin - tagW,
        y: tagY,
        width: tagW,
        height: 30,
        fontSize: 19,
        fontWeight: 800,
        alignment: 'center',
        colorValue: 0xFFFFFFFF,
        backgroundColorValue: 0xFF111111,
        extra: {'kind': 'baqia-tag', 'linkGroup': newGroup},
      ),
    );
    final set = continuationPages.length + 1;
    for (var i = 0; i < cols; i++) {
      final box = cloneBox()
        ..x = contRects[i].x
        ..y = contRects[i].y
        ..width = contRects[i].width
        ..height = contRects[i].height;
      styleBox(box, boxes.length, set);
      page.elements.add(box);
    }
    continuationPages.add(pageIndex);
    result = flow();
  }

  if (continuationPages.isNotEmpty) {
    final tagW = math.min(right - left, math.max(rects.first.width, 190.0));
    sourcePage.elements.add(
      PageElement(
        id: idFactory('banner'),
        type: 'banner',
        text: baqiaToTag(continuationPages.first + 1),
        x: right - tagW,
        y: math.min(bottom + 4, sourcePage.height - margin - 28),
        width: tagW,
        height: 28,
        fontSize: 18,
        fontWeight: 800,
        alignment: 'center',
        colorValue: 0xFFFFFFFF,
        backgroundColorValue: 0xFF111111,
        extra: {'kind': 'baqia-tag', 'linkGroup': newGroup},
      ),
    );
  }
  project.touch();
  return ColumnFormatResult(
    columns: cols,
    mode: mode,
    boxes: boxes,
    continuationPages: continuationPages,
    overflow: result.overflow,
  );
}
