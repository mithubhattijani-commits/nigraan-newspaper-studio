/// MS Word-style features as pure logic for Nigraan Newspaper Studio.
///
/// Paragraph styles, Urdu RTL bullets/numbering, headers/footers with
/// page numbers and date/edition lines, sections, AutoText/quick parts,
/// table data helpers, format painter, and PNG/JPG image encoding via
/// package:image. No widgets here: the UI renders what these return, and
/// everything that touches a page goes through [PageElement] fields /
/// `extra`, so JSON, undo, templates and PDF export carry it unchanged.
library;

import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/project.dart';

// ---------------------------------------------------------------------------
// Urdu digits (shared by lists, page numbers, dates)
// ---------------------------------------------------------------------------

const String _urduDigits = '۰۱۲۳۴۵۶۷۸۹';

/// Converts ASCII digits in [value] to Urdu digits (۰۱۲۳…).
String toUrduDigits(Object value) => '$value'.replaceAllMapped(
  RegExp(r'[0-9]'),
  (m) => _urduDigits[int.parse(m.group(0)!)],
);

/// Converts Urdu/Arabic-Indic digits in [value] back to ASCII digits.
String fromUrduDigits(String value) {
  const arabicIndic = '٠١٢٣٤٥٦٧٨٩';
  final out = StringBuffer();
  for (final ch in value.split('')) {
    final u = _urduDigits.indexOf(ch);
    final a = arabicIndic.indexOf(ch);
    out.write(u >= 0 ? '$u' : (a >= 0 ? '$a' : ch));
  }
  return out.toString();
}

// ---------------------------------------------------------------------------
// 1. Paragraph styles registry
// ---------------------------------------------------------------------------

enum ParagraphStyleId {
  headline,
  subHead,
  body,
  caption,
  quote,
  byline,
  sidebar,
}

/// One named paragraph style (Word's Styles gallery, newspaper edition).
class NewspaperParagraphStyle {
  const NewspaperParagraphStyle({
    required this.id,
    required this.name,
    required this.urduName,
    this.fontFamily = 'Noto Nastaliq Urdu',
    required this.fontSize,
    this.fontWeight = 400,
    this.alignment = 'right',
    this.lineHeight = 1.8,
    this.spaceBefore = 0,
    this.spaceAfter = 0,
    this.colorValue = 0xFF000000,
    this.backgroundColorValue,
    this.textDirection = 'rtl',
    this.italic = false,
  });

  final ParagraphStyleId id;
  final String name;
  final String urduName;
  final String fontFamily;
  final double fontSize;
  final int fontWeight; // 100..900
  final String alignment; // left | center | right | justify
  final double lineHeight;
  final double spaceBefore;
  final double spaceAfter;
  final int colorValue;
  final int? backgroundColorValue;
  final String textDirection; // rtl | ltr
  final bool italic;

  bool get bold => fontWeight >= 700;

  /// Flat style map — the shape stored in `extra` / sent to renderers.
  Map<String, dynamic> toStyleMap() => {
    'paragraphStyle': id.name,
    'fontFamily': fontFamily,
    'fontSize': fontSize,
    'fontWeight': fontWeight,
    'bold': bold,
    'alignment': alignment,
    'lineHeight': lineHeight,
    'spaceBefore': spaceBefore,
    'spaceAfter': spaceAfter,
    'colorValue': colorValue,
    'backgroundColorValue': backgroundColorValue,
    'textDirection': textDirection,
    'italic': italic,
  };

  Map<String, dynamic> toJson() => {
    'id': id.name,
    'name': name,
    'urduName': urduName,
    ...toStyleMap()..remove('paragraphStyle'),
  };

  factory NewspaperParagraphStyle.fromJson(Map<String, dynamic> j) {
    final id = ParagraphStyleId.values.firstWhere(
      (e) => e.name == j['id'],
      orElse: () => ParagraphStyleId.body,
    );
    final base = ParagraphStyles.byId(id);
    double d(String k, double f) => (j[k] as num?)?.toDouble() ?? f;
    return NewspaperParagraphStyle(
      id: id,
      name: '${j['name'] ?? base.name}',
      urduName: '${j['urduName'] ?? base.urduName}',
      fontFamily: '${j['fontFamily'] ?? base.fontFamily}',
      fontSize: d('fontSize', base.fontSize),
      fontWeight: (j['fontWeight'] as num?)?.toInt() ?? base.fontWeight,
      alignment: '${j['alignment'] ?? base.alignment}',
      lineHeight: d('lineHeight', base.lineHeight),
      spaceBefore: d('spaceBefore', base.spaceBefore),
      spaceAfter: d('spaceAfter', base.spaceAfter),
      colorValue: (j['colorValue'] as num?)?.toInt() ?? base.colorValue,
      backgroundColorValue: (j['backgroundColorValue'] as num?)?.toInt(),
      textDirection: '${j['textDirection'] ?? base.textDirection}',
      italic: j['italic'] == true,
    );
  }

  NewspaperParagraphStyle copyWith({
    double? fontSize,
    int? fontWeight,
    String? alignment,
    double? lineHeight,
    double? spaceBefore,
    double? spaceAfter,
    int? colorValue,
    String? fontFamily,
  }) => NewspaperParagraphStyle(
    id: id,
    name: name,
    urduName: urduName,
    fontFamily: fontFamily ?? this.fontFamily,
    fontSize: fontSize ?? this.fontSize,
    fontWeight: fontWeight ?? this.fontWeight,
    alignment: alignment ?? this.alignment,
    lineHeight: lineHeight ?? this.lineHeight,
    spaceBefore: spaceBefore ?? this.spaceBefore,
    spaceAfter: spaceAfter ?? this.spaceAfter,
    colorValue: colorValue ?? this.colorValue,
    backgroundColorValue: backgroundColorValue,
    textDirection: textDirection,
    italic: italic,
  );

