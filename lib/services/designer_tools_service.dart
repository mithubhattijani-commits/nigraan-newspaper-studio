/// Pure designer logic for Nigraan Newspaper Studio: align, distribute,
/// group, layers, hide/lock, exact numeric placement, copy-style, shapes,
/// gradients, opacity/shadow, preflight, master-page elements and
/// bleed/crop-mark geometry.
///
/// No Flutter imports: everything operates on the shared [PageElement]
/// model (mutable x/y/width/height, `zIndex` ascending = back-to-front,
/// flags in the `extra` bag) so it is unit-testable and reusable from the
/// PDF exporter. New `extra` keys introduced here (all JSON-safe, so undo
/// snapshots/templates carry them with no schema change):
///   hidden (bool), groupId (String), opacity (double 0..1),
///   shapeKind (String), gradient (Map), master (bool), bleed (bool),
///   overflow (bool, set by the text engine when text does not fit).
/// Existing keys reused: locked, shadowBlur/shadowDx/shadowDy/
/// shadowColorValue.
///
/// QR codes are intentionally NOT implemented: a correct pure-Dart QR
/// encoder (Reed-Solomon over GF(256), block interleaving, mask scoring,
/// format/version BCH) is several hundred lines and needs spec test
/// vectors to trust; a subtly wrong matrix prints unscannable codes.
/// Add a vetted package (e.g. `qr_flutter`) and render its matrix as a
/// `type:'qr'` element instead.
library;

import 'dart:math' as math;

import '../models/project.dart';
import 'column_engine.dart' show fontWidthFactor, textWidthEm;

// ---------------------------------------------------------------------------
// Small geometry value objects
// ---------------------------------------------------------------------------

/// Axis-aligned rectangle in page units (A4 = 794x1123 @96dpi).
class PageRect {
  const PageRect(this.x, this.y, this.width, this.height);
  final double x, y, width, height;
  double get right => x + width;
  double get bottom => y + height;
  double get centerX => x + width / 2;
  double get centerY => y + height / 2;
  @override
  String toString() => 'PageRect($x,$y ${width}x$height)';
}

PageRect rectOf(PageElement e) => PageRect(e.x, e.y, e.width, e.height);

/// Bounding box of [elements], or null when empty.
PageRect? boundsOf(Iterable<PageElement> elements) {
  double? l, t, r, b;
  for (final e in elements) {
    l = l == null ? e.x : math.min(l, e.x);
    t = t == null ? e.y : math.min(t, e.y);
    r = r == null ? e.x + e.width : math.max(r, e.x + e.width);
    b = b == null ? e.y + e.height : math.max(b, e.y + e.height);
  }
  if (l == null) return null;
  return PageRect(l, t!, r! - l, b! - t);
}

// ---------------------------------------------------------------------------
// Flags: lock / hide / group membership (extra bag)
// ---------------------------------------------------------------------------

bool isLocked(PageElement e) => e.extra['locked'] == true;
void setLocked(PageElement e, bool v) => e.extra['locked'] = v;
bool isHidden(PageElement e) => e.extra['hidden'] == true;
void setHidden(PageElement e, bool v) =>
    v ? e.extra['hidden'] = true : e.extra.remove('hidden');
String? groupIdOf(PageElement e) => e.extra['groupId']?.toString();

/// Elements the canvas/PDF should draw, back-to-front.
List<PageElement> visibleInLayerOrder(List<PageElement> elements) =>
    sortedByLayer(elements.where((e) => !isHidden(e)).toList());

// ---------------------------------------------------------------------------
// Align & distribute
// ---------------------------------------------------------------------------

enum AlignMode { left, centerH, right, top, middle, bottom }

/// Aligns [elements] to their selection bounding box, or to [relativeTo]
/// (e.g. the page/margin rect) when given — the latter is also how a
/// single element is aligned to the page. Locked elements act as anchors
/// (they count in the bounding box) but are never moved.
/// Returns the ids actually moved.
List<String> alignElements(
  List<PageElement> elements,
  AlignMode mode, {
  PageRect? relativeTo,
}) {
  if (elements.isEmpty) return const [];
  final box = relativeTo ?? boundsOf(elements)!;
  final moved = <String>[];
  for (final e in elements) {
    if (isLocked(e)) continue;
    final oldX = e.x, oldY = e.y;
    switch (mode) {
      case AlignMode.left:
        e.x = box.x;
      case AlignMode.centerH:
        e.x = box.centerX - e.width / 2;
      case AlignMode.right:
        e.x = box.right - e.width;
      case AlignMode.top:
        e.y = box.y;
      case AlignMode.middle:
        e.y = box.centerY - e.height / 2;
      case AlignMode.bottom:
        e.y = box.bottom - e.height;
    }
    if (e.x != oldX || e.y != oldY) moved.add(e.id);
  }
  return moved;
}

enum DistributeAxis { horizontal, vertical }

/// Equalises the gaps between 3+ elements along [axis]. The outermost
/// elements (by position) stay fixed; locked elements are excluded
/// entirely. Returns moved ids; fewer than 3 movable elements = no-op.
List<String> distributeElements(
  List<PageElement> elements,
  DistributeAxis axis,
) {
  final items = elements.where((e) => !isLocked(e)).toList();
  if (items.length < 3) return const [];
  final horiz = axis == DistributeAxis.horizontal;
  double start(PageElement e) => horiz ? e.x : e.y;
  double size(PageElement e) => horiz ? e.width : e.height;
  items.sort((a, b) => start(a).compareTo(start(b)));
  final spanStart = start(items.first);
  final spanEnd = start(items.last) + size(items.last);
  final totalSize = items.fold(0.0, (s, e) => s + size(e));
  final gap = (spanEnd - spanStart - totalSize) / (items.length - 1);
  final moved = <String>[];
  var cursor = spanStart;
  for (final e in items) {
    final old = start(e);
    if (horiz) {
      e.x = cursor;
    } else {
      e.y = cursor;
    }
    if (start(e) != old) moved.add(e.id);
    cursor += size(e) + gap;
  }
  return moved;
}

