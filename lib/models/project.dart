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
    final j = toJson()..['id'] = newId('el');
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
    this.width = 794, // A4 @96dpi
    this.height = 1123,
    this.backgroundColorValue = 0xFFFFFFFF,
    List<PageElement>? elements,
    Map<String, dynamic>? extra,
  }) : elements = elements ?? <PageElement>[],
       extra = extra ?? <String, dynamic>{};

  final String id;
  String name;
  int pageNumber;
  double width, height;
  int backgroundColorValue;
  List<PageElement> elements;
  Map<String, dynamic> extra;

  String get title => name;
  set title(String v) => name = v;

  NewspaperPage copyWith({
    String? name,
    int? pageNumber,
    double? width,
    double? height,
    int? backgroundColorValue,
    List<PageElement>? elements,
  }) => NewspaperPage(
    id: id,
    name: name ?? this.name,
    pageNumber: pageNumber ?? this.pageNumber,
    width: width ?? this.width,
    height: height ?? this.height,
    backgroundColorValue: backgroundColorValue ?? this.backgroundColorValue,
    elements: elements ?? this.elements,
    extra: Map.of(extra),
  );

  NewspaperPage duplicate(int newPageNumber) {
    final j = toJson()
      ..['id'] = newId('page')
      ..['pageNumber'] = newPageNumber;
    return NewspaperPage.fromJson(j);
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

  factory NewspaperPage.fromJson(Map<String, dynamic> json) => NewspaperPage(
    id: _s(json['id'], newId('page')),
    name: _s(json['name'] ?? json['title'], 'Page 1'),
    pageNumber: _i(json['pageNumber'], 1),
    width: _d(json['width'], 794),
    height: _d(json['height'], 1123),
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

  NewspaperPage addPage() {
    final p = NewspaperPage(
      id: newId('page'),
      name: 'Page ${pages.length + 1}',
      pageNumber: pages.length + 1,
    );
    pages.add(p);
    touch();
    return p;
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