  /// Applies this style onto [e]; returns the style map that was written.
  Map<String, dynamic> applyTo(PageElement e) {
    e
      ..fontFamily = fontFamily
      ..fontSize = fontSize
      ..fontWeight = fontWeight
      ..alignment = alignment
      ..lineHeight = lineHeight
      ..colorValue = colorValue
      ..backgroundColorValue = backgroundColorValue
      ..textDirection = textDirection;
    final map = toStyleMap();
    e.extra.addAll({
      'paragraphStyle': id.name,
      'spaceBefore': spaceBefore,
      'spaceAfter': spaceAfter,
      'italic': italic,
    });
    return map;
  }
}

/// Registry of the built-in paragraph styles.
abstract final class ParagraphStyles {
  static const List<NewspaperParagraphStyle> all = [
    NewspaperParagraphStyle(
      id: ParagraphStyleId.headline,
      name: 'Headline',
      urduName: 'سرخی',
      fontSize: 44,
      fontWeight: 800,
      alignment: 'center',
      lineHeight: 1.4,
      spaceBefore: 6,
      spaceAfter: 8,
    ),
    NewspaperParagraphStyle(
      id: ParagraphStyleId.subHead,
      name: 'Sub-head',
      urduName: 'ذیلی سرخی',
      fontSize: 28,
      fontWeight: 700,
      alignment: 'center',
      lineHeight: 1.5,
      spaceBefore: 4,
      spaceAfter: 6,
      colorValue: 0xFFB71C1C,
    ),
    NewspaperParagraphStyle(
      id: ParagraphStyleId.body,
      name: 'Body',
      urduName: 'متن',
      fontSize: 16,
      fontWeight: 400,
      alignment: 'justify',
      lineHeight: 1.8,
      spaceAfter: 6,
    ),
    NewspaperParagraphStyle(
      id: ParagraphStyleId.caption,
      name: 'Caption',
      urduName: 'تصویری شرح',
      fontFamily: 'Noto Naskh Arabic',
      fontSize: 12,
      fontWeight: 400,
      alignment: 'center',
      lineHeight: 1.4,
      spaceBefore: 2,
      spaceAfter: 8,
      colorValue: 0xFF424242,
    ),
    NewspaperParagraphStyle(
      id: ParagraphStyleId.quote,
      name: 'Quote',
      urduName: 'اقتباس',
      fontSize: 20,
      fontWeight: 600,
      alignment: 'center',
      lineHeight: 1.7,
      spaceBefore: 8,
      spaceAfter: 8,
      colorValue: 0xFF0D47A1,
      italic: true,
    ),
    NewspaperParagraphStyle(
      id: ParagraphStyleId.byline,
      name: 'Byline',
      urduName: 'رپورٹر کا نام',
      fontFamily: 'Noto Naskh Arabic',
      fontSize: 14,
      fontWeight: 700,
      alignment: 'right',
      lineHeight: 1.5,
      spaceAfter: 4,
    ),
    NewspaperParagraphStyle(
      id: ParagraphStyleId.sidebar,
      name: 'Sidebar',
      urduName: 'ضمنی خانہ',
      fontSize: 15,
      fontWeight: 400,
      alignment: 'justify',
      lineHeight: 1.7,
      spaceBefore: 6,
      spaceAfter: 6,
      backgroundColorValue: 0xFFF5F5F5,
    ),
  ];

  static NewspaperParagraphStyle byId(ParagraphStyleId id) =>
      all.firstWhere((s) => s.id == id);

  /// Looks up by id name, English name or Urdu name (case-insensitive).
  static NewspaperParagraphStyle? byName(String name) {
    final n = name.trim().toLowerCase();
    for (final s in all) {
      if (s.id.name.toLowerCase() == n ||
          s.name.toLowerCase() == n ||
          s.urduName == name.trim()) {
        return s;
      }
    }
    return null;
  }

  static Map<String, dynamic> styleMapFor(ParagraphStyleId id) =>
      byId(id).toStyleMap();

  /// Applies style [id] to [e] and returns the written style map.
  static Map<String, dynamic> apply(ParagraphStyleId id, PageElement e) =>
      byId(id).applyTo(e);

  /// Style currently recorded on [e] (`extra['paragraphStyle']`), if any.
  static NewspaperParagraphStyle? ofElement(PageElement e) {
    final v = e.extra['paragraphStyle'];
    return v == null ? null : byName('$v');
  }
}

// ---------------------------------------------------------------------------
// 2. Bullets / numbering for Urdu RTL lists
// ---------------------------------------------------------------------------

enum WordListKind { bullet, numbered, dash, check }

enum NumberingStyle { western, urdu }

class WordListOptions {
  const WordListOptions({
    this.kind = WordListKind.bullet,
    this.bulletChar = '•',
    this.numbering = NumberingStyle.urdu,
    this.start = 1,
    this.separator = ' ',
    this.numberSuffix = '۔', // Urdu full stop after the number: ۱۔
    this.indent = '',
    this.rtl = true,
  });

  final WordListKind kind;
  final String bulletChar;
  final NumberingStyle numbering;
  final int start;
  final String separator;
  final String numberSuffix;
  final String indent;
  final bool rtl;

  WordListOptions copyWith({WordListKind? kind, int? start}) => WordListOptions(
    kind: kind ?? this.kind,
    bulletChar: bulletChar,
    numbering: numbering,
    start: start ?? this.start,
    separator: separator,
    numberSuffix: numberSuffix,
    indent: indent,
    rtl: rtl,
  );
}

