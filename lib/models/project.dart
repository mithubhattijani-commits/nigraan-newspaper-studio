/// JSON models for Nigraan Newspaper Studio.
///
/// Field names used by other modules are kept stable: [PageElement.type] is a
/// String ('text' | 'image' | 'line' | 'banner' | 'headline'), page label is
/// [NewspaperPage.name], element style uses alignment/fontWeight/
/// textDirection/fontFamily/lineHeight, image path may live in
/// `extra['imagePath']` (also exposed as [PageElement.imagePath]).
library;

import 'dart:convert';

/// Element type constants (stored as plain strings in JSON).
abstract final class PageElementType {
  static const String text = 'text';
  static const String image = 'image';
  static const String line = 'line';
  static const String banner = 'banner';
  static const String headline = 'headline';
  static const List<String> all = [text, image, line, banner, headline];
}

String newId(String prefix) =>
    '$prefix-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

/// A named page size (portrait dimensions).
///
/// [width]/[height] are page units at 96 dpi — the same units
/// [NewspaperPage.width]/[NewspaperPage.height] and every element
/// coordinate already use, so existing projects need no migration.
/// A4 stays exactly 794x1123 and A3 exactly 1123x1587 (the legacy
/// rounded values); the newspaper sizes are the rounded 96-dpi
/// equivalents of their millimetre dimensions. [widthMm]/[heightMm]
/// carry the exact physical size for labels and PDF export.
class PageSizePreset {
  const PageSizePreset({
    required this.id,
    required this.label,
    required this.widthMm,
    required this.heightMm,
    required this.width,
    required this.height,
  });

  /// Stable id stored/passed around as a plain string:
  /// 'broadsheet' | 'tabloid' | 'berliner' | 'a3' | 'a4' | 'custom'.
  final String id;
  final String label;

  /// Exact physical portrait size in millimetres.
  final double widthMm, heightMm;

  /// Portrait size in page units @96 dpi (rounded, legacy-compatible).
  final double width, height;

  bool get isCustom => id == PageSizes.customId;

  /// e.g. '381×578 mm' (portrait dimensions, as entered for custom).
  String get dimensionLabel =>
      '${PageSizes.formatMm(widthMm)}×${PageSizes.formatMm(heightMm)} mm';

  /// e.g. 'Broadsheet • 381×578 mm'.
  String get labelWithDimensions => '$label • $dimensionLabel';

  double widthFor({bool landscape = false}) => landscape ? height : width;
  double heightFor({bool landscape = false}) => landscape ? width : height;

  /// True when page units [w]x[h] are this size in either orientation
  /// (within [tolerance] units, so unrounded mm conversions match too).
  bool matches(double w, double h, {double tolerance = 2}) =>
      ((w - width).abs() <= tolerance && (h - height).abs() <= tolerance) ||
      ((w - height).abs() <= tolerance && (h - width).abs() <= tolerance);

  @override
  String toString() => 'PageSizePreset($id, $dimensionLabel)';
}

/// Page-size presets and conversions. [NewspaperPage.width]/height in
/// page units @96 dpi remain the single source of truth — no size id
/// is persisted, so a page resized by hand is simply re-detected (or
/// reported as Custom) from its dimensions.
abstract final class PageSizes {
  static const String customId = 'custom';

  /// Export size meaning "each page at its own physical size".
  static const String autoId = 'auto';

  static const double unitsPerMm = 96 / 25.4;
  static const double mmPerUnit = 25.4 / 96;

  /// Feasible custom range per side, in millimetres.
  static const double minCustomMm = 50;
  static const double maxCustomMm = 1000;

  /// Broadsheet 381×578 mm = 1440×2185 units.
  static const PageSizePreset broadsheet = PageSizePreset(
    id: 'broadsheet',
    label: 'Broadsheet',
    widthMm: 381,
    heightMm: 578,
    width: 1440,
    height: 2185,
  );

  /// Tabloid 279.4×431.8 mm (11×17 in) = 1056×1632 units.
  static const PageSizePreset tabloid = PageSizePreset(
    id: 'tabloid',
    label: 'Tabloid',
    widthMm: 279.4,
    heightMm: 431.8,
    width: 1056,
    height: 1632,
  );