// ---------------------------------------------------------------------------
// Group / ungroup
// ---------------------------------------------------------------------------

/// Tags 2+ elements with a shared group id and returns it (null if fewer
/// than 2). Elements already in another group are moved to the new one.
String? groupElements(List<PageElement> elements, {String Function()? idGen}) {
  if (elements.length < 2) return null;
  final gid = idGen?.call() ?? newId('group');
  for (final e in elements) {
    e.extra['groupId'] = gid;
  }
  return gid;
}

/// Removes group membership from [elements]; returns how many were grouped.
int ungroupElements(List<PageElement> elements) {
  var n = 0;
  for (final e in elements) {
    if (e.extra.remove('groupId') != null) n++;
  }
  return n;
}

List<PageElement> groupMembers(List<PageElement> all, String groupId) =>
    all.where((e) => groupIdOf(e) == groupId).toList();

/// Selection expansion for the canvas: tapping one member selects the
/// whole group. Returns [selected] plus every group-mate, de-duplicated,
/// in page order.
List<PageElement> expandSelectionToGroups(
  List<PageElement> all,
  Iterable<PageElement> selected,
) {
  final gids = selected.map(groupIdOf).whereType<String>().toSet();
  final ids = selected.map((e) => e.id).toSet();
  return all
      .where((e) => ids.contains(e.id) || gids.contains(groupIdOf(e)))
      .toList();
}

/// Moves every member by the same delta (group drag). Locked members stay.
List<String> moveGroup(List<PageElement> members, double dx, double dy) {
  final moved = <String>[];
  for (final e in members) {
    if (isLocked(e)) continue;
    e.x += dx;
    e.y += dy;
    moved.add(e.id);
  }
  return moved;
}

// ---------------------------------------------------------------------------
// Layers (z-order)
// ---------------------------------------------------------------------------

enum LayerOp { bringForward, sendBackward, toFront, toBack }

/// Back-to-front order. Ties keep list order (stable), matching the
/// designer's existing `sort by zIndex` render.
List<PageElement> sortedByLayer(List<PageElement> elements) {
  final indexed = elements.asMap().entries.toList()
    ..sort((a, b) {
      final z = a.value.zIndex.compareTo(b.value.zIndex);
      return z != 0 ? z : a.key.compareTo(b.key);
    });
  return indexed.map((e) => e.value).toList();
}

/// Rewrites zIndex as 0..n-1 in current layer order (call after imports
/// or duplicate-zIndex templates so layer ops behave predictably).
void normalizeZ(List<PageElement> elements) {
  final sorted = sortedByLayer(elements);
  for (var i = 0; i < sorted.length; i++) {
    sorted[i].zIndex = i;
  }
}

/// Applies a layer operation to the element [id] within [elements]
/// (the full page list). Normalizes z first. Returns false when the
/// element is missing or already at the requested extreme.
bool reorderLayer(List<PageElement> elements, String id, LayerOp op) {
  normalizeZ(elements);
  final sorted = sortedByLayer(elements);
  final i = sorted.indexWhere((e) => e.id == id);
  if (i < 0) return false;
  final target = switch (op) {
    LayerOp.bringForward => i + 1,
    LayerOp.sendBackward => i - 1,
    LayerOp.toFront => sorted.length - 1,
    LayerOp.toBack => 0,
  };
  if (target == i || target < 0 || target >= sorted.length) return false;
  final el = sorted.removeAt(i);
  sorted.insert(target, el);
  for (var j = 0; j < sorted.length; j++) {
    sorted[j].zIndex = j;
  }
  return true;
}

// ---------------------------------------------------------------------------
// Exact numeric position/size: parsing, validation, margin clamp
// ---------------------------------------------------------------------------

/// Page units per physical unit at 96 dpi (page width 794 = A4).
const Map<String, double> _unitScale = {
  'px': 1,
  'pt': 96 / 72,
  'mm': 96 / 25.4,
  'cm': 96 / 2.54,
  'in': 96,
};

/// Parses a typed dimension: `120`, `12.5`, `12,5` (comma decimal),
/// `25mm`, `2.5cm`, `1in`, `72pt`, `120px`. Null when unparseable.
double? parseDimension(String input) {
  var s = input.trim().toLowerCase().replaceAll(',', '.');
  if (s.isEmpty) return null;
  var scale = 1.0;
  for (final u in _unitScale.keys) {
    if (s.endsWith(u)) {
      scale = _unitScale[u]!;
      s = s.substring(0, s.length - u.length).trim();
      break;
    }
  }
  final v = double.tryParse(s);
  return v == null || !v.isFinite ? null : v * scale;
}

class PlacementResult {
  const PlacementResult(this.rect, this.corrections);
  final PageRect rect;

  /// Human-readable fixes applied, e.g. 'width raised to minimum 20'.
  final List<String> corrections;
  bool get wasCorrected => corrections.isNotEmpty;
}

/// Validates/clamps a rect inside the page margins. Size is clamped to
/// [minWidth]/[minHeight] and to the margin box; position is clamped so
/// the whole box stays inside the margins. Pure: input is not mutated.
PlacementResult clampRectToMargins(
  PageRect r, {
  required double pageWidth,
  required double pageHeight,
  double margin = 24,
  double minWidth = 20,
  double minHeight = 12,
}) {
  final fixes = <String>[];
  final maxW = math.max(minWidth, pageWidth - margin * 2);
  final maxH = math.max(minHeight, pageHeight - margin * 2);
  var w = r.width, h = r.height, x = r.x, y = r.y;
  if (!w.isFinite || w < minWidth) {
    fixes.add('width raised to minimum $minWidth');
    w = minWidth;
  } else if (w > maxW) {
    fixes.add('width reduced to fit margins');
    w = maxW;
  }
  if (!h.isFinite || h < minHeight) {
    fixes.add('height raised to minimum $minHeight');
    h = minHeight;
  } else if (h > maxH) {
    fixes.add('height reduced to fit margins');
    h = maxH;
  }
  final cx = x.clamp(margin, math.max(margin, pageWidth - margin - w));
  if (cx != x) fixes.add('x clamped inside margins');
  x = cx.toDouble();
  final cy = y.clamp(margin, math.max(margin, pageHeight - margin - h));
  if (cy != y) fixes.add('y clamped inside margins');
  y = cy.toDouble();
  return PlacementResult(PageRect(x, y, w, h), fixes);
}

