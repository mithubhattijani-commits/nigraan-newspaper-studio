import 'dart:math' as math;

import '../models/project.dart';

/// One-tap newspaper layout tools (InPage-style, original implementation):
/// text runaround/wrap around a photo, linked columns with baqia flow,
/// photo shapes, border presets and ready table templates.
///
/// Everything is stored in [PageElement.extra] so old projects keep
/// working and the designer and PDF export render identically:
/// - wrap: `wrap` (bool), `wrapPartnerId`, `wrapOffset` (page units)
/// - linked: `linkGroup`, `linkOrder`; full text lives on order 0
/// - shape: `shape` = rect | rounded | oval
/// - border: `borderPreset` index into [borderPresets], `inset`
class WrapSegment {
  const WrapSegment(this.x, this.y, this.width, this.height, this.text);
  final double x, y, width, height; // relative to the text element
  final String text;
}

class BorderPreset {
  const BorderPreset(
    this.name,
    this.width,
    this.colorValue, {
    this.isDouble = false,
  });
  final String name;
  final double width; // page units, 0 = no border
  final int colorValue;
  final bool isDouble;
}

const borderPresets = <BorderPreset>[
  BorderPreset('No border', 0, 0xFF000000),
  BorderPreset('Thin black', 1.5, 0xFF111111),
  BorderPreset('Thick black', 5, 0xFF111111),
  BorderPreset('Double', 4, 0xFF111111, isDouble: true),
  BorderPreset('Green', 4, 0xFF14532D),
  BorderPreset('Red', 4, 0xFFB71C1C),
  BorderPreset('Yellow highlight', 6, 0xFFF9A825),
];

BorderPreset borderPresetOf(PageElement e) {
  final i = (e.extra['borderPreset'] as num?)?.toInt() ?? 0;
  return borderPresets[i.clamp(0, borderPresets.length - 1)];
}

String shapeOf(PageElement e) {
  final s = e.extra['shape']?.toString();
  return (s == 'rounded' || s == 'oval') ? s! : 'rect';
}

String nextShape(String s) => switch (s) {
  'rect' => 'rounded',
  'rounded' => 'oval',
  _ => 'rect',
};

double insetOf(PageElement e) =>
    ((e.extra['inset'] as num?)?.toDouble() ?? 4).clamp(0, 40);

/// Rough character capacity of a text box. Nastaliq averages about
/// 0.48em per character; used only to flow text between boxes, the
/// renderer still clips to the real box.
int capacityChars(
  double width,
  double height,
  double fontSize,
  double lineHeight,
) {
  if (width <= 0 || height <= 0 || fontSize <= 0) return 0;
  final charsPerLine = math.max(1, (width / (fontSize * 0.48)).floor());
  final lines = math.max(
    0,
    (height / (fontSize * math.max(1.0, lineHeight))).floor(),
  );
  return charsPerLine * lines;
}

int elementCapacity(PageElement e) =>
    capacityChars(e.width, e.height, e.fontSize, e.lineHeight);

/// Splits [text] word-by-word into [capacities] slices.
/// Returns the slices and whatever did not fit (baqia overflow).
({List<String> slices, String overflow}) splitByCapacities(
  String text,
  List<int> capacities,
) {
  final words = text
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  final slices = <String>[];
  var wi = 0;
  for (final cap in capacities) {
    if (cap <= 0 || wi >= words.length) {
      slices.add('');
      continue;
    }
    final buf = StringBuffer();
    while (wi < words.length) {
      final word = words[wi];
      final add = buf.isEmpty ? word.length : word.length + 1;
      if (buf.length + add > cap && buf.isNotEmpty) break;
      if (buf.isNotEmpty) buf.write(' ');
      if (word.length > cap && buf.isEmpty) {
        // Single very long word: hard-split so flow never stalls.
        buf.write(word.substring(0, cap));
        words[wi] = word.substring(cap);
        break;
      }
      buf.write(word);
      wi++;
    }
    slices.add(buf.toString());
  }
  return (slices: slices, overflow: words.sublist(wi).join(' '));
}

/// All elements of [e]'s link group across the project, in flow order.
List<PageElement> linkedGroup(NewspaperProject project, PageElement e) {
  final group = e.extra['linkGroup']?.toString();
  if (group == null || group.isEmpty) return [e];
  final all =
      <PageElement>[
        for (final page in project.pages)
          for (final el in page.elements)
            if (el.extra['linkGroup']?.toString() == group) el,
      ]..sort(
        (a, b) => ((a.extra['linkOrder'] as num?)?.toInt() ?? 0).compareTo(
          (b.extra['linkOrder'] as num?)?.toInt() ?? 0,
        ),
      );
  return all.isEmpty ? [e] : all;
}

/// Text actually shown inside [e]: for linked columns this is [e]'s
/// slice of the source text (order 0), so editing the source or
/// resizing any column reflows the whole story, baqia included.
String displayText(NewspaperProject project, PageElement e) {
  if (e.extra['linkGroup'] == null) return e.text;
  final group = linkedGroup(project, e);
  final index = group.indexWhere((el) => el.id == e.id);
  if (index < 0) return e.text;
  final result = splitByCapacities(
    group.first.text,
    group.map(elementCapacity).toList(),
  );
  return index < result.slices.length ? result.slices[index] : '';
}