  /// Berliner 315×470 mm = 1191×1776 units.
  static const PageSizePreset berliner = PageSizePreset(
    id: 'berliner',
    label: 'Berliner',
    widthMm: 315,
    heightMm: 470,
    width: 1191,
    height: 1776,
  );

  /// A3 297×420 mm = 1123×1587 units (legacy rounded values).
  static const PageSizePreset a3 = PageSizePreset(
    id: 'a3',
    label: 'A3',
    widthMm: 297,
    heightMm: 420,
    width: 1123,
    height: 1587,
  );

  /// A4 210×297 mm = 794×1123 units (legacy rounded values, default).
  static const PageSizePreset a4 = PageSizePreset(
    id: 'a4',
    label: 'A4',
    widthMm: 210,
    heightMm: 297,
    width: 794,
    height: 1123,
  );

  /// All fixed presets, largest first. Custom has no fixed size; build
  /// one with [custom] / [customFromUnits].
  static const List<PageSizePreset> presets = [
    broadsheet,
    tabloid,
    berliner,
    a3,
    a4,
  ];

  static double mmToUnits(double mm) => mm * unitsPerMm;
  static double unitsToMm(double units) => units * mmPerUnit;

  /// '381' for whole millimetres, '279.4' otherwise.
  static String formatMm(double mm) {
    final rounded = mm.roundToDouble();
    // 0.06 tolerance: legacy custom pages stored rounded units, so
    // 400mm came back as 400.05 and printed '400.1'.
    if ((mm - rounded).abs() <= 0.06) return '${rounded.toInt()}';
    return mm.toStringAsFixed(1);
  }

  /// Preset for an id/name, case/space/hyphen-insensitive
  /// ('A3', 'a-3', 'Broadsheet' all work). Returns null for
  /// 'custom'/'auto'/unknown — those have no fixed dimensions.
  static PageSizePreset? byId(String? id) {
    final key = (id ?? '').toLowerCase().replaceAll(RegExp(r'[\s\-_]'), '');
    for (final p in presets) {
      if (p.id == key) return p;
    }
    return null;
  }

  /// A custom size from millimetres, clamped to
  /// [minCustomMm]..[maxCustomMm] per side. Dimensions are kept as
  /// entered (width may exceed height for a landscape custom page).
  static PageSizePreset custom({
    required double widthMm,
    required double heightMm,
  }) {
    final w = widthMm.clamp(minCustomMm, maxCustomMm).toDouble();
    final h = heightMm.clamp(minCustomMm, maxCustomMm).toDouble();
    return PageSizePreset(
      id: customId,
      label: 'Custom',
      widthMm: w,
      heightMm: h,
      // Exact (unrounded) units so mm round-trips: 300x400mm must
      // label '300×400 mm', not '300×400.1 mm'. Fixed presets keep
      // their legacy rounded units.
      width: mmToUnits(w),
      height: mmToUnits(h),
    );
  }

  /// A custom size describing existing page units [w]x[h] as-is.
  static PageSizePreset customFromUnits(double w, double h) => PageSizePreset(
    id: customId,
    label: 'Custom',
    widthMm: unitsToMm(w),
    heightMm: unitsToMm(h),
    width: w,
    height: h,
  );

  /// The preset matching page units [w]x[h] (either orientation),
  /// or null when the page is a custom size.
  static PageSizePreset? detect(double w, double h, {double tolerance = 2}) {
    for (final p in presets) {
      if (p.matches(w, h, tolerance: tolerance)) return p;
    }
    return null;
  }

  /// [detect], falling back to a Custom preset of the exact size.
  static PageSizePreset detectOrCustom(double w, double h) =>
      detect(w, h) ?? customFromUnits(w, h);

  /// e.g. 'Broadsheet', or 'Custom' for unmatched dimensions.
  static String labelFor(double w, double h) => detectOrCustom(w, h).label;