/// Applies exact typed values (any may be null = keep current) to [e],
/// clamped to the margins. Returns the corrections made.
PlacementResult applyNumericPlacement(
  PageElement e, {
  double? x,
  double? y,
  double? width,
  double? height,
  required double pageWidth,
  required double pageHeight,
  double margin = 24,
}) {
  final result = clampRectToMargins(
    PageRect(x ?? e.x, y ?? e.y, width ?? e.width, height ?? e.height),
    pageWidth: pageWidth,
    pageHeight: pageHeight,
    margin: margin,
  );
  e
    ..x = result.rect.x
    ..y = result.rect.y
    ..width = result.rect.width
    ..height = result.rect.height;
  return result;
}

// ---------------------------------------------------------------------------
// Copy-style
// ---------------------------------------------------------------------------

/// Style-bearing `extra` keys copied by [extractStyle]. Geometry, text,
/// image path, group/lock/hidden and link/wrap wiring are NOT style.
const List<String> styleExtraKeys = [
  'strokeWidth',
  'strokeColorValue',
  'shadowBlur',
  'shadowDx',
  'shadowDy',
  'shadowColorValue',
  'borderPreset',
  'inset',
  'headingStyle',
  'opacity',
  'gradient',
  'letterSpacing',
];

/// Extracts a portable style map from [e] (deep-copied, JSON-safe).
Map<String, dynamic> extractStyle(PageElement e) => {
  'fontSize': e.fontSize,
  'fontFamily': e.fontFamily,
  'colorValue': e.colorValue,
  'backgroundColorValue': e.backgroundColorValue,
  'alignment': e.alignment,
  'lineHeight': e.lineHeight,
  'fontWeight': e.fontWeight,
  'textDirection': e.textDirection,
  'extra': {
    for (final k in styleExtraKeys)
      if (e.extra.containsKey(k)) k: _deepCopy(e.extra[k]),
  },
};

/// Applies a style from [extractStyle] to [target]. Keys absent from the
/// style are left alone; `backgroundColorValue: null` clears the fill.
/// [keepFontSize] mirrors the designer's preset behaviour for body text.
void applyStyle(
  PageElement target,
  Map<String, dynamic> style, {
  bool keepFontSize = false,
}) {
  double? d(String k) => (style[k] as num?)?.toDouble();
  if (!keepFontSize && d('fontSize') != null) target.fontSize = d('fontSize')!;
  if (style['fontFamily'] != null) {
    target.fontFamily = style['fontFamily'].toString();
  }
  if (style['colorValue'] is num) {
    target.colorValue = (style['colorValue'] as num).toInt();
  }
  if (style.containsKey('backgroundColorValue')) {
    final bg = style['backgroundColorValue'];
    target.backgroundColorValue = bg is num ? bg.toInt() : null;
  }
  if (style['alignment'] != null) {
    target.alignment = style['alignment'].toString();
  }
  if (d('lineHeight') != null) target.lineHeight = d('lineHeight')!;
  if (style['fontWeight'] is num) {
    target.fontWeight = (style['fontWeight'] as num).toInt();
  }
  if (style['textDirection'] != null) {
    target.textDirection = style['textDirection'].toString();
  }
  final extra = style['extra'];
  if (extra is Map) {
    for (final k in styleExtraKeys) {
      if (extra.containsKey(k)) target.extra[k] = _deepCopy(extra[k]);
    }
  }
}

Object? _deepCopy(Object? v) {
  if (v is Map) {
    return v.map((k, val) => MapEntry(k.toString(), _deepCopy(val)));
  }
  if (v is List) return v.map(_deepCopy).toList();
  return v;
}

// ---------------------------------------------------------------------------
// Opacity & shadow value objects
// ---------------------------------------------------------------------------

double opacityOf(PageElement e) =>
    ((e.extra['opacity'] as num?)?.toDouble() ?? 1).clamp(0.0, 1.0);

void setOpacity(PageElement e, double v) {
  final c = v.clamp(0.0, 1.0);
  if (c >= 1) {
    e.extra.remove('opacity');
  } else {
    e.extra['opacity'] = c;
  }
}

/// Shadow stored in the designer's existing extra keys.
class ShadowSpec {
  const ShadowSpec({
    this.blur = 0,
    this.dx = 0,
    this.dy = 0,
    this.colorValue = 0xFF000000,
  });
  final double blur, dx, dy;
  final int colorValue;
  bool get isNone => blur <= 0 && dx == 0 && dy == 0;

  static const none = ShadowSpec();
  static const soft = ShadowSpec(blur: 8, dx: 2, dy: 3, colorValue: 0x66000000);
  static const hard = ShadowSpec(blur: 0, dx: 4, dy: 4, colorValue: 0xFF616161);
  static const presets = <String, ShadowSpec>{
    'none': none,
    'soft': soft,
    'hard': hard,
  };

  factory ShadowSpec.fromElement(PageElement e) => ShadowSpec(
    blur: (e.extra['shadowBlur'] as num?)?.toDouble() ?? 0,
    dx: (e.extra['shadowDx'] as num?)?.toDouble() ?? 0,
    dy: (e.extra['shadowDy'] as num?)?.toDouble() ?? 0,
    colorValue: (e.extra['shadowColorValue'] as num?)?.toInt() ?? 0xFF000000,
  );

  void applyTo(PageElement e) {
    e.extra['shadowBlur'] = blur;
    e.extra['shadowDx'] = dx;
    e.extra['shadowDy'] = dy;
    e.extra['shadowColorValue'] = colorValue;
  }

  @override
  bool operator ==(Object other) =>
      other is ShadowSpec &&
      blur == other.blur &&
      dx == other.dx &&
      dy == other.dy &&
      colorValue == other.colorValue;
  @override
  int get hashCode => Object.hash(blur, dx, dy, colorValue);
}