/// Formats plain lines as a Word-style list. Markers sit at the logical
/// start of each line, which is the right edge in RTL Urdu text.
/// Re-formatting already-formatted text is idempotent (old markers are
/// stripped first), so switching bullet <-> numbering just works.
abstract final class WordListFormatter {
  static final RegExp _marker = RegExp(
    r'^\s*(?:[•●◦▪\-–—✓✔]|[0-9۰-۹٠-٩]+[۔.)])\s+',
  );

  static String stripMarker(String line) => line.replaceFirst(_marker, '');

  static List<String> stripMarkers(Iterable<String> lines) =>
      lines.map(stripMarker).toList();

  static String markerFor(int index, WordListOptions o) => switch (o.kind) {
    WordListKind.bullet => o.bulletChar,
    WordListKind.dash => '–',
    WordListKind.check => '✓',
    WordListKind.numbered =>
      '${o.numbering == NumberingStyle.urdu ? toUrduDigits(o.start + index) : o.start + index}${o.numberSuffix}',
  };

  /// Blank lines stay blank and do not consume a number.
  static List<String> format(
    Iterable<String> lines, [
    WordListOptions options = const WordListOptions(),
  ]) {
    final out = <String>[];
    var index = 0;
    for (final raw in lines) {
      final text = stripMarker(raw).trim();
      if (text.isEmpty) {
        out.add('');
        continue;
      }
      out.add(
        '${options.indent}${markerFor(index, options)}${options.separator}$text',
      );
      index++;
    }
    return out;
  }

  static String formatText(
    String text, [
    WordListOptions options = const WordListOptions(),
  ]) => format(text.split('\n'), options).join('\n');

  static String removeList(String text) =>
      stripMarkers(text.split('\n')).join('\n');

  static bool isListLine(String line) => _marker.hasMatch(line);
}

// ---------------------------------------------------------------------------
// 3. Headers / footers, page numbers, date & edition
// ---------------------------------------------------------------------------

enum PageNumberStyle { plain, urduLabel, ofTotal, urduOfTotal }

class HeaderFooterConfig {
  const HeaderFooterConfig({
    this.headerTemplate = '{newspaper} — {date}',
    this.footerTemplate = '{pageLabel} | {website}',
    this.pageNumberStyle = PageNumberStyle.urduLabel,
    this.urduDigits = true,
    this.showOnFirstPage = true,
  });

  /// Placeholders: {newspaper} {tagline} {date} {edition} {issue}
  /// {page} {totalPages} {pageLabel} {website} {publisher}
  final String headerTemplate;
  final String footerTemplate;
  final PageNumberStyle pageNumberStyle;
  final bool urduDigits;
  final bool showOnFirstPage;

  Map<String, dynamic> toJson() => {
    'headerTemplate': headerTemplate,
    'footerTemplate': footerTemplate,
    'pageNumberStyle': pageNumberStyle.name,
    'urduDigits': urduDigits,
    'showOnFirstPage': showOnFirstPage,
  };

  factory HeaderFooterConfig.fromJson(Map<String, dynamic> j) =>
      HeaderFooterConfig(
        headerTemplate: '${j['headerTemplate'] ?? '{newspaper} — {date}'}',
        footerTemplate: '${j['footerTemplate'] ?? '{pageLabel} | {website}'}',
        pageNumberStyle: PageNumberStyle.values.firstWhere(
          (e) => e.name == j['pageNumberStyle'],
          orElse: () => PageNumberStyle.urduLabel,
        ),
        urduDigits: j['urduDigits'] != false,
        showOnFirstPage: j['showOnFirstPage'] != false,
      );
}

abstract final class HeaderFooterGenerator {
  static const List<String> _urduMonths = [
    'جنوری',
    'فروری',
    'مارچ',
    'اپریل',
    'مئی',
    'جون',
    'جولائی',
    'اگست',
    'ستمبر',
    'اکتوبر',
    'نومبر',
    'دسمبر',
  ];
  // DateTime.weekday: 1 = Monday .. 7 = Sunday.
  static const List<String> _urduWeekdays = [
    'پیر',
    'منگل',
    'بدھ',
    'جمعرات',
    'جمعہ',
    'ہفتہ',
    'اتوار',
  ];

  /// e.g. جمعرات، ۳ دسمبر ۲۰۲۶ء
  static String formatUrduDate(DateTime date, {bool urduDigits = true}) {
    final s =
        '${_urduWeekdays[date.weekday - 1]}، ${date.day} '
        '${_urduMonths[date.month - 1]} ${date.year}ء';
    return urduDigits ? toUrduDigits(s) : s;
  }

  /// Parses the project date string (yyyy-MM-dd); falls back to today.
  static DateTime parseProjectDate(String value) =>
      DateTime.tryParse(value) ?? DateTime.now();

  /// Date + edition line, e.g. جمعرات، ۳ دسمبر ۲۰۲۶ء | لاہور ایڈیشن
  static String dateEditionText(
    NewspaperProject project, {
    bool urduDigits = true,
  }) {
    final date = formatUrduDate(
      parseProjectDate(project.date),
      urduDigits: urduDigits,
    );
    final parts = [
      date,
      if (project.edition.trim().isNotEmpty) project.edition.trim(),
      if (project.issueNumber.trim().isNotEmpty)
        'شمارہ ${urduDigits ? toUrduDigits(project.issueNumber.trim()) : project.issueNumber.trim()}',
    ];
    return parts.join(' | ');
  }

