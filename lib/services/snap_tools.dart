/// Magnetic snap + safe-border helpers for the Page Designer.
///
/// Pure functions (no Flutter) so they are unit-testable: a dragged box
/// snaps its left/right edges to column lines and margins, and every
/// box is clamped inside the safe border (page margin).
library;

import 'dart:math' as math;

/// Column edge x-positions (left + right edge of every column).
List<double> columnGuides({
  required double pageWidth,
  required double margin,
  required int columns,
  double gutter = 10,
}) {
  final cols = columns.clamp(1, 12);
  final contentW = pageWidth - margin * 2;
  final colW = (contentW - gutter * (cols - 1)) / cols;
  final guides = <double>[margin, pageWidth - margin];
  for (var i = 0; i < cols; i++) {
    final left = margin + i * (colW + gutter);
    guides
      ..add(left)
      ..add(left + colW);
  }
  return guides;
}

/// Nearest guide within [threshold] of [value], else [value] unchanged.
double snapValue(double value, List<double> guides, double threshold) {
  var best = value;
  var bestDist = threshold;
  for (final g in guides) {
    final d = (g - value).abs();
    if (d <= bestDist) {
      bestDist = d;
      best = g;
    }
  }
  return best;
}

/// Snaps a box horizontally: whichever of its left/right edges is
/// closer to a guide wins, so the box fits inside the column lines.
double snapBoxX({
  required double x,
  required double width,
  required List<double> guides,
  double threshold = 18,
}) {
  final snappedLeft = snapValue(x, guides, threshold);
  final snappedRight = snapValue(x + width, guides, threshold) - width;
  final leftDist = (snappedLeft - x).abs();
  final rightDist = (snappedRight - x).abs();
  if (leftDist == 0 && rightDist == 0) return x;
  // Prefer the smaller move; on a tie prefer the left edge.
  if (rightDist > 0 && (leftDist == 0 || rightDist < leftDist)) {
    return snappedRight;
  }
  return snappedLeft;
}

/// Snaps a box width so its right edge lands on a column line
/// (1, 2, 3… column spans), never below [minWidth].
double snapBoxWidth({
  required double x,
  required double width,
  required List<double> guides,
  double threshold = 18,
  double minWidth = 40,
}) {
  final snappedRight = snapValue(x + width, guides, threshold);
  return math.max(minWidth, snappedRight - x);
}

/// Clamps a box inside the safe border (margin on every side).
/// Boxes wider/taller than the content area pin to the margin.
({double x, double y}) clampInsideSafeBorder({
  required double x,
  required double y,
  required double width,
  required double height,
  required double pageWidth,
  required double pageHeight,
  required double margin,
}) {
  final maxX = math.max(margin, pageWidth - margin - width);
  final maxY = math.max(margin, pageHeight - margin - height);
  return (x: x.clamp(margin, maxX), y: y.clamp(margin, maxY));
}