// ---------------------------------------------------------------------------
// Shapes library (data only; coordinator renders type:'shape')
// ---------------------------------------------------------------------------

enum ShapeKind { rectangle, circle, star, arrow, ribbon, line }

/// A shape definition. [points] are normalised polygon vertices (0..1)
/// for star/arrow/ribbon; rectangle/circle/line need no points
/// ([isEllipse] / [isLine] tell the renderer what to draw).
class ShapeDef {
  const ShapeDef({
    required this.kind,
    required this.label,
    required this.defaultWidth,
    required this.defaultHeight,
    this.points = const [],
    this.isEllipse = false,
    this.isLine = false,
  });
  final ShapeKind kind;
  final String label;
  final double defaultWidth, defaultHeight;
  final List<(double, double)> points;
  final bool isEllipse, isLine;
}

List<(double, double)> _starPoints({int spikes = 5}) {
  final pts = <(double, double)>[];
  for (var i = 0; i < spikes * 2; i++) {
    final r = i.isEven ? 0.5 : 0.21;
    final a = -math.pi / 2 + i * math.pi / spikes;
    pts.add((0.5 + r * math.cos(a), 0.5 + r * math.sin(a)));
  }
  return pts;
}

final List<ShapeDef> shapesLibrary = [
  const ShapeDef(
    kind: ShapeKind.rectangle,
    label: 'Rectangle',
    defaultWidth: 220,
    defaultHeight: 140,
  ),
  const ShapeDef(
    kind: ShapeKind.circle,
    label: 'Circle',
    defaultWidth: 160,
    defaultHeight: 160,
    isEllipse: true,
  ),
  ShapeDef(
    kind: ShapeKind.star,
    label: 'Star',
    defaultWidth: 160,
    defaultHeight: 160,
    points: _starPoints(),
  ),
  const ShapeDef(
    kind: ShapeKind.arrow,
    label: 'Arrow',
    defaultWidth: 260,
    defaultHeight: 110,
    points: [
      (0, 0.3),
      (0.62, 0.3),
      (0.62, 0),
      (1, 0.5),
      (0.62, 1),
      (0.62, 0.7),
      (0, 0.7),
    ],
  ),
  const ShapeDef(
    kind: ShapeKind.ribbon,
    label: 'Ribbon',
    defaultWidth: 320,
    defaultHeight: 90,
    points: [
      (0, 0.18),
      (0.08, 0.5),
      (0, 0.82),
      (0.14, 0.82),
      (0.14, 1),
      (0.22, 0.82),
      (0.78, 0.82),
      (0.86, 1),
      (0.86, 0.82),
      (1, 0.82),
      (0.92, 0.5),
      (1, 0.18),
      (0.86, 0.18),
      (0.86, 0),
      (0.78, 0.18),
      (0.22, 0.18),
      (0.14, 0),
      (0.14, 0.18),
    ],
  ),
  const ShapeDef(
    kind: ShapeKind.line,
    label: 'Line',
    defaultWidth: 320,
    defaultHeight: 4,
    isLine: true,
  ),
];

ShapeDef shapeDefOf(ShapeKind kind) =>
    shapesLibrary.firstWhere((s) => s.kind == kind);

/// Creates a `type:'shape'` element. Fill = backgroundColorValue,
/// stroke = colorValue + extra['strokeWidth']. The renderer draws
/// [ShapeDef.points] scaled into the box (or ellipse/rect/line).
PageElement makeShapeElement(
  ShapeDef def, {
  required double x,
  required double y,
  int fillColorValue = 0xFF14532D,
  int strokeColorValue = 0xFF000000,
  double strokeWidth = 0,
  String text = '',
}) => PageElement(
  id: newId('shape'),
  type: 'shape',
  text: text,
  x: x,
  y: y,
  width: def.defaultWidth,
  height: def.defaultHeight,
  alignment: 'center',
  colorValue: strokeColorValue,
  backgroundColorValue: fillColorValue,
  extra: {'shapeKind': def.kind.name, 'strokeWidth': strokeWidth},
);

ShapeKind? shapeKindOf(PageElement e) {
  final name = e.extra['shapeKind']?.toString();
  for (final k in ShapeKind.values) {
    if (k.name == name) return k;
  }
  return null;
}

// ---------------------------------------------------------------------------
// Gradient fills (data only)
// ---------------------------------------------------------------------------

/// Linear gradient: ARGB [colors] at [stops] (0..1, same length),
/// direction [angleDeg] (0 = left→right, 90 = top→bottom).
class GradientDef {
  const GradientDef({
    required this.name,
    required this.colors,
    required this.stops,
    this.angleDeg = 90,
  }); // invariant: colors.length == stops.length >= 2 (checked in gradientOf)
  final String name;
  final List<int> colors;
  final List<double> stops;
  final double angleDeg;

  /// Unit direction vector for the renderer (begin = centre - d/2).
  (double, double) get direction {
    final a = angleDeg * math.pi / 180;
    return (math.cos(a), math.sin(a));
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'colors': colors,
    'stops': stops,
    'angleDeg': angleDeg,
  };

  factory GradientDef.fromJson(Map<String, dynamic> j) => GradientDef(
    name: j['name']?.toString() ?? 'gradient',
    colors: (j['colors'] as List? ?? const [])
        .whereType<num>()
        .map((c) => c.toInt())
        .toList(),
    stops: (j['stops'] as List? ?? const [])
        .whereType<num>()
        .map((s) => s.toDouble().clamp(0.0, 1.0))
        .toList(),
    angleDeg: (j['angleDeg'] as num?)?.toDouble() ?? 90,
  );
}

const List<GradientDef> gradientPresets = [
  GradientDef(
    name: 'Nigraan Green',
    colors: [0xFF1B7A43, 0xFF14532D],
    stops: [0, 1],
  ),
  GradientDef(
    name: 'Breaking Red',
    colors: [0xFFE53935, 0xFFB71C1C],
    stops: [0, 1],
  ),
  GradientDef(
    name: 'Gold',
    colors: [0xFFFFD54F, 0xFFF9A825, 0xFFFFECB3],
    stops: [0, 0.55, 1],
    angleDeg: 45,
  ),
  GradientDef(name: 'Ink', colors: [0xFF424242, 0xFF111111], stops: [0, 1]),
  GradientDef(
    name: 'Sky',
    colors: [0xFF42A5F5, 0xFF1565C0],
    stops: [0, 1],
    angleDeg: 45,
  ),
];