  /// e.g. '381×578 mm' (physical size, orientation as given).
  static String dimensionLabelFor(double w, double h) =>
      '${formatMm(unitsToMm(w))}×${formatMm(unitsToMm(h))} mm';
}

double _d(Object? v, double f) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? f;
int _i(Object? v, int f) =>
    v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? f;
String _s(Object? v, String f) => v == null ? f : '$v';

class PageElement {
  PageElement({
    required this.id,
    required this.type,
    this.text = '',
    this.x = 24,
    this.y = 24,
    this.width = 320,
    this.height = 120,
    this.fontSize = 18,
    this.fontFamily = 'Noto Nastaliq Urdu',
    this.colorValue = 0xFF000000,
    this.backgroundColorValue,
    this.alignment = 'right',
    this.lineHeight = 1.8,
    this.fontWeight = 400,
    this.textDirection = 'rtl',
    this.rotation = 0,
    this.zIndex = 0,
    String? imagePath,
    Map<String, dynamic>? extra,
  }) : extra = extra ?? <String, dynamic>{} {
    if (imagePath != null) this.extra['imagePath'] = imagePath;
  }

  final String id;
  String type; // text | image | line | banner | headline
  String text; // for images: caption
  double x, y, width, height;
  double fontSize;
  String fontFamily;
  int colorValue;
  int? backgroundColorValue;
  String alignment; // left | center | right | justify
  double lineHeight;
  int fontWeight; // 100..900
  String textDirection; // rtl | ltr
  double rotation; // degrees
  int zIndex;
  Map<String, dynamic> extra;

  String? get imagePath => extra['imagePath']?.toString();
  set imagePath(String? v) =>
      v == null ? extra.remove('imagePath') : extra['imagePath'] = v;

  /// Photo crop inside the box: zoom 1..4 (1 = full cover fit) and
  /// pan offsets -1..1 (alignment: -1 left/top edge, 0 centre,
  /// 1 right/bottom edge). Stored in [extra] so JSON, undo snapshots,
  /// templates and PDF export all carry them with no schema change.
  double get imageZoom => _d(extra['imageZoom'], 1).clamp(1.0, 4.0);
  set imageZoom(double v) => extra['imageZoom'] = v.clamp(1.0, 4.0);
  double get imageOffsetX => _d(extra['imageOffsetX'], 0).clamp(-1.0, 1.0);
  set imageOffsetX(double v) => extra['imageOffsetX'] = v.clamp(-1.0, 1.0);
  double get imageOffsetY => _d(extra['imageOffsetY'], 0).clamp(-1.0, 1.0);
  set imageOffsetY(double v) => extra['imageOffsetY'] = v.clamp(-1.0, 1.0);
  bool get hasImageCrop =>
      imageZoom > 1.001 || imageOffsetX != 0 || imageOffsetY != 0;
  void resetImageCrop() {
    extra.remove('imageZoom');
    extra.remove('imageOffsetX');
    extra.remove('imageOffsetY');
  }

  String get textAlign => alignment;
  set textAlign(String v) => alignment = v;
  bool get isRtl => textDirection != 'ltr';

  factory PageElement.textBox(
    String text, {
    double x = 24,
    double y = 24,
    double width = 746,
    double fontSize = 18,
  }) => PageElement(
    id: newId('el'),
    type: PageElementType.text,
    text: text,
    x: x,
    y: y,
    width: width,
    fontSize: fontSize,
  );

  factory PageElement.bannerBox(String text, {double y = 24}) => PageElement(
    id: newId('el'),
    type: PageElementType.banner,
    text: text,
    x: 24,
    y: y,
    width: 746,
    height: 90,
    fontSize: 40,
    fontWeight: 800,
    alignment: 'center',
  );

  factory PageElement.imageBox(
    String path, {
    double x = 24,
    double y = 24,
    double width = 360,
    double height = 240,
  }) => PageElement(
    id: newId('img'),
    type: PageElementType.image,
    x: x,
    y: y,
    width: width,
    height: height,
    imagePath: path,
  );