  static String pageNumberText(
    int page,
    int totalPages, {
    PageNumberStyle style = PageNumberStyle.urduLabel,
    bool urduDigits = true,
  }) {
    String n(int v) => urduDigits ? toUrduDigits(v) : '$v';
    return switch (style) {
      PageNumberStyle.plain => n(page),
      PageNumberStyle.urduLabel => 'صفحہ ${n(page)}',
      PageNumberStyle.ofTotal => '${n(page)} / ${n(totalPages)}',
      PageNumberStyle.urduOfTotal => 'صفحہ ${n(page)} از ${n(totalPages)}',
    };
  }

  static Map<String, String> _context(
    NewspaperProject project,
    int page,
    int totalPages,
    HeaderFooterConfig config,
  ) {
    String n(int v) => config.urduDigits ? toUrduDigits(v) : '$v';
    return {
      'newspaper': project.newspaperName,
      'tagline': project.tagline,
      'date': formatUrduDate(
        parseProjectDate(project.date),
        urduDigits: config.urduDigits,
      ),
      'edition': project.edition,
      'issue': project.issueNumber.isEmpty
          ? ''
          : n(int.tryParse(fromUrduDigits(project.issueNumber)) ?? 0),
      'page': n(page),
      'totalPages': n(totalPages),
      'pageLabel': pageNumberText(
        page,
        totalPages,
        style: config.pageNumberStyle,
        urduDigits: config.urduDigits,
      ),
      'website': project.website,
      'publisher': project.publisher,
    };
  }

  /// Fills {placeholders}; unknown placeholders are left as-is.
  static String render(String template, Map<String, String> values) =>
      template.replaceAllMapped(
        RegExp(r'\{(\w+)\}'),
        (m) => values[m.group(1)] ?? m.group(0)!,
      );

  static String headerFor(
    NewspaperProject project,
    int page,
    int totalPages, [
    HeaderFooterConfig config = const HeaderFooterConfig(),
  ]) {
    if (page == 1 && !config.showOnFirstPage) return '';
    return render(
      config.headerTemplate,
      _context(project, page, totalPages, config),
    );
  }

  static String footerFor(
    NewspaperProject project,
    int page,
    int totalPages, [
    HeaderFooterConfig config = const HeaderFooterConfig(),
  ]) {
    if (page == 1 && !config.showOnFirstPage) return '';
    return render(
      config.footerTemplate,
      _context(project, page, totalPages, config),
    );
  }

  /// Ready-to-place header element at the top of [page] (caption style).
  static PageElement headerElement(
    NewspaperProject project,
    NewspaperPage page,
    int totalPages, [
    HeaderFooterConfig config = const HeaderFooterConfig(),
  ]) {
    final e = PageElement(
      id: newId('hdr'),
      type: PageElementType.text,
      text: headerFor(project, page.pageNumber, totalPages, config),
      x: 24,
      y: 8,
      width: page.width - 48,
      height: 28,
    );
    ParagraphStyles.apply(ParagraphStyleId.caption, e);
    e.extra['role'] = 'header';
    return e;
  }

  /// Ready-to-place footer element at the bottom of [page].
  static PageElement footerElement(
    NewspaperProject project,
    NewspaperPage page,
    int totalPages, [
    HeaderFooterConfig config = const HeaderFooterConfig(),
  ]) {
    final e = PageElement(
      id: newId('ftr'),
      type: PageElementType.text,
      text: footerFor(project, page.pageNumber, totalPages, config),
      x: 24,
      y: page.height - 36,
      width: page.width - 48,
      height: 28,
    );
    ParagraphStyles.apply(ParagraphStyleId.caption, e);
    e.extra['role'] = 'footer';
    return e;
  }
}

// ---------------------------------------------------------------------------
// 4. Sections
// ---------------------------------------------------------------------------

/// A newspaper section spanning a page range (Word section breaks).
class NewspaperSection {
  const NewspaperSection({
    required this.id,
    required this.name,
    this.urduName = '',
    required this.startPage,
    required this.endPage,
    this.columns = 4,
    this.headerTemplate,
  });

  final String id;
  final String name;
  final String urduName;
  final int startPage; // 1-based, inclusive
  final int endPage; // 1-based, inclusive
  final int columns;
  final String? headerTemplate; // overrides the document header

  int get pageCount => endPage - startPage + 1;
  bool containsPage(int page) => page >= startPage && page <= endPage;

  NewspaperSection copyWith({int? startPage, int? endPage, int? columns}) =>
      NewspaperSection(
        id: id,
        name: name,
        urduName: urduName,
        startPage: startPage ?? this.startPage,
        endPage: endPage ?? this.endPage,
        columns: columns ?? this.columns,
        headerTemplate: headerTemplate,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'urduName': urduName,
    'startPage': startPage,
    'endPage': endPage,
    'columns': columns,
    'headerTemplate': headerTemplate,
  };

  factory NewspaperSection.fromJson(Map<String, dynamic> j) => NewspaperSection(
    id: '${j['id'] ?? newId('sec')}',
    name: '${j['name'] ?? 'Section'}',
    urduName: '${j['urduName'] ?? ''}',
    startPage: (j['startPage'] as num?)?.toInt() ?? 1,
    endPage: (j['endPage'] as num?)?.toInt() ?? 1,
    columns: (j['columns'] as num?)?.toInt() ?? 4,
    headerTemplate: j['headerTemplate']?.toString(),
  );
}