void applyGradient(PageElement e, GradientDef? def) {
  if (def == null) {
    e.extra.remove('gradient');
  } else {
    e.extra['gradient'] = def.toJson();
  }
}

GradientDef? gradientOf(PageElement e) {
  final g = e.extra['gradient'];
  if (g is! Map) return null;
  final def = GradientDef.fromJson(Map<String, dynamic>.from(g));
  return def.colors.length >= 2 && def.colors.length == def.stops.length
      ? def
      : null;
}

// ---------------------------------------------------------------------------
// Preflight checker + Auto Fix engine
// ---------------------------------------------------------------------------

/// Safe print margin in page units. Templates legitimately place
/// headlines at 16 units, so the old 24-unit check produced false
/// warnings on correctly designed pages.
const double preflightSafeMargin = 16;

/// Smallest body size the app itself allows for dense newspaper
/// columns. Font sizes are page units in this app, not physical pt,
/// so warning below 8 (the old check) flagged intended dense text.
const double preflightMinFontSize = 6;

enum PreflightSeverity { error, warning, info }

enum PreflightCode {
  textOverflow,
  lowResPhoto,
  missingPhoto,
  emptyBox,
  outsideMargin,
  outsidePage,
  tinyFont,
  hiddenElement,
}

class PreflightIssue {
  const PreflightIssue(
    this.code,
    this.severity,
    this.elementId,
    this.message, {
    this.title = '',
    this.titleUrdu = '',
    this.messageUrdu = '',
    this.elementLabel = '',
    this.elementLabelUrdu = '',
  });
  final PreflightCode code;
  final PreflightSeverity severity;

  /// Internal only — never show this technical id to the user.
  final String elementId;
  final String message;
  final String title;
  final String titleUrdu;
  final String messageUrdu;
  final String elementLabel;
  final String elementLabelUrdu;

  String displayTitle(bool urdu) => urdu && titleUrdu.isNotEmpty
      ? titleUrdu
      : (title.isEmpty ? message : title);
  String displayMessage(bool urdu) =>
      urdu && messageUrdu.isNotEmpty ? messageUrdu : message;
  String displayElement(bool urdu) =>
      urdu && elementLabelUrdu.isNotEmpty ? elementLabelUrdu : elementLabel;

  @override
  String toString() => '[${severity.name}] ${code.name}: $message';
}

String _elementLabel(PageElement e, {required bool urdu}) {
  final kind = switch (e.type) {
    'headline' => urdu ? 'ہیڈ لائن' : 'Headline',
    'image' => urdu ? 'فوٹو باکس' : 'Photo box',
    'banner' => urdu ? 'بینر' : 'Banner',
    'masthead' => urdu ? 'پیشانی' : 'Masthead',
    'line' => urdu ? 'لائن' : 'Line',
    'shape' => urdu ? 'شکل' : 'Shape',
    'table' => urdu ? 'ٹیبل' : 'Table',
    _ => urdu ? 'خبر کا متن' : 'News text',
  };
  final text = e.text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text.isEmpty || e.type == 'image') return kind;
  final runes = text.runes.toList();
  final snippet = String.fromCharCodes(runes.take(28));
  return '$kind: $snippet${runes.length > 28 ? '…' : ''}';
}

({String title, String titleUrdu}) _issueTitle(PreflightCode code) =>
    switch (code) {
      PreflightCode.textOverflow => (
        title: 'Text does not fit in its box',
        titleUrdu: 'متن باکس میں پورا نہیں آ رہا',
      ),
      PreflightCode.lowResPhoto => (
        title: 'Photo quality is low for print',
        titleUrdu: 'چھپائی کے لیے فوٹو کی کوالٹی کم ہے',
      ),
      PreflightCode.missingPhoto => (
        title: 'Photo box is empty',
        titleUrdu: 'فوٹو باکس خالی ہے',
      ),
      PreflightCode.emptyBox => (
        title: 'Box is empty',
        titleUrdu: 'باکس خالی ہے',
      ),
      PreflightCode.outsideMargin => (
        title: 'Box is too close to the page edge',
        titleUrdu: 'باکس صفحے کے کنارے کے بہت قریب ہے',
      ),
      PreflightCode.outsidePage => (
        title: 'Box goes outside the page',
        titleUrdu: 'باکس صفحے سے باہر جا رہا ہے',
      ),
      PreflightCode.tinyFont => (
        title: 'Font is too small to read',
        titleUrdu: 'فونٹ پڑھنے کے لیے بہت چھوٹا ہے',
      ),
      PreflightCode.hiddenElement => (
        title: 'Hidden item will not print',
        titleUrdu: 'چھپا ہوا آئٹم نہیں چھپے گا',
      ),
    };

/// Lines [text] needs in [e]'s box, using the same per-letter Urdu
/// width estimate as the column engine (diacritics/joiners are
/// zero-width), instead of the old flat chars-per-line guess that
/// flagged fitting Urdu text as overflowing.
int _linesNeeded(PageElement e, {double? fontSize, double? width}) {
  final size = fontSize ?? e.fontSize;
  if (size <= 0) return 1 << 30;
  final inset = ((e.extra['inset'] as num?)?.toDouble() ?? 4).clamp(0, 40);
  final usableEm =
      math.max(10.0, (width ?? e.width) - inset * 2) /
      size *
      0.98 /
      fontWidthFactor(e.fontFamily, fontWeight: e.fontWeight);
  var lines = 0;
  for (final paragraph in e.text.trim().split('\n')) {
    final words = paragraph.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    var lineEm = 0.0;
    var paraLines = 1;
    for (final word in words) {
      final wordEm = textWidthEm(word);
      if (wordEm > usableEm) {
        if (lineEm > 0) paraLines++;
        paraLines += (wordEm / usableEm).ceil() - 1;
        lineEm = wordEm % usableEm;
        continue;
      }
      final add = lineEm == 0 ? wordEm : wordEm + 0.28;
      if (lineEm + add > usableEm) {
        paraLines++;
        lineEm = wordEm;
      } else {
        lineEm += add;
      }
    }
    lines += paraLines;
  }
  return math.max(1, lines);
}