  factory PageElement.lineBox({double y = 24}) => PageElement(
    id: newId('el'),
    type: PageElementType.line,
    x: 24,
    y: y,
    width: 746,
    height: 2,
  );

  PageElement copyWith({
    String? type,
    String? text,
    double? x,
    double? y,
    double? width,
    double? height,
    double? fontSize,
    String? fontFamily,
    int? colorValue,
    int? backgroundColorValue,
    String? alignment,
    double? lineHeight,
    int? fontWeight,
    String? textDirection,
    double? rotation,
    int? zIndex,
    Map<String, dynamic>? extra,
  }) => PageElement(
    id: id,
    type: type ?? this.type,
    text: text ?? this.text,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    fontSize: fontSize ?? this.fontSize,
    fontFamily: fontFamily ?? this.fontFamily,
    colorValue: colorValue ?? this.colorValue,
    backgroundColorValue: backgroundColorValue ?? this.backgroundColorValue,
    alignment: alignment ?? this.alignment,
    lineHeight: lineHeight ?? this.lineHeight,
    fontWeight: fontWeight ?? this.fontWeight,
    textDirection: textDirection ?? this.textDirection,
    rotation: rotation ?? this.rotation,
    zIndex: zIndex ?? this.zIndex,
    extra: extra ?? Map.of(this.extra),
  );

  PageElement duplicate() {
    // JSON round-trip = deep copy: nested extra maps/lists (gradient,
    // table, crop…) are not shared with the original.
    final j = jsonDecode(jsonEncode(toJson())) as Map<String, dynamic>
      ..['id'] = newId('el');
    return PageElement.fromJson(j);
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'text': text,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'fontSize': fontSize,
    'fontFamily': fontFamily,
    'colorValue': colorValue,
    'backgroundColorValue': backgroundColorValue,
    'alignment': alignment,
    'lineHeight': lineHeight,
    'fontWeight': fontWeight,
    'textDirection': textDirection,
    'rotation': rotation,
    'zIndex': zIndex,
    'extra': extra,
  };

  factory PageElement.fromJson(Map<String, dynamic> json) => PageElement(
    id: _s(json['id'], newId('el')),
    type: _s(json['type'], PageElementType.text),
    text: _s(json['text'], ''),
    x: _d(json['x'], 24),
    y: _d(json['y'], 24),
    width: _d(json['width'], 320),
    height: _d(json['height'], 120),
    fontSize: _d(json['fontSize'], 18),
    fontFamily: _s(json['fontFamily'], 'Noto Nastaliq Urdu'),
    colorValue: _i(json['colorValue'], 0xFF000000),
    backgroundColorValue: json['backgroundColorValue'] == null
        ? null
        : _i(json['backgroundColorValue'], 0xFFFFFFFF),
    alignment: _s(json['alignment'] ?? json['textAlign'], 'right'),
    lineHeight: _d(json['lineHeight'], 1.8),
    fontWeight: _i(json['fontWeight'] ?? json['fontWeightValue'], 400),
    textDirection: _s(json['textDirection'], 'rtl'),
    rotation: _d(json['rotation'], 0),
    zIndex: _i(json['zIndex'], 0),
    extra: json['extra'] is Map
        ? Map<String, dynamic>.from(json['extra'] as Map)
        : {},
  );
}

class NewspaperPage {
  NewspaperPage({
    required this.id,
    this.name = 'Page 1',
    this.pageNumber = 1,
    this.width = 794, // A4 @96dpi (PageSizes.a4)
    this.height = 1123,
    this.backgroundColorValue = 0xFFFFFFFF,
    List<PageElement>? elements,
    Map<String, dynamic>? extra,
  }) : elements = elements ?? <PageElement>[],
       extra = extra ?? <String, dynamic>{};