/// True when linked text still overflows the last box (needs baqia).
bool linkedOverflow(NewspaperProject project, PageElement e) {
  if (e.extra['linkGroup'] == null) return false;
  final group = linkedGroup(project, e);
  if (group.last.id != e.id) return false;
  return splitByCapacities(
    group.first.text,
    group.map(elementCapacity).toList(),
  ).overflow.isNotEmpty;
}

/// Runaround segments: [text] flowed around [photo] (expanded by
/// [offset]) inside the text element's box. Bands above and below the
/// photo use the full width; beside the photo the text narrows to the
/// free side. Moving/resizing the photo changes the segments, which
/// is exactly the InPage runaround behaviour.
List<WrapSegment> wrapSegments({
  required PageElement textElement,
  required PageElement photo,
  required String text,
  required double offset,
}) {
  final tw = textElement.width;
  final th = textElement.height;
  // Photo rect relative to the text box, expanded by the offset.
  final px = photo.x - textElement.x - offset;
  final py = photo.y - textElement.y - offset;
  final pw = photo.width + offset * 2;
  final ph = photo.height + offset * 2;
  final overlapX = px < tw && px + pw > 0;
  final overlapY = py < th && py + ph > 0;
  if (!overlapX || !overlapY) {
    return [WrapSegment(0, 0, tw, th, text)];
  }
  final topH = py.clamp(0.0, th);
  final midY = math.max(0.0, py);
  final midBottom = math.min(th, py + ph);
  final midH = math.max(0.0, midBottom - midY);
  final bottomY = midBottom;
  final bottomH = math.max(0.0, th - bottomY);

  // Free side beside the photo: whichever side has more room.
  final leftW = px.clamp(0.0, tw);
  final rightX = (px + pw).clamp(0.0, tw);
  final rightW = math.max(0.0, tw - rightX);
  final useLeft = leftW >= rightW;
  final midX = useLeft ? 0.0 : rightX;
  final midW = useLeft ? leftW : rightW;

  final bands = <({double x, double y, double w, double h})>[
    if (topH > 4) (x: 0, y: 0, w: tw, h: topH),
    if (midH > 4 && midW > 30) (x: midX, y: midY, w: midW, h: midH),
    if (bottomH > 4) (x: 0, y: bottomY, w: tw, h: bottomH),
  ];
  if (bands.isEmpty) return [WrapSegment(0, 0, tw, th, text)];
  final caps = bands
      .map(
        (b) => capacityChars(
          b.w,
          b.h,
          textElement.fontSize,
          textElement.lineHeight,
        ),
      )
      .toList();
  final result = splitByCapacities(text, caps);
  final segments = <WrapSegment>[];
  for (var i = 0; i < bands.length; i++) {
    var slice = result.slices[i];
    // Anything still overflowing stays in the last band (clipped by
    // the renderer) instead of vanishing.
    if (i == bands.length - 1 && result.overflow.isNotEmpty) {
      slice = slice.isEmpty ? result.overflow : '$slice ${result.overflow}';
    }
    if (slice.isEmpty) continue;
    segments.add(
      WrapSegment(bands[i].x, bands[i].y, bands[i].w, bands[i].h, slice),
    );
  }
  return segments.isEmpty ? [WrapSegment(0, 0, tw, th, text)] : segments;
}

/// Finds the wrap partner element on [page] for [e], if linked.
PageElement? wrapPartner(NewspaperPage page, PageElement e) {
  if (e.extra['wrap'] != true) return null;
  final id = e.extra['wrapPartnerId']?.toString();
  if (id == null) return null;
  for (final el in page.elements) {
    if (el.id == id) return el;
  }
  return null;
}

double wrapOffsetOf(PageElement e) =>
    ((e.extra['wrapOffset'] as num?)?.toDouble() ?? 12).clamp(0, 60);

/// Ready table templates. Rows are stored as pipe-separated lines in
/// the element text so the normal text editor can change them.
const tableTemplates = <String, String>{
  'Namaz timings': 'نماز | وقت\nفجر | ۵:۳۰\nظہر | ۱۲:۳۰\nعصر | ۴:۴۵\nمغرب | ۶:۱۵\nعشاء | ۸:۰۰',
  'Rates / qeematein': 'چیز | قیمت\nآٹا (۲۰ کلو) | ۲۸۰۰\nچینی (کلو) | ۱۵۰\nگھی (کلو) | ۵۵۰\nدودھ (لیٹر) | ۲۲۰',
  'Khali table (3x4)': 'سرخی ۱ | سرخی ۲ | سرخی ۳\n |  | \n |  | \n |  | ',
};

List<List<String>> parseTableRows(String text) {
  final rows = <List<String>>[];
  for (final line in text.split('\n')) {
    if (line.trim().isEmpty) continue;
    rows.add(line.split('|').map((c) => c.trim()).toList());
  }
  if (rows.isEmpty) {
    return [
      [''],
    ];
  }
  final cols = rows.map((r) => r.length).reduce(math.max);
  for (final r in rows) {
    while (r.length < cols) {
      r.add('');
    }
  }
  return rows;
}
