import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/services/column_engine.dart';
import 'package:nigraan_newspaper_studio/services/layout_tools.dart';

ColumnBoxSpec spec({
  double width = 200,
  double height = 400,
  double fontSize = 16,
  double lineHeight = 1.6,
  double inset = 4,
}) => ColumnBoxSpec(
  width: width,
  height: height,
  fontSize: fontSize,
  lineHeight: lineHeight,
  inset: inset,
);

List<String> wordsOf(String text) =>
    text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

void main() {
  test('column counts snap to 2/3/4/5/6/8', () {
    expect(supportedColumnCounts, [2, 3, 4, 5, 6, 8]);
    // Broadsheet-first: nayi masthead default 8, chip order mein
    // 8 samne, baqi sab counts maujood; legacy fallback 6 hi hai.
    expect(defaultColumnCount, 8);
    expect(columnCountsFrontFirst, [8, 2, 3, 4, 5, 6]);
    expect(normalizeColumnCount(8), 8);
    expect(normalizeColumnCount(7), 8); // 8-column template, was clamped to 6
    expect(normalizeColumnCount(1), 2);
    expect(normalizeColumnCount(99), 8);
    expect(normalizeColumnCount(null), 6);
    expect(normalizeColumnCount('4'), 4);
    expect(autoColumnCount(width: 1400, fontSize: 16), 6);
    expect(autoColumnCount(width: 300, fontSize: 16), 2);
  });

  test('RTL rects: first column rightmost, no overlap, gutter shrinks', () {
    final rects = rtlColumnRects(
      x: 24,
      y: 100,
      width: 1392,
      height: 600,
      columns: 8,
    );
    expect(rects.length, 8);
    expect(rects.first.right, closeTo(24 + 1392, 0.001));
    for (var i = 1; i < rects.length; i++) {
      expect(rects[i].right, lessThan(rects[i - 1].x));
    }
    final tight = rtlColumnRects(
      x: 0,
      y: 0,
      width: 120,
      height: 50,
      columns: 8,
    );
    expect(tight.every((r) => r.width > 0), isTrue);
    expect(tight.first.right, lessThanOrEqualTo(120.001));
  });

  test('Urdu measure: diacritics/ZWNJ zero width, digits wider', () {
    expect(textWidthEm('کِتاب'), textWidthEm('کتاب')); // kasra adds nothing
    expect(textWidthEm('میں‌نے'), textWidthEm('میںنے')); // ZWNJ
    expect(advanceEm('۲'.runes.first), greaterThan(advanceEm('ا'.runes.first)));
    expect(fontWidthFactor('Noto Naskh Arabic'), lessThan(1));
    expect(baqiaToTag(2), 'بقیہ: صفحہ ۲');
    expect(baqiaFromTag(12), 'بقیہ از صفحہ ۱۲');
  });

  test('safe split never orphans combining marks or ZWJ', () {
    final word = 'کِتٰاب'; // marks after letters
    for (var cap = 1; cap < word.runes.length; cap++) {
      final split = safeSplitWord(word, cap);
      expect(split.head + split.rest, word);
      if (split.rest.isNotEmpty) {
        final first = split.rest.runes.first;
        expect(
          first >= 0x064B && first <= 0x065F,
          isFalse,
          reason: 'cap $cap leaves a mark at the start: ${split.rest}',
        );
      }
    }
    const emoji = 'a😀bcdef';
    final split = safeSplitWord(emoji, 2);
    expect(split.head + split.rest, emoji);
    expect(split.head.runes.length, 2);
  });

  test('balanced columns spread lines evenly, fill does not', () {
    final story = List.filled(240, 'خبران').join(' ');
    final specs = List.filled(4, spec(width: 220, height: 900));
    final balanced = flowTextIntoBoxes(
      story,
      specs,
      mode: ColumnFlowMode.balanced,
    );
    expect(balanced.hasOverflow, isFalse);
    final lines = balanced.linesPerSlice;
    expect(
      lines.reduce((a, b) => a > b ? a : b) -
          lines.reduce((a, b) => a < b ? a : b),
      lessThanOrEqualTo(1),
      reason: 'balanced lines: $lines',
    );
    expect(wordsOf(balanced.slices.join(' ')).length, 240);

    final filled = flowTextIntoBoxes(story, specs);
    expect(filled.linesPerSlice.first, greaterThan(lines.first));
    expect(filled.linesPerSlice.last, lessThan(lines.last));
  });

  test('paragraph breaks survive flow and overflow', () {
    final story =
        '${List.filled(40, 'پہلا').join(' ')}\n'
        '${List.filled(40, 'دوسرا').join(' ')}\n'
        '${List.filled(40, 'تیسرا').join(' ')}';
    final result = flowTextIntoBoxes(story, [
      spec(width: 200, height: 300),
      spec(width: 200, height: 300),
    ], mode: ColumnFlowMode.balanced);
    final joined = [...result.slices, result.overflow].join('\n');
    expect(joined.contains('\n'), isTrue);
    expect(wordsOf(joined).length, 120);
    // splitByCapacities keeps breaks too (wrap segments use it).
    final split = splitByCapacities(story, [60, 60]);
    expect(wordsOf('${split.slices.join(' ')} ${split.overflow}').length, 120);
  });

  test('widow and orphan control at column breaks', () {
    // fontSize 10, width 50, inset 0 -> exactly 2 'aaaa' per line,
    // lineHeight 1 -> maxLines = height / 10.
    ColumnBoxSpec box(double h) =>
        spec(width: 50, height: h, fontSize: 10, lineHeight: 1, inset: 0);
    // Widow: one 7-word paragraph = 4 lines; a 3-line box must take
    // 2 so the last line is not stranded alone in the next column.
    final widow = flowTextIntoBoxes(List.filled(7, 'aaaa').join(' '), [
      box(30),
      box(30),
    ]);
    expect(widow.linesPerSlice, [2, 2]);
    // Orphan: para 1 = 2 lines, para 2 long; a 3-line box must not
    // end with para 2's first line.
    final orphan = flowTextIntoBoxes(
      '${List.filled(4, 'aaaa').join(' ')}\n'
      '${List.filled(10, 'bbbb').join(' ')}',
      [box(30), box(90)],
    );
    expect(orphan.linesPerSlice.first, 2);
    expect(orphan.slices[1].startsWith('bbbb'), isTrue);
  });

  test('overflow, empty and zero-height boxes lose no words', () {
    final story = List.filled(100, 'لفظ').join(' ');
    final result = flowTextIntoBoxes(story, [
      spec(height: 60),
      spec(height: 0),
    ]);
    expect(result.hasOverflow, isTrue);
    expect(
      wordsOf('${result.slices.join(' ')} ${result.overflow}').length,
      100,
    );
    expect(flowTextIntoBoxes('', [spec()]).slices, ['']);
    expect(flowTextIntoBoxes(story, const []).overflow, story);
  });

  group('one-click format on a project', () {
    var counter = 0;
    String ids(String prefix) => '$prefix-test-${counter++}';

    NewspaperProject projectWith(String text, {double width = 1392}) {
      final project = NewspaperProject.create();
      final page = project.pages.first
        ..width = 1440
        ..height = 2185;
      page.elements.add(
        PageElement(
          id: 'story',
          type: 'text',
          text: text,
          x: 24,
          y: 300,
          width: width,
          height: 700,
          fontSize: 16,
          lineHeight: 1.6,
        ),
      );
      return project;
    }

    test('every supported count formats, balanced, RTL, justified', () {
      final story = List.filled(600, 'خبران').join(' ');
      for (final cols in supportedColumnCounts) {
        final project = projectWith(story);
        final anchor = project.pages.first.elements.first;
        final result = applyColumnFormat(
          project,
          anchor,
          columns: cols,
          idFactory: ids,
          insetOf: insetOf,
        )!;
        expect(result.columns, cols);
        expect(result.boxes.length, cols, reason: '$cols columns');
        expect(result.hasOverflow, isFalse);
        // First (source) column is the rightmost.
        expect(result.boxes.first.x, greaterThan(result.boxes.last.x));
        expect(result.boxes.first.alignment, 'justify');
        expect(result.boxes.first.extra['columnFlow'], 'balanced');
        // displayText (designer + PDF path) shows every word once.
        final shown = [for (final b in result.boxes) displayText(project, b)];
        expect(wordsOf(shown.join(' ')).length, 600, reason: '$cols cols');
        expect(linkedOverflow(project, result.boxes.last), isFalse);
      }
    });

    test('overflow continues in same columns on baqia pages with tags', () {
      final story = List.filled(4000, 'تفصیلات').join(' ');
      final project = projectWith(story, width: 746);
      project.pages.first
        ..width = 794
        ..height = 1123;
      final anchor = project.pages.first.elements.first..height = 250;
      final result = applyColumnFormat(
        project,
        anchor,
        columns: 3,
        idFactory: ids,
        insetOf: insetOf,
      )!;
      expect(result.continuationPages, isNotEmpty);
      expect(result.hasOverflow, isFalse);
      // Continuation sets also have 3 columns each.
      final sets = <int, int>{};
      for (final b in result.boxes) {
        final set = (b.extra['columnSet'] as num).toInt();
        sets[set] = (sets[set] ?? 0) + 1;
      }
      expect(sets.values.every((n) => n == 3), isTrue, reason: '$sets');
      final tags = [
        for (final page in project.pages)
          for (final e in page.elements)
            if (e.extra['kind'] == 'baqia-tag') e.text,
      ];
      expect(tags, contains(baqiaToTag(2)));
      expect(tags, contains(baqiaFromTag(1)));
      final shown = [for (final b in result.boxes) displayText(project, b)];
      expect(wordsOf(shown.join(' ')).length, 4000);
    });

    test('re-format linked story 2 -> 8 columns, no leftovers', () {
      final story = List.filled(3000, 'خبر').join(' ');
      final project = projectWith(story, width: 746);
      project.pages.first
        ..width = 794
        ..height = 1123;
      final anchor = project.pages.first.elements.first..height = 300;
      final first = applyColumnFormat(
        project,
        anchor,
        columns: 2,
        idFactory: ids,
        insetOf: insetOf,
      )!;
      expect(first.continuationPages, isNotEmpty);
      final second = applyColumnFormat(
        project,
        first.boxes[1], // re-format from any column, not just source
        columns: 8,
        mode: ColumnFlowMode.fill,
        idFactory: ids,
        insetOf: insetOf,
      )!;
      expect(second.columns, 8);
      expect(second.boxes.first.text, story);
      final groups = {
        for (final page in project.pages)
          for (final e in page.elements)
            if (e.extra['linkGroup'] != null) e.extra['linkGroup'],
      };
      expect(groups.length, 1, reason: 'old group boxes/tags removed');
      final shown = [for (final b in second.boxes) displayText(project, b)];
      expect(wordsOf(shown.join(' ')).length, 3000);
    });

    test('anchor outside project returns null', () {
      final project = NewspaperProject.create();
      expect(
        applyColumnFormat(
          project,
          PageElement(id: 'nope', type: 'text'),
          columns: 4,
          idFactory: ids,
          insetOf: insetOf,
        ),
        isNull,
      );
    });
  });
}