  /// A page at a [PageSizePreset] size (portrait unless [landscape]).
  factory NewspaperPage.sized({
    required String id,
    required PageSizePreset preset,
    bool landscape = false,
    String name = 'Page 1',
    int pageNumber = 1,
    int backgroundColorValue = 0xFFFFFFFF,
    List<PageElement>? elements,
    Map<String, dynamic>? extra,
  }) => NewspaperPage(
    id: id,
    name: name,
    pageNumber: pageNumber,
    width: preset.widthFor(landscape: landscape),
    height: preset.heightFor(landscape: landscape),
    backgroundColorValue: backgroundColorValue,
    elements: elements,
    extra: extra == null
        ? null
        : (Map<String, dynamic>.of(extra)
            ..remove('pageSizeId')
            ..remove('pageWidthMm')
            ..remove('pageHeightMm')),
  );

  /// A page at a custom millimetre size (clamped, see [PageSizes.custom]).
  factory NewspaperPage.customMm({
    required String id,
    required double widthMm,
    required double heightMm,
    String name = 'Page 1',
    int pageNumber = 1,
    int backgroundColorValue = 0xFFFFFFFF,
    List<PageElement>? elements,
    Map<String, dynamic>? extra,
  }) => NewspaperPage.sized(
    id: id,
    preset: PageSizes.custom(widthMm: widthMm, heightMm: heightMm),
    name: name,
    pageNumber: pageNumber,
    backgroundColorValue: backgroundColorValue,
    elements: elements,
    extra: extra,
  );

  final String id;
  String name;
  int pageNumber;

  /// Page size in units @96 dpi (A4 = 794x1123, broadsheet =
  /// 1440x2185). These two fields are the whole persisted size;
  /// preset identity is derived from them, never stored separately.
  double width, height;
  int backgroundColorValue;
  List<PageElement> elements;
  Map<String, dynamic> extra;

  String get title => name;
  set title(String v) => name = v;

  bool get isLandscape => width > height;
  String get orientationLabel => isLandscape ? 'Landscape' : 'Portrait';

  /// Detected preset for this page, or a Custom preset of its exact
  /// size when the dimensions match no fixed preset.
  PageSizePreset get sizePreset => PageSizes.detectOrCustom(width, height);

  /// 'broadsheet' | 'tabloid' | 'berliner' | 'a3' | 'a4' | 'custom'.
  String get sizeId => sizePreset.id;

  /// e.g. 'Broadsheet' / 'A3' / 'Custom'.
  String get sizeLabel => sizePreset.label;

  /// Physical size as oriented, e.g. '381×578 mm'. Detected presets
  /// report their exact mm (rounded page units would give 578.1);
  /// custom pages report their units converted back to mm.
  String get sizeDimensionLabel =>
      '${PageSizes.formatMm(widthMm)}×${PageSizes.formatMm(heightMm)} mm';

  double get widthMm {
    final preset = PageSizes.detect(width, height);
    if (preset != null) return isLandscape ? preset.heightMm : preset.widthMm;
    return PageSizes.unitsToMm(width);
  }

  double get heightMm {
    final preset = PageSizes.detect(width, height);
    if (preset != null) return isLandscape ? preset.widthMm : preset.heightMm;
    return PageSizes.unitsToMm(height);
  }

  /// Resizes the page to [preset] (keeping elements untouched —
  /// callers that shrink a page should clamp elements inside, as the
  /// designer and page manager do).
  ///
  /// Also clears the designer's cached size keys
  /// (`extra['pageSizeId']`/`pageWidthMm`/`pageHeightMm`) so it
  /// re-derives id + mm from the new width/height instead of showing
  /// the old size. Width/height stay the single source of truth.
  void applyPageSize(PageSizePreset preset, {bool landscape = false}) {
    width = preset.widthFor(landscape: landscape);
    height = preset.heightFor(landscape: landscape);
    extra.remove('pageSizeId');
    extra.remove('pageWidthMm');
    extra.remove('pageHeightMm');
  }

  /// Resizes the page to a custom millimetre size, as entered.
  void applyCustomSizeMm(double widthMm, double heightMm) =>
      applyPageSize(PageSizes.custom(widthMm: widthMm, heightMm: heightMm));

