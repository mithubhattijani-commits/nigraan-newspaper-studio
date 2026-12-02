import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/services/layout_tools.dart';

void main() {
  test('wrap segments flow around photo, not under it', () {
    final text = PageElement(
      id: 't',
      type: 'text',
      x: 24,
      y: 100,
      width: 700,
      height: 400,
      fontSize: 16,
      lineHeight: 1.6,
    );
    final photo = PageElement(
      id: 'p',
      type: 'image',
      x: 424,
      y: 200,
      width: 280,
      height: 180,
    );
    final story = List.filled(120, 'khabar').join(' ');
    final segments = wrapSegments(
      textElement: text,
      photo: photo,
      text: story,
      offset: 12,
    );
    expect(segments.length, greaterThanOrEqualTo(2));
    // Middle band must sit clear of the photo (with offset).
    final photoLeft = photo.x - text.x - 12;
    final photoRight = photo.x - text.x + photo.width + 12;
    for (final seg in segments) {
      final overlapsPhotoY =
          seg.y < photo.y - text.y + photo.height &&
          seg.y + seg.height > photo.y - text.y;
      if (overlapsPhotoY && seg.y >= photo.y - text.y - 12) {
        expect(
          seg.x + seg.width <= photoLeft || seg.x >= photoRight,
          isTrue,
          reason: 'segment $seg overlaps photo horizontally',
        );
      }
    }
    // No words lost.
    final joined = segments.map((s) => s.text).join(' ');
    expect(joined.split(' ').length, 120);
  });

  test('linked columns slice in order and report baqia overflow', () {
    final project = NewspaperProject.create();
    final page = project.pages.first;
    PageElement box(String id, int order, String text) => PageElement(
      id: id,
      type: 'text',
      text: text,
      width: 200,
      height: 160,
      fontSize: 16,
      lineHeight: 1.6,
      extra: {'linkGroup': 'g1', 'linkOrder': order},
    );
    final story = List.filled(300, 'lafz').join(' ');
    final a = box('a', 0, story);
    final b = box('b', 1, '');
    page.elements.addAll([a, b]);
    final first = displayText(project, a);
    final second = displayText(project, b);
    expect(first, isNotEmpty);
    expect(second, isNotEmpty);
    expect(linkedOverflow(project, b), isTrue);
    // Baqia box on next page takes the rest.
    final c = box('c', 2, '')
      ..width = 700
      ..height = 600;
    project.addPage().elements.add(c);
    expect(displayText(project, c), isNotEmpty);
    expect(linkedOverflow(project, c), isFalse);
  });

  test('table templates parse to rectangular rows', () {
    for (final template in tableTemplates.values) {
      final rows = parseTableRows(template);
      expect(rows.length, greaterThan(1));
      final cols = rows.first.length;
      expect(rows.every((r) => r.length == cols), isTrue);
    }
    expect(parseTableRows('a | b\nc').last, ['c', '']);
  });

  test('shape and border presets cycle safely', () {
    expect(nextShape('rect'), 'rounded');
    expect(nextShape('rounded'), 'oval');
    expect(nextShape('oval'), 'rect');
    final e = PageElement(id: 'e', type: 'image', extra: {'shape': 'bad'});
    expect(shapeOf(e), 'rect');
    e.extra['borderPreset'] = 99;
    expect(borderPresetOf(e), borderPresets.last);
  });
}
