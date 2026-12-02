import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/services/snap_tools.dart';

void main() {
  // A4 portrait, margin 24, 4 columns, gutter 10:
  // contentW = 746, colW = (746-30)/4 = 179.
  final guides = columnGuides(pageWidth: 794, margin: 24, columns: 4);

  test('column guides cover margins and column edges', () {
    expect(guides, contains(24));
    expect(guides, contains(770)); // 794-24
    expect(guides, contains(24 + 179)); // first column right edge
    expect(guides, contains(24 + 189)); // second column left edge
  });

  test('box near a column line snaps onto it', () {
    // Left edge 10 units right of margin -> snaps back to margin.
    expect(snapBoxX(x: 34, width: 179, guides: guides), 24);
    // Right edge near second column right edge (392) -> fits.
    expect(snapBoxX(x: 210, width: 179, guides: guides), 213);
  });

  test('box far from every line stays put', () {
    expect(snapBoxX(x: 120, width: 60, guides: guides), 120);
  });

  test('resize width snaps right edge to column line', () {
    // x=24, width 360 -> right 384, nearest guide 392 (2-col span 368).
    expect(snapBoxWidth(x: 24, width: 360, guides: guides), 368);
  });

  test('safe border clamp keeps box inside margins', () {
    final p = clampInsideSafeBorder(
      x: -50,
      y: 5000,
      width: 200,
      height: 100,
      pageWidth: 794,
      pageHeight: 1123,
      margin: 24,
    );
    expect(p.x, 24);
    expect(p.y, 1123 - 24 - 100);
  });
}