double _neededTextHeight(PageElement e, {double? fontSize}) {
  final size = fontSize ?? e.fontSize;
  final inset = ((e.extra['inset'] as num?)?.toDouble() ?? 4).clamp(0, 40);
  return _linesNeeded(e, fontSize: size) * size * math.max(1.0, e.lineHeight) +
      inset * 2;
}

bool _textFits(PageElement e) => _neededTextHeight(e) <= e.height + 0.5;

/// Rough character capacity of a text box (kept for compatibility).
int estimateTextCapacity(PageElement e) {
  if (e.fontSize <= 0) return 0;
  final lines = math.max(
    1,
    (e.height / (e.fontSize * math.max(1.0, e.lineHeight))).floor(),
  );
  final usableEm = math.max(0.0, e.width - 8) / e.fontSize;
  return (usableEm / 0.42).floor() * lines;
}

bool _isFurniture(PageElement e) =>
    e.extra['master'] == true ||
    e.type == 'masthead' ||
    e.type == 'banner' ||
    e.type == 'line';

/// Checks a page before print/export. [imagePixelSizes] maps element
/// id → (pixelWidth, pixelHeight); without it the DPI check is
/// skipped. Linked columns, wrap-around text and auto-fit headlines
/// are not overflow-checked: their text is flowed/scaled by the
/// renderer, so the old check only produced false warnings there.
List<PreflightIssue> preflightPage(
  NewspaperPage page, {
  double margin = preflightSafeMargin,
  double minDpi = 150,
  Map<String, (int, int)> imagePixelSizes = const {},
  int Function(PageElement)? capacityOf,
}) {
  final issues = <PreflightIssue>[];
  void add(
    PreflightCode c,
    PreflightSeverity s,
    PageElement e,
    String m,
    String mUrdu,
  ) {
    final t = _issueTitle(c);
    issues.add(
      PreflightIssue(
        c,
        s,
        e.id,
        m,
        title: t.title,
        titleUrdu: t.titleUrdu,
        messageUrdu: mUrdu,
        elementLabel: _elementLabel(e, urdu: false),
        elementLabelUrdu: _elementLabel(e, urdu: true),
      ),
    );
  }

  for (final e in page.elements) {
    if (isHidden(e)) {
      add(
        PreflightCode.hiddenElement,
        PreflightSeverity.info,
        e,
        'This item is hidden, so it will not print.',
        'یہ آئٹم چھپا ہوا ہے، اس لیے نہیں چھپے گا۔',
      );
      continue;
    }
    final bleed = e.extra['bleed'] == true;
    const tol = 0.5;
    if (!bleed &&
        (e.x < -tol ||
            e.y < -tol ||
            e.x + e.width > page.width + tol ||
            e.y + e.height > page.height + tol)) {
      add(
        PreflightCode.outsidePage,
        PreflightSeverity.error,
        e,
        'Move this box fully inside the page, or use Auto Fix.',
        'اس باکس کو صفحے کے اندر لائیں، یا آٹو فکس استعمال کریں۔',
      );
    } else if (!bleed &&
        !_isFurniture(e) &&
        (e.x < margin - tol ||
            e.y < margin - tol ||
            e.x + e.width > page.width - margin + tol ||
            e.y + e.height > page.height - margin + tol)) {
      add(
        PreflightCode.outsideMargin,
        PreflightSeverity.warning,
        e,
        'Keep a small safe gap from the page edge, or use Auto Fix.',
        'صفحے کے کنارے سے تھوڑا فاصلہ رکھیں، یا آٹو فکس استعمال کریں۔',
      );
    }

    switch (e.type) {
      case 'image':
        if ((e.imagePath ?? '').isEmpty) {
          add(
            PreflightCode.missingPhoto,
            PreflightSeverity.error,
            e,
            'Add a photo here, or Auto Fix will remove the empty box.',
            'یہاں فوٹو لگائیں، ورنہ آٹو فکس خالی باکس ہٹا دے گا۔',
          );
        } else {
          final px = imagePixelSizes[e.id];
          if (px != null && e.width > 0) {
            final dpi = px.$1 / (e.width / 96);
            if (dpi < minDpi) {
              add(
                PreflightCode.lowResPhoto,
                PreflightSeverity.warning,
                e,
                'Use a clearer photo or make this photo smaller.',
                'صاف فوٹو لگائیں یا اس فوٹو کو چھوٹا کریں۔',
              );
            }
          }
        }
      case 'text' || 'headline' || 'banner':
        final linked = e.extra['linkGroup'] != null;
        if (e.text.trim().isEmpty && !linked && e.extra['master'] != true) {
          add(
            PreflightCode.emptyBox,
            PreflightSeverity.warning,
            e,
            'Write something here, or Auto Fix will remove the empty box.',
            'یہاں کچھ لکھیں، ورنہ آٹو فکس خالی باکس ہٹا دے گا۔',
          );
        } else if (e.type != 'banner' &&
            !linked &&
            e.extra['wrapPartnerId'] == null &&
            e.extra['autoFit'] != true) {
          final flagged = e.extra['overflow'] == true;
          final fits = capacityOf != null
              ? e.text.length <= capacityOf(e)
              : _textFits(e);
          if (flagged && fits) {
            // Stale flag from an older layout; text fits now.
            e.extra.remove('overflow');
          } else if (!fits) {
            add(
              PreflightCode.textOverflow,
              PreflightSeverity.error,
              e,
              'Make the box bigger or the font smaller. '
                  'Auto Fix can do this without deleting any news.',
              'باکس بڑا یا فونٹ چھوٹا کریں۔ آٹو فکس خبر حذف کیے بغیر '
                  'یہ خود ٹھیک کر سکتا ہے۔',
            );
          }
        }
        if (e.text.trim().isNotEmpty && e.fontSize < preflightMinFontSize) {
          add(
            PreflightCode.tinyFont,
            PreflightSeverity.warning,
            e,
            'Increase the font size so it can be read in print.',
            'فونٹ بڑا کریں تاکہ چھپائی میں پڑھا جا سکے۔',
          );
        }
    }
  }
  issues.sort((a, b) => a.severity.index.compareTo(b.severity.index));
  return issues;
}