abstract final class SectionPlanner {
  /// Standard daily-paper sections, one page each from page 1.
  static List<NewspaperSection> defaults() => const [
    NewspaperSection(
      id: 'front',
      name: 'Front Page',
      urduName: 'صفحہ اول',
      startPage: 1,
      endPage: 1,
    ),
    NewspaperSection(
      id: 'city',
      name: 'City',
      urduName: 'شہر کی خبریں',
      startPage: 2,
      endPage: 2,
    ),
    NewspaperSection(
      id: 'editorial',
      name: 'Editorial',
      urduName: 'اداریہ',
      startPage: 3,
      endPage: 3,
      columns: 3,
    ),
    NewspaperSection(
      id: 'business',
      name: 'Business',
      urduName: 'کاروبار',
      startPage: 4,
      endPage: 4,
    ),
    NewspaperSection(
      id: 'sports',
      name: 'Sports',
      urduName: 'کھیل',
      startPage: 5,
      endPage: 5,
    ),
    NewspaperSection(
      id: 'back',
      name: 'Back Page',
      urduName: 'آخری صفحہ',
      startPage: 6,
      endPage: 6,
    ),
  ];

  static NewspaperSection? sectionForPage(
    List<NewspaperSection> sections,
    int page,
  ) {
    for (final s in sections) {
      if (s.containsPage(page)) return s;
    }
    return null;
  }

  /// Splits [totalPages] across [names] as evenly as possible, in order.
  static List<NewspaperSection> assignPages(
    List<({String id, String name, String urduName})> names,
    int totalPages,
  ) {
    if (names.isEmpty || totalPages < 1) return [];
    final out = <NewspaperSection>[];
    var page = 1;
    for (var i = 0; i < names.length; i++) {
      final remaining = totalPages - page + 1;
      final slotsLeft = names.length - i;
      if (remaining <= 0) break;
      final take = slotsLeft == 1
          ? remaining
          : (remaining / slotsLeft).ceil().clamp(1, remaining);
      out.add(
        NewspaperSection(
          id: names[i].id,
          name: names[i].name,
          urduName: names[i].urduName,
          startPage: page,
          endPage: page + take - 1,
        ),
      );
      page += take;
    }
    return out;
  }

  /// Human-readable problems: bad ranges, out-of-document, overlaps,
  /// duplicate ids. Empty list = valid. Gaps are allowed.
  static List<String> validate(
    List<NewspaperSection> sections,
    int totalPages,
  ) {
    final errors = <String>[];
    final seen = <String>{};
    for (final s in sections) {
      if (!seen.add(s.id)) errors.add('Duplicate section id: ${s.id}');
      if (s.startPage < 1) errors.add('${s.name}: startPage < 1');
      if (s.endPage < s.startPage) {
        errors.add('${s.name}: endPage before startPage');
      }
      if (s.endPage > totalPages) {
        errors.add('${s.name}: endPage ${s.endPage} beyond $totalPages pages');
      }
    }
    final sorted = [...sections]
      ..sort((a, b) => a.startPage.compareTo(b.startPage));
    for (var i = 1; i < sorted.length; i++) {
      if (sorted[i].startPage <= sorted[i - 1].endPage) {
        errors.add('${sorted[i].name} overlaps ${sorted[i - 1].name}');
      }
    }
    return errors;
  }
}

// ---------------------------------------------------------------------------
// 5. AutoText / quick parts
// ---------------------------------------------------------------------------

class AutoTextEntry {
  const AutoTextEntry({
    required this.id,
    required this.title,
    required this.template,
    this.category = 'general',
  });

  final String id;
  final String title;
  final String template; // {placeholder} tokens filled by render()
  final String category;

  List<String> get placeholders =>
      RegExp(r'\{(\w+)\}')
          .allMatches(template)
          .map((m) => m.group(1)!)
          .toSet()
          .toList();

  /// Fills placeholders from [values]. Missing ones stay visible as
  /// `{name}` unless [dropMissing] removes them (and tidy double spaces).
  String render(Map<String, String> values, {bool dropMissing = false}) {
    var out = template.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) {
      final v = values[m.group(1)];
      if (v != null) return v;
      return dropMissing ? '' : m.group(0)!;
    });
    if (dropMissing) out = out.replaceAll(RegExp(r' {2,}'), ' ').trim();
    return out;
  }
}

abstract final class AutoTextLibrary {
  static const List<AutoTextEntry> all = [
    AutoTextEntry(
      id: 'dateline',
      title: 'Dateline',
      template: '{city} ({agency}): ',
      category: 'news',
    ),
    AutoTextEntry(
      id: 'dateline-reporter',
      title: 'Dateline + Reporter',
      template: '{city} ({reporter} سے): ',
      category: 'news',
    ),
    AutoTextEntry(
      id: 'agency-credit',
      title: 'Agency Credit',
      template: '({agency})',
      category: 'news',
    ),
    AutoTextEntry(
      id: 'staff-reporter',
      title: 'Staff Reporter',
      template: 'اسٹاف رپورٹر',
      category: 'news',
    ),
    AutoTextEntry(
      id: 'continuation-to',
      title: 'Baqia Safha (continued on)',
      template: '(بقیہ صفحہ نمبر {page} پر ملاحظہ فرمائیں)',
      category: 'continuation',
    ),
    AutoTextEntry(
      id: 'continuation-from',
      title: 'Baqia Az Safha (continued from)',
      template: '(بقیہ از صفحہ نمبر {page})',
      category: 'continuation',
    ),
    AutoTextEntry(
      id: 'photo-credit',
      title: 'Photo Credit',
      template: 'تصویر: {photographer}',
      category: 'photo',
    ),
    AutoTextEntry(
      id: 'breaking-label',
      title: 'Breaking Label',
      template: 'بریکنگ نیوز',
      category: 'label',
    ),
    AutoTextEntry(
      id: 'advertisement-label',
      title: 'Advertisement Label',
      template: 'اشتہار',
      category: 'label',
    ),
    AutoTextEntry(
      id: 'correction',
      title: 'Correction Note',
      template: 'تصحیح: گزشتہ شمارے میں {wrong} کی جگہ {right} پڑھا جائے۔',
      category: 'note',
    ),
    AutoTextEntry(
      id: 'editor-note',
      title: 'Editor Note',
      template: 'نوٹ: {note} (ادارہ)',
      category: 'note',
    ),
    AutoTextEntry(
      id: 'price-line',
      title: 'Price Line',
      template: 'قیمت: {price} روپے',
      category: 'masthead',
    ),
  ];