  NewspaperPage copyWith({
    String? name,
    int? pageNumber,
    double? width,
    double? height,
    int? backgroundColorValue,
    List<PageElement>? elements,
    Map<String, dynamic>? extra,
  }) => NewspaperPage(
    id: id,
    name: name ?? this.name,
    pageNumber: pageNumber ?? this.pageNumber,
    width: width ?? this.width,
    height: height ?? this.height,
    backgroundColorValue: backgroundColorValue ?? this.backgroundColorValue,
    elements: elements ?? this.elements,
    extra: extra ?? Map.of(this.extra),
  );

  NewspaperPage duplicate(int newPageNumber) {
    // Deep copy via JSON; every element also gets a fresh id so the
    // copy never collides with the source in designer selection/undo.
    final j = jsonDecode(jsonEncode(toJson())) as Map<String, dynamic>
      ..['id'] = newId('page')
      ..['pageNumber'] = newPageNumber;
    final copy = NewspaperPage.fromJson(j);
    copy.elements = [for (final e in copy.elements) e.duplicate()];
    return copy;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'pageNumber': pageNumber,
    'width': width,
    'height': height,
    'backgroundColorValue': backgroundColorValue,
    'elements': elements.map((e) => e.toJson()).toList(),
    'extra': extra,
  };