/// What one Auto Fix run changed. Counts only; no news text is ever
/// deleted, shortened or rewritten by Auto Fix.
class AutoFixResult {
  int emptyBoxesRemoved = 0;
  int boxesMovedInside = 0;
  int fontsFixed = 0;
  int textFitted = 0;

  int get total =>
      emptyBoxesRemoved + boxesMovedInside + fontsFixed + textFitted;
  bool get changed => total > 0;

  void add(AutoFixResult other) {
    emptyBoxesRemoved += other.emptyBoxesRemoved;
    boxesMovedInside += other.boxesMovedInside;
    fontsFixed += other.fontsFixed;
    textFitted += other.textFitted;
  }
}

/// Fixes the small, safe preflight problems on [page] in place:
/// removes truly empty photo/text boxes, moves boxes inside the safe
/// margin, raises too-small fonts to the minimum, and fits
/// overflowing text by growing the box (when space allows) and/or
/// reducing the font down to the minimum. News text itself is never
/// touched. Locked, hidden, bleed and master/masthead furniture is
/// left alone. Idempotent: a second run changes nothing.
AutoFixResult autoFixPage(
  NewspaperPage page, {
  double margin = preflightSafeMargin,
}) {
  final result = AutoFixResult();

  // 1) Truly empty boxes (no photo + no caption, or no text at all).
  final before = page.elements.length;
  page.elements.removeWhere((e) {
    if (isHidden(e) || isLocked(e) || e.extra['master'] == true) return false;
    if (e.type == 'image') {
      return (e.imagePath ?? '').isEmpty && e.text.trim().isEmpty;
    }
    if ((e.type == 'text' || e.type == 'headline' || e.type == 'banner') &&
        e.extra['linkGroup'] == null) {
      return e.text.trim().isEmpty;
    }
    return false;
  });
  result.emptyBoxesRemoved = before - page.elements.length;

  for (final e in page.elements) {
    if (isHidden(e) || isLocked(e) || e.extra['bleed'] == true) continue;

    // 2) Inside the safe margin (furniture hugs the edge by design,
    //    but still keep it on the page).
    final m = _isFurniture(e) ? 0.0 : margin;
    final maxW = math.max(10.0, page.width - m * 2);
    final maxH = math.max(10.0, page.height - m * 2);
    final oldX = e.x, oldY = e.y, oldW = e.width, oldH = e.height;
    if (e.width > maxW) e.width = maxW;
    if (e.height > maxH) e.height = maxH;
    e.x = e.x.clamp(m, math.max(m, page.width - m - e.width));
    e.y = e.y.clamp(m, math.max(m, page.height - m - e.height));
    if (e.x != oldX || e.y != oldY || e.width != oldW || e.height != oldH) {
      result.boxesMovedInside++;
    }

    // 3) Font minimum.
    if ((e.type == 'text' || e.type == 'headline' || e.type == 'banner') &&
        e.text.trim().isNotEmpty &&
        e.fontSize < preflightMinFontSize) {
      e.fontSize = preflightMinFontSize;
      result.fontsFixed++;
    }

    // 4) Fit overflowing text without touching the words.
    if ((e.type == 'text' || e.type == 'headline') &&
        e.text.trim().isNotEmpty &&
        e.extra['linkGroup'] == null &&
        e.extra['wrapPartnerId'] == null &&
        e.extra['autoFit'] != true &&
        !_textFits(e)) {
      final minSize = e.type == 'headline' ? 12.0 : preflightMinFontSize;
      final availableH = math.max(e.height, page.height - margin - e.y);
      var fitted = false;
      // Grow the box first if the needed height fits on the page.
      final needed = _neededTextHeight(e);
      if (needed <= availableH + 0.5) {
        e.height = needed;
        fitted = true;
      } else {
        // Otherwise shrink the font step by step (never below the
        // readable minimum), growing the box as far as space allows.
        var size = e.fontSize;
        while (size > minSize) {
          size = math.max(minSize, size - 0.5);
          if (_neededTextHeight(e, fontSize: size) <= availableH + 0.5) {
            e.fontSize = size;
            e.height = math.max(e.height, _neededTextHeight(e));
            fitted = true;
            break;
          }
        }
        if (!fitted && e.fontSize > minSize) {
          // Best effort: smallest readable font + tallest box that
          // fits. Remaining overflow stays reported honestly.
          e.fontSize = minSize;
          e.height = availableH;
        }
      }
      if (_textFits(e)) {
        e.extra.remove('overflow');
        result.textFitted++;
      }
    } else if (e.extra['overflow'] == true && _textFits(e)) {
      e.extra.remove('overflow');
    }
  }
  return result;
}

/// Auto Fix for every page of [project]. Used by the background
/// engine (on load/save) and the manual Auto Fix button alike.
AutoFixResult autoFixProject(NewspaperProject project) {
  final total = AutoFixResult();
  for (final page in project.pages) {
    total.add(autoFixPage(page));
  }
  return total;
}

// ---------------------------------------------------------------------------
// Master page elements (peshani / date line / page number)
// ---------------------------------------------------------------------------