  static AutoTextEntry? byId(String id) {
    for (final e in all) {
      if (e.id == id) return e;
    }
    return null;
  }

  static List<AutoTextEntry> byCategory(String category) =>
      all.where((e) => e.category == category).toList();

  /// Renders entry [id]; throws [ArgumentError] for an unknown id.
  /// A numeric {page} value is converted to Urdu digits automatically.
  static String render(
    String id,
    Map<String, String> values, {
    bool dropMissing = false,
  }) {
    final entry = byId(id);
    if (entry == null) throw ArgumentError.value(id, 'id', 'Unknown AutoText');
    final filled = Map<String, String>.of(values);
    final page = filled['page'];
    if (page != null && RegExp(r'^[0-9]+$').hasMatch(page)) {
      filled['page'] = toUrduDigits(page);
    }
    return entry.render(filled, dropMissing: dropMissing);
  }
}

// ---------------------------------------------------------------------------
// 6. Tables
// ---------------------------------------------------------------------------

class NewspaperTableCell {
  NewspaperTableCell({
    this.text = '',
    this.rowSpan = 1,
    this.colSpan = 1,
    this.isHeader = false,
    this.alignment = 'center',
    this.backgroundColorValue,
    this.coveredByRow,
    this.coveredByCol,
  });

  String text;
  int rowSpan;
  int colSpan;
  bool isHeader;
  String alignment;
  int? backgroundColorValue;

  /// Non-null when this cell is covered by a merge anchored elsewhere;
  /// renderers skip covered cells and draw the anchor with its spans.
  int? coveredByRow;
  int? coveredByCol;

  bool get isCovered => coveredByRow != null;
  bool get isMergedAnchor => rowSpan > 1 || colSpan > 1;

  NewspaperTableCell copy() => NewspaperTableCell(
    text: text,
    rowSpan: rowSpan,
    colSpan: colSpan,
    isHeader: isHeader,
    alignment: alignment,
    backgroundColorValue: backgroundColorValue,
    coveredByRow: coveredByRow,
    coveredByCol: coveredByCol,
  );

  Map<String, dynamic> toJson() => {
    'text': text,
    'rowSpan': rowSpan,
    'colSpan': colSpan,
    'isHeader': isHeader,
    'alignment': alignment,
    'backgroundColorValue': backgroundColorValue,
    'coveredByRow': coveredByRow,
    'coveredByCol': coveredByCol,
  };

  factory NewspaperTableCell.fromJson(Map<String, dynamic> j) =>
      NewspaperTableCell(
        text: '${j['text'] ?? ''}',
        rowSpan: (j['rowSpan'] as num?)?.toInt() ?? 1,
        colSpan: (j['colSpan'] as num?)?.toInt() ?? 1,
        isHeader: j['isHeader'] == true,
        alignment: '${j['alignment'] ?? 'center'}',
        backgroundColorValue: (j['backgroundColorValue'] as num?)?.toInt(),
        coveredByRow: (j['coveredByRow'] as num?)?.toInt(),
        coveredByCol: (j['coveredByCol'] as num?)?.toInt(),
      );
}

/// Rectangular table data with Word-style row/column/merge operations.
class NewspaperTable {
  NewspaperTable(this.rows, {this.title = ''});

  List<List<NewspaperTableCell>> rows;
  String title;

  int get rowCount => rows.length;
  int get colCount => rows.isEmpty ? 0 : rows.first.length;

  factory NewspaperTable.create(
    int rowCount,
    int colCount, {
    bool headerRow = true,
    String title = '',
    List<List<String>>? values,
  }) {
    if (rowCount < 1 || colCount < 1) {
      throw ArgumentError('Table needs at least 1 row and 1 column');
    }
    return NewspaperTable(
      List.generate(
        rowCount,
        (r) => List.generate(
          colCount,
          (c) => NewspaperTableCell(
            text: values != null && r < values.length && c < values[r].length
                ? values[r][c]
                : '',
            isHeader: headerRow && r == 0,
            backgroundColorValue: headerRow && r == 0 ? 0xFFEEEEEE : null,
          ),
        ),
      ),
      title: title,
    );
  }

  void _check(int row, int col) {
    if (row < 0 || row >= rowCount || col < 0 || col >= colCount) {
      throw RangeError('Cell ($row,$col) outside ${rowCount}x$colCount table');
    }
  }

  NewspaperTableCell cellAt(int row, int col) {
    _check(row, col);
    return rows[row][col];
  }

  void setCell(int row, int col, String text) => cellAt(row, col).text = text;

  /// Cells a renderer should draw (merge anchors + plain cells).
  List<({int row, int col, NewspaperTableCell cell})> get visibleCells => [
    for (var r = 0; r < rowCount; r++)
      for (var c = 0; c < colCount; c++)
        if (!rows[r][c].isCovered) (row: r, col: c, cell: rows[r][c]),
  ];

  void addRow({int? at, List<String>? values}) {
    final index = (at ?? rowCount).clamp(0, rowCount);
    rows.insert(
      index,
      List.generate(
        colCount,
        (c) => NewspaperTableCell(
          text: values != null && c < values.length ? values[c] : '',
        ),
      ),
    );
    _fixMerges();
  }

  void removeRow(int at) {
    if (rowCount <= 1) throw StateError('Cannot remove the last row');
    _check(at, 0);
    rows.removeAt(at);
    _fixMerges();
  }