  factory NewspaperPage.fromJson(Map<String, dynamic> json) {
    // Any positive width/height is kept as-is (broadsheet, custom, …);
    // missing/corrupt dimensions fall back to legacy A4.
    final w = _d(json['width'], PageSizes.a4.width);
    final h = _d(json['height'], PageSizes.a4.height);
    return NewspaperPage(
      id: _s(json['id'], newId('page')),
      name: _s(json['name'] ?? json['title'], 'Page 1'),
      pageNumber: _i(json['pageNumber'], 1),
      width: w > 0 ? w : PageSizes.a4.width,
      height: h > 0 ? h : PageSizes.a4.height,
      backgroundColorValue: _i(json['backgroundColorValue'], 0xFFFFFFFF),
      elements: (json['elements'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => PageElement.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      extra: json['extra'] is Map
          ? Map<String, dynamic>.from(json['extra'] as Map)
          : {},
    );
  }
}

class NewspaperProject {
  NewspaperProject({
    required this.id,
    this.title = 'Roznama Nigraan',
    this.newspaperName = 'روزنامہ نگراں',
    this.tagline = 'عوام کی آواز',
    this.publisher = 'Nigraan TV',
    this.editor = '',
    this.contact = '',
    this.website = 'nigraantv.xyz',
    this.edition = '',
    String? date,
    this.issueNumber = '',
    this.price = '',
    this.templateId,
    List<NewspaperPage>? pages,
    DateTime? createdAt,
    DateTime? updatedAt,
    Map<String, dynamic>? extra,
  }) : date = date ?? _today(),
       pages = (pages == null || pages.isEmpty)
           ? [NewspaperPage(id: 'page-1')]
           : pages,
       createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now(),
       extra = extra ?? <String, dynamic>{};

  factory NewspaperProject.create({String? title}) =>
      NewspaperProject(id: newId('proj'), title: title ?? 'Roznama Nigraan');

  final String id;
  String title, newspaperName, tagline, publisher, editor, contact, website;
  String edition, date, issueNumber, price;
  String? templateId;
  List<NewspaperPage> pages;
  DateTime createdAt, updatedAt;
  Map<String, dynamic> extra;

  static String _today() {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  void touch() => updatedAt = DateTime.now();

  /// Adds a page. Without [preset] it inherits the last page's size
  /// and background (so a broadsheet/custom project stays that size);
  /// pass a preset (or a [PageSizes.custom] size) to choose explicitly.
  NewspaperPage addPage({PageSizePreset? preset, bool landscape = false}) {
    final last = pages.isEmpty ? null : pages.last;
    final p = NewspaperPage(
      id: newId('page'),
      name: 'Page ${pages.length + 1}',
      pageNumber: pages.length + 1,
      width: preset?.widthFor(landscape: landscape) ?? last?.width ?? 794,
      height: preset?.heightFor(landscape: landscape) ?? last?.height ?? 1123,
      backgroundColorValue: last?.backgroundColorValue ?? 0xFFFFFFFF,
    );
    pages.add(p);
    renumberPages();
    touch();
    return p;
  }

  /// Deep-copies page [index] right after itself ('… copy'), renumbers.
  NewspaperPage? duplicatePage(int index) {
    if (index < 0 || index >= pages.length) return null;
    final copy = pages[index].duplicate(index + 2)
      ..name = '${pages[index].name} copy';
    pages.insert(index + 1, copy);
    renumberPages();
    touch();
    return copy;
  }

  /// Moves page [from] to [to] (both clamped), renumbers. Returns
  /// true when the order actually changed.
  bool movePage(int from, int to) {
    if (pages.isEmpty) return false;
    final f = from.clamp(0, pages.length - 1);
    final t = to.clamp(0, pages.length - 1);
    if (f == t) return false;
    pages.insert(t, pages.removeAt(f));
    renumberPages();
    touch();
    return true;
  }

  /// Removes page [index]; refuses to remove the last page.
  bool removePage(int index) {
    if (pages.length <= 1 || index < 0 || index >= pages.length) {
      return false;
    }
    pages.removeAt(index);
    renumberPages();
    touch();
    return true;
  }

  void renumberPages() {
    for (var i = 0; i < pages.length; i++) {
      pages[i].pageNumber = i + 1;
    }
  }

  NewspaperProject copyWith({
    String? title,
    String? newspaperName,
    String? tagline,
    String? publisher,
    String? editor,
    String? contact,
    String? website,
    String? edition,
    String? date,
    String? issueNumber,
    String? price,
    String? templateId,
    List<NewspaperPage>? pages,
  }) => NewspaperProject(
    id: id,
    title: title ?? this.title,
    newspaperName: newspaperName ?? this.newspaperName,
    tagline: tagline ?? this.tagline,
    publisher: publisher ?? this.publisher,
    editor: editor ?? this.editor,
    contact: contact ?? this.contact,
    website: website ?? this.website,
    edition: edition ?? this.edition,
    date: date ?? this.date,
    issueNumber: issueNumber ?? this.issueNumber,
    price: price ?? this.price,
    templateId: templateId ?? this.templateId,
    pages: pages ?? this.pages,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
    extra: Map.of(extra),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'newspaperName': newspaperName,
    'tagline': tagline,
    'publisher': publisher,
    'editor': editor,
    'contact': contact,
    'website': website,
    'edition': edition,
    'date': date,
    'issueNumber': issueNumber,
    'price': price,
    'templateId': templateId,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'pages': pages.map((p) => p.toJson()).toList(),
    'extra': extra,
  };

  String encode() => jsonEncode(toJson());

  factory NewspaperProject.fromJson(Map<String, dynamic> json) =>
      NewspaperProject(
        id: _s(json['id'], newId('proj')),
        title: _s(json['title'], 'Roznama Nigraan'),
        newspaperName: _s(json['newspaperName'], 'روزنامہ نگراں'),
        tagline: _s(json['tagline'], 'عوام کی آواز'),
        publisher: _s(json['publisher'], 'Nigraan TV'),
        editor: _s(json['editor'], ''),
        contact: _s(json['contact'], ''),
        website: _s(json['website'], 'nigraantv.xyz'),
        edition: _s(json['edition'], ''),
        date: _s(json['date'], _today()),
        issueNumber: _s(json['issueNumber'], ''),
        price: _s(json['price'], ''),
        templateId: json['templateId']?.toString(),
        createdAt: DateTime.tryParse('${json['createdAt'] ?? ''}'),
        updatedAt: DateTime.tryParse('${json['updatedAt'] ?? ''}'),
        pages: (json['pages'] as List? ?? const [])
            .whereType<Map>()
            .map((p) => NewspaperPage.fromJson(Map<String, dynamic>.from(p)))
            .toList(),
        extra: json['extra'] is Map
            ? Map<String, dynamic>.from(json['extra'] as Map)
            : {},
      );

  factory NewspaperProject.decode(String s) =>
      NewspaperProject.fromJson(jsonDecode(s) as Map<String, dynamic>);
}