/// Standard furniture for every page: peshani (masthead name + tagline),
/// date/edition line under it, rule, and a footer with page number.
/// All carry `extra['master']=true` + `extra['kind']` so [applyMaster]
/// can refresh them without touching story content. Placeholders use
/// `{date}` / `{page}` when the caller has no values yet — the exporter
/// substitutes real values at print time.
List<PageElement> masterPageElements({
  required double pageWidth,
  required double pageHeight,
  String newspaperName = 'روزنامہ نگراں',
  String tagline = 'عوام کی آواز',
  String dateText = '{date}',
  int? pageNumber,
  double margin = 24,
  int brandColorValue = 0xFF14532D,
}) {
  final contentW = pageWidth - margin * 2;
  final mastH = pageHeight * 0.075;
  PageElement el(
    String type,
    String kind,
    String text,
    double x,
    double y,
    double w,
    double h, {
    double fontSize = 18,
    int fontWeight = 400,
    String alignment = 'center',
    int colorValue = 0xFF000000,
    int? backgroundColorValue,
  }) => PageElement(
    id: newId('master'),
    type: type,
    text: text,
    x: x,
    y: y,
    width: w,
    height: h,
    fontSize: fontSize,
    fontWeight: fontWeight,
    alignment: alignment,
    colorValue: colorValue,
    backgroundColorValue: backgroundColorValue,
    extra: {'master': true, 'kind': kind},
  );

  return [
    el(
      'masthead',
      'peshani',
      newspaperName,
      margin,
      margin * 0.75,
      contentW,
      mastH,
      fontSize: pageWidth * 0.07,
      fontWeight: 800,
      colorValue: 0xFFFFFFFF,
      backgroundColorValue: brandColorValue,
    ),
    el(
      'banner',
      'tagline',
      tagline,
      margin,
      margin * 0.75 + mastH,
      contentW,
      26,
      fontSize: 17,
      fontWeight: 700,
    ),
    el(
      'text',
      'date-line',
      dateText,
      margin,
      margin * 0.75 + mastH + 28,
      contentW,
      22,
      fontSize: 14,
      alignment: 'right',
    ),
    el(
      'line',
      'master-rule',
      '',
      margin,
      margin * 0.75 + mastH + 52,
      contentW,
      3,
      colorValue: 0xFF111111,
    ),
    el(
      'line',
      'footer-rule',
      '',
      margin,
      pageHeight - margin - 34,
      contentW,
      2,
      colorValue: 0xFF111111,
    ),
    el(
      'text',
      'page-number',
      pageNumber == null ? 'صفحہ {page}' : 'صفحہ $pageNumber',
      margin,
      pageHeight - margin - 30,
      contentW,
      24,
      fontSize: 15,
      fontWeight: 700,
    ),
  ];
}

/// Replaces the page's master furniture with fresh [masterPageElements]
/// (story elements untouched), keeping masters behind everything else.
/// Returns the new master elements.
List<PageElement> applyMaster(
  NewspaperPage page, {
  String newspaperName = 'روزنامہ نگراں',
  String tagline = 'عوام کی آواز',
  String dateText = '{date}',
  double margin = 24,
  int brandColorValue = 0xFF14532D,
}) {
  page.elements.removeWhere((e) => e.extra['master'] == true);
  final masters = masterPageElements(
    pageWidth: page.width,
    pageHeight: page.height,
    newspaperName: newspaperName,
    tagline: tagline,
    dateText: dateText,
    pageNumber: page.pageNumber,
    margin: margin,
    brandColorValue: brandColorValue,
  );
  final minZ = page.elements.isEmpty
      ? 0
      : page.elements.map((e) => e.zIndex).reduce(math.min);
  for (var i = 0; i < masters.length; i++) {
    masters[i].zIndex = minZ - masters.length + i;
  }
  page.elements.insertAll(0, masters);
  return masters;
}

// ---------------------------------------------------------------------------
// Bleed & crop marks geometry
// ---------------------------------------------------------------------------

class LineSeg {
  const LineSeg(this.x1, this.y1, this.x2, this.y2);
  final double x1, y1, x2, y2;
  @override
  String toString() => 'LineSeg($x1,$y1 → $x2,$y2)';
}

class CropMarksGeometry {
  const CropMarksGeometry({
    required this.trimRect,
    required this.bleedRect,
    required this.marks,
    required this.bleed,
  });

  /// Final cut size (the page itself), origin at (0,0).
  final PageRect trimRect;

  /// Trim expanded by [bleed] on every side (negative origin).
  final PageRect bleedRect;

  /// 8 crop-mark segments, offset from the trim corners by the gap.
  final List<LineSeg> marks;
  final double bleed;
}

/// Geometry for print output. Default bleed 11.34 units = 3mm @96dpi.
/// Marks sit outside the bleed area: they start [gap] beyond the trim
/// edge and run [markLength] outward, so the press sheet must be at
/// least trim + 2×(gap+markLength) for marks to be visible.
CropMarksGeometry cropMarksGeometry({
  required double pageWidth,
  required double pageHeight,
  double bleed = 11.34,
  double markLength = 18,
  double gap = 14,
}) {
  final marks = <LineSeg>[];
  for (final cx in [0.0, pageWidth]) {
    for (final cy in [0.0, pageHeight]) {
      final sx = cx == 0 ? -1.0 : 1.0;
      final sy = cy == 0 ? -1.0 : 1.0;
      // Horizontal mark, aligned with the trim's top/bottom edge.
      marks.add(LineSeg(cx + sx * gap, cy, cx + sx * (gap + markLength), cy));
      // Vertical mark, aligned with the trim's left/right edge.
      marks.add(LineSeg(cx, cy + sy * gap, cx, cy + sy * (gap + markLength)));
    }
  }
  return CropMarksGeometry(
    trimRect: PageRect(0, 0, pageWidth, pageHeight),
    bleedRect: PageRect(
      -bleed,
      -bleed,
      pageWidth + bleed * 2,
      pageHeight + bleed * 2,
    ),
    marks: marks,
    bleed: bleed,
  );
}

/// True when [e] reaches into the bleed area on at least one edge it
/// touches — i.e. a full-bleed photo/banner actually bleeds instead of
/// leaving a white sliver after trimming.
bool elementBleeds(PageElement e, double pageWidth, double pageHeight) {
  const eps = 0.5;
  return e.x <= eps ||
      e.y <= eps ||
      e.x + e.width >= pageWidth - eps ||
      e.y + e.height >= pageHeight - eps;
}