  void addColumn({int? at, List<String>? values}) {
    final index = (at ?? colCount).clamp(0, colCount);
    for (var r = 0; r < rowCount; r++) {
      rows[r].insert(
        index,
        NewspaperTableCell(
          text: values != null && r < values.length ? values[r] : '',
          isHeader: r == 0 && rows[r].any((c) => c.isHeader),
        ),
      );
    }
    _fixMerges();
  }

  void removeColumn(int at) {
    if (colCount <= 1) throw StateError('Cannot remove the last column');
    _check(0, at);
    for (final row in rows) {
      row.removeAt(at);
    }
    _fixMerges();
  }

  /// Merges the rectangle anchored at ([row],[col]). Covered cells keep
  /// their slot (rectangular grid) but point back to the anchor.
  void mergeCells(int row, int col, {int rowSpan = 1, int colSpan = 1}) {
    _check(row, col);
    if (rowSpan < 1 || colSpan < 1 || (rowSpan == 1 && colSpan == 1)) {
      throw ArgumentError('Merge span must cover more than one cell');
    }
    if (row + rowSpan > rowCount || col + colSpan > colCount) {
      throw RangeError('Merge rectangle exceeds table bounds');
    }
    unmerge(row, col);
    final anchor = rows[row][col];
    anchor
      ..rowSpan = rowSpan
      ..colSpan = colSpan;
    for (var r = row; r < row + rowSpan; r++) {
      for (var c = col; c < col + colSpan; c++) {
        if (r == row && c == col) continue;
        rows[r][c]
          ..coveredByRow = row
          ..coveredByCol = col;
      }
    }
  }

  void unmerge(int row, int col) {
    _check(row, col);
    final anchor = rows[row][col];
    for (var r = 0; r < rowCount; r++) {
      for (var c = 0; c < colCount; c++) {
        if (rows[r][c].coveredByRow == row && rows[r][c].coveredByCol == col) {
          rows[r][c]
            ..coveredByRow = null
            ..coveredByCol = null;
        }
      }
    }
    anchor
      ..rowSpan = 1
      ..colSpan = 1;
  }

  /// After structural edits, drop merges whose anchor/rectangle no
  /// longer fits, so the grid is always renderable.
  void _fixMerges() {
    for (var r = 0; r < rowCount; r++) {
      for (var c = 0; c < colCount; c++) {
        final cell = rows[r][c];
        if (cell.isMergedAnchor &&
            (r + cell.rowSpan > rowCount || c + cell.colSpan > colCount)) {
          cell
            ..rowSpan = 1
            ..colSpan = 1;
        }
        if (cell.isCovered) {
          final ar = cell.coveredByRow!, ac = cell.coveredByCol!;
          final anchorOk =
              ar < rowCount &&
              ac < colCount &&
              rows[ar][ac].isMergedAnchor &&
              r >= ar &&
              r < ar + rows[ar][ac].rowSpan &&
              c >= ac &&
              c < ac + rows[ar][ac].colSpan;
          if (!anchorOk) {
            cell
              ..coveredByRow = null
              ..coveredByCol = null;
          }
        }
      }
    }
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'rows': rows.map((r) => r.map((c) => c.toJson()).toList()).toList(),
  };

  factory NewspaperTable.fromJson(Map<String, dynamic> j) => NewspaperTable(
    (j['rows'] as List? ?? const [])
        .whereType<List>()
        .map(
          (r) => r
              .whereType<Map>()
              .map(
                (c) =>
                    NewspaperTableCell.fromJson(Map<String, dynamic>.from(c)),
              )
              .toList(),
        )
        .toList(),
    title: '${j['title'] ?? ''}',
  );

  /// Stores the table in a text element's `extra['table']`.
  PageElement toPageElement({
    double x = 24,
    double y = 24,
    double width = 360,
    double rowHeight = 32,
  }) {
    final e = PageElement(
      id: newId('tbl'),
      type: PageElementType.text,
      text: title,
      x: x,
      y: y,
      width: width,
      height: rowHeight * (rowCount + (title.isEmpty ? 0 : 1)),
      fontSize: 14,
      alignment: 'center',
    );
    e.extra['table'] = toJson();
    return e;
  }

  static NewspaperTable? fromElement(PageElement e) {
    final raw = e.extra['table'];
    return raw is Map
        ? NewspaperTable.fromJson(Map<String, dynamic>.from(raw))
        : null;
  }

  /// Cricket score table preset (Urdu headers, editable scores).
  factory NewspaperTable.scoreTable({
    String teamA = 'پاکستان',
    String teamB = 'بھارت',
  }) => NewspaperTable.create(
    3,
    4,
    title: 'اسکور بورڈ',
    values: [
      ['ٹیم', 'رنز', 'وکٹیں', 'اوورز'],
      [teamA, '', '', ''],
      [teamB, '', '', ''],
    ],
  );

  /// Market rates preset (gold, dollar, petrol…), rates left to fill.
  factory NewspaperTable.marketRates() => NewspaperTable.create(
    6,
    3,
    title: 'بازار کے نرخ',
    values: const [
      ['اشیا', 'نرخ', 'تبدیلی'],
      ['سونا (فی تولہ)', '', ''],
      ['چاندی (فی تولہ)', '', ''],
      ['امریکی ڈالر', '', ''],
      ['پیٹرول (فی لیٹر)', '', ''],
      ['ڈیزل (فی لیٹر)', '', ''],
    ],
  );
}

// ---------------------------------------------------------------------------
// 7. Format painter
// ---------------------------------------------------------------------------

/// Word's Format Painter: copy formatting from one element, paint it
/// onto others. Text, position, size and image are never copied.
class FormatPainter {
  Map<String, dynamic>? _clipboard;

  bool get hasFormat => _clipboard != null;
  Map<String, dynamic>? get clipboard =>
      _clipboard == null ? null : Map.of(_clipboard!);

  void clear() => _clipboard = null;

  /// Extra keys that count as formatting (style presets / paragraph).
  static const List<String> formatExtraKeys = [
    'stylePreset',
    'paragraphStyle',
    'letterSpacing',
    'strokeWidth',
    'strokeColorValue',
    'shadowBlur',
    'shadowDx',
    'shadowDy',
    'shadowColorValue',
    'spaceBefore',
    'spaceAfter',
    'italic',
  ];

  static Map<String, dynamic> copyFrom(PageElement source) => {
    'fontFamily': source.fontFamily,
    'fontSize': source.fontSize,
    'fontWeight': source.fontWeight,
    'colorValue': source.colorValue,
    'backgroundColorValue': source.backgroundColorValue,
    'alignment': source.alignment,
    'lineHeight': source.lineHeight,
    'textDirection': source.textDirection,
    'extra': {
      for (final k in formatExtraKeys)
        if (source.extra.containsKey(k)) k: source.extra[k],
    },
  };

  static void applyTo(PageElement target, Map<String, dynamic> format) {
    double d(String k, double f) => (format[k] as num?)?.toDouble() ?? f;
    target
      ..fontFamily = '${format['fontFamily'] ?? target.fontFamily}'
      ..fontSize = d('fontSize', target.fontSize)
      ..fontWeight =
          (format['fontWeight'] as num?)?.toInt() ?? target.fontWeight
      ..colorValue =
          (format['colorValue'] as num?)?.toInt() ?? target.colorValue
      ..backgroundColorValue = (format['backgroundColorValue'] as num?)?.toInt()
      ..alignment = '${format['alignment'] ?? target.alignment}'
      ..lineHeight = d('lineHeight', target.lineHeight)
      ..textDirection = '${format['textDirection'] ?? target.textDirection}';
    final extra = format['extra'];
    if (extra is Map) {
      for (final k in formatExtraKeys) {
        if (extra.containsKey(k)) {
          target.extra[k] = extra[k];
        } else {
          target.extra.remove(k);
        }
      }
    }
  }

  /// Picks up [source]'s formatting; returns the copied map.
  Map<String, dynamic> pickUp(PageElement source) =>
      _clipboard = copyFrom(source);

  /// Paints the picked-up formatting onto [target]. False if empty.
  bool paint(PageElement target) {
    if (_clipboard == null) return false;
    applyTo(target, _clipboard!);
    return true;
  }
}

// ---------------------------------------------------------------------------
// 8. PNG / JPG export helpers (package:image)
// ---------------------------------------------------------------------------

enum ExportImageFormat {
  png('png', 'image/png'),
  jpg('jpg', 'image/jpeg');

  const ExportImageFormat(this.extension, this.mimeType);
  final String extension;
  final String mimeType;
}

/// Encodes raster images for sharing/printing. Capturing a widget to
/// pixels (RepaintBoundary) stays in the UI; hand the RGBA bytes or an
/// [img.Image] here and get PNG/JPG bytes plus a clean filename.
abstract final class ImageExportHelper {
  static Uint8List encodePng(img.Image image) => img.encodePng(image);

  /// [quality] is clamped to 1..100.
  static Uint8List encodeJpg(img.Image image, {int quality = 90}) =>
      img.encodeJpg(image, quality: quality.clamp(1, 100));

  static Uint8List encode(
    img.Image image,
    ExportImageFormat format, {
    int quality = 90,
  }) => switch (format) {
    ExportImageFormat.png => encodePng(image),
    ExportImageFormat.jpg => encodeJpg(image, quality: quality),
  };

  /// Builds an image from raw RGBA pixels (e.g. a boundary capture).
  static img.Image imageFromRgba(int width, int height, Uint8List rgba) {
    if (width < 1 || height < 1) {
      throw ArgumentError('Image size must be positive: ${width}x$height');
    }
    if (rgba.length < width * height * 4) {
      throw ArgumentError(
        'RGBA buffer too small: ${rgba.length} < ${width * height * 4}',
      );
    }
    return img.Image.fromBytes(
      width: width,
      height: height,
      bytes: rgba.buffer,
      bytesOffset: rgba.offsetInBytes,
      numChannels: 4,
      order: img.ChannelOrder.rgba,
    );
  }

  static Uint8List encodeRgba(
    int width,
    int height,
    Uint8List rgba,
    ExportImageFormat format, {
    int quality = 90,
  }) => encode(imageFromRgba(width, height, rgba), format, quality: quality);

  static bool isPng(Uint8List bytes) =>
      bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47;

  static bool isJpg(Uint8List bytes) =>
      bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF;

  /// Filesystem-safe slug: lowercase ASCII words joined by '-'.
  /// Non-ASCII (e.g. Urdu) titles fall back to [fallback].
  static String sanitizeFilename(String name, {String fallback = 'page'}) {
    final slug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return slug.isEmpty ? fallback : slug;
  }

  /// e.g. roznama-nigraan-page-01-2026-12-03.png
  static String pageFilename({
    required String newspaperTitle,
    required int pageNumber,
    required ExportImageFormat format,
    DateTime? date,
  }) {
    final base = sanitizeFilename(newspaperTitle, fallback: 'newspaper');
    final page = pageNumber.toString().padLeft(2, '0');
    final stamp = date == null
        ? ''
        : '-${date.year}-${date.month.toString().padLeft(2, '0')}-'
              '${date.day.toString().padLeft(2, '0')}';
    return '$base-page-$page$stamp.${format.extension}';
  }
}
