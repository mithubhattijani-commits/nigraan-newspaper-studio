/// On-device ML inference (ONNX Runtime) for Nigraan Newspaper Studio.
///
/// Real inference for the downloadable model packs registered in
/// `model_pack_service.dart`:
///
///  * Background removal — U2NetP (general) or MODNet (portrait matting).
///  * Photo upscale — Real-ESRGAN general x4 v3, tiled so phone RAM
///    stays bounded; optional x2 output (x4 result downscaled).
///  * Urdu/Arabic OCR — PP-OCRv5 mobile detector (DBNet probability
///    map) + PP-OCRv5 Arabic recognizer (CTC), dictionary parsed from
///    the official `inference.yml`.
///
/// Callers own model download: resolve a path first, e.g.
/// `await packs.pathFor(packs.packById('u2netp'))` after
/// `packs.ensureDownloaded(...)`, then pass that path here. This file
/// never downloads anything.
///
/// Structure: all pre/post-processing is pure top-level functions
/// (unit-tested, isolate-safe); [MlInferenceService] only owns ONNX
/// sessions and glues the pure steps around `session.run`.
///
/// Honest limits (see also per-function docs):
///  * Detector post-processing is threshold + connected components +
///    axis-aligned boxes, NOT the full DBNet polygon/unclip pipeline.
///    Rotated or tightly curved text lines will box poorly.
///  * OCR crops are axis-aligned; no perspective rectification.
///  * No bidi reordering is applied to recognized Urdu text; the CTC
///    output order is returned as decoded.
///  * Inference runs on the calling isolate's async path (the native
///    runtime does the heavy work, but tensor conversion is Dart).
///    For very large photos, call from a background isolate.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:image/image.dart' as img;

// ---------------------------------------------------------------------------
// Shared types
// ---------------------------------------------------------------------------

/// Which background-removal model to run.
enum BgRemoveMode {
  /// U2NetP pack (`u2netp`): general salient-object segmentation,
  /// 320x320 input, ImageNet normalization, min-max normalized mask.
  u2netp,

  /// MODNet pack (`modnet`): portrait matting with soft hair edges,
  /// 512x512 input normalized to [-1, 1], matte output already 0..1.
  modnet,
}

/// Axis-aligned box in pixel coordinates (detector map or image space,
/// depending on context), with the mean detector probability inside it.
class OcrBox {
  const OcrBox({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.score = 0,
  });

  final int x;
  final int y;
  final int width;
  final int height;

  /// Mean DBNet probability over the component pixels, 0..1.
  final double score;

  int get right => x + width;
  int get bottom => y + height;
  double get centerY => y + height / 2;

  OcrBox copyWith({int? x, int? y, int? width, int? height, double? score}) =>
      OcrBox(
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        score: score ?? this.score,
      );

  @override
  bool operator ==(Object other) =>
      other is OcrBox &&
      other.x == x &&
      other.y == y &&
      other.width == width &&
      other.height == height &&
      other.score == score;

  @override
  int get hashCode => Object.hash(x, y, width, height, score);

  @override
  String toString() => 'OcrBox($x,$y ${width}x$height score=$score)';
}

/// One recognized OCR line.
class OcrLine {
  const OcrLine({required this.text, required this.box, required this.score});

  final String text;

  /// Box in original-image pixel coordinates.
  final OcrBox box;

  /// Mean CTC probability of the emitted characters, 0..1
  /// (0 when the recognizer output was empty).
  final double score;

  @override
  String toString() => 'OcrLine("$text", $box, $score)';
}

/// Full OCR result, lines in reading order (top-to-bottom, and
/// right-to-left within a line for Urdu/Arabic).
class OcrResult {
  const OcrResult(this.lines);

  final List<OcrLine> lines;

  String get fullText => lines.map((l) => l.text).join('\n');
  bool get isEmpty => lines.isEmpty;
}

/// Progress callback: [done] of [total] units (tiles / OCR lines).
typedef MlProgressCallback = void Function(int done, int total);

class MlInferenceException implements Exception {
  const MlInferenceException(this.message);

  final String message;

  @override
  String toString() => 'MlInferenceException: $message';
}

// ---------------------------------------------------------------------------
// Pure pre-processing: image -> NCHW float tensor
// ---------------------------------------------------------------------------

/// ImageNet channel means used by U2NetP and PP-OCRv5 detection.
const List<double> imagenetMean = [0.485, 0.456, 0.406];

/// ImageNet channel stds used by U2NetP and PP-OCRv5 detection.
const List<double> imagenetStd = [0.229, 0.224, 0.225];

/// Converts [image] (already at model input size) to a planar NCHW
/// float tensor `[1, 3, H, W]`: `(pixel/255 - mean[c]) / std[c]`.
///
/// With [bgr] true the planes are B,G,R (PaddleOCR's official
/// pipeline decodes BGR and applies mean/std in that stored order);
/// otherwise R,G,B. Alpha is ignored.
Float32List imageToNchwNormalized(
  img.Image image, {
  List<double> mean = imagenetMean,
  List<double> std = imagenetStd,
  bool bgr = false,
}) {
  final w = image.width;
  final h = image.height;
  final plane = w * h;
  final out = Float32List(3 * plane);
  var i = 0;
  for (final p in image) {
    final r = p.r.toDouble() / 255.0;
    final g = p.g.toDouble() / 255.0;
    final b = p.b.toDouble() / 255.0;
    final c0 = bgr ? b : r;
    final c2 = bgr ? r : b;
    out[i] = (c0 - mean[0]) / std[0];
    out[plane + i] = (g - mean[1]) / std[1];
    out[2 * plane + i] = (c2 - mean[2]) / std[2];
    i++;
  }
  return out;
}

/// MODNet input tensor: RGB planes scaled to [-1, 1]
/// (`pixel/127.5 - 1`, i.e. `(pixel/255 - 0.5) / 0.5`).
Float32List imageToNchwModNet(img.Image image) => imageToNchwNormalized(
  image,
  mean: const [0.5, 0.5, 0.5],
  std: const [0.5, 0.5, 0.5],
);

/// Real-ESRGAN input tensor: RGB planes in 0..1.
Float32List imageToNchwUnitRgb(img.Image image) =>
    imageToNchwNormalized(image, mean: const [0, 0, 0], std: const [1, 1, 1]);

/// Resizes [image] to exactly [width]x[height] (stretch, no crop) —
/// what U2NetP/MODNet reference pipelines do — returning an 8-bit RGB
/// copy. The input is never mutated.
img.Image resizeStretchRgb(img.Image image, int width, int height) {
  final resized = img.copyResize(
    image,
    width: width,
    height: height,
    interpolation: img.Interpolation.linear,
  );
  if (resized.numChannels == 3 && !resized.hasPalette) return resized;
  final out = img.Image(width: width, height: height, numChannels: 3);
  var i = 0;
  for (final p in resized) {
    out.setPixelRgb(i % width, i ~/ width, p.r, p.g, p.b);
    i++;
  }
  return out;
}

// ---------------------------------------------------------------------------
// Pure post-processing: mask -> alpha composite
// ---------------------------------------------------------------------------

/// Min-max normalizes [mask] to 0..1 (rembg's U2Net post-process).
/// A flat mask becomes all zeros. Returns a new list.
Float32List normalizeMaskMinMax(Float32List mask) {
  if (mask.isEmpty) return Float32List(0);
  var lo = mask[0];
  var hi = mask[0];
  for (final v in mask) {
    if (v < lo) lo = v;
    if (v > hi) hi = v;
  }
  final out = Float32List(mask.length);
  if (hi <= lo) return out;
  final scale = 1.0 / (hi - lo);
  for (var i = 0; i < mask.length; i++) {
    out[i] = (mask[i] - lo) * scale;
  }
  return out;
}

/// Bilinearly resizes a single-channel float [mask]
/// ([srcWidth]x[srcHeight]) to [dstWidth]x[dstHeight].
Float32List resizeMaskBilinear(
  Float32List mask,
  int srcWidth,
  int srcHeight,
  int dstWidth,
  int dstHeight,
) {
  if (mask.length != srcWidth * srcHeight) {
    throw ArgumentError(
      'Mask has ${mask.length} values, expected ${srcWidth * srcHeight}.',
    );
  }
  if (srcWidth == dstWidth && srcHeight == dstHeight) {
    return Float32List.fromList(mask);
  }
  final out = Float32List(dstWidth * dstHeight);
  final xScale = srcWidth / dstWidth;
  final yScale = srcHeight / dstHeight;
  for (var y = 0; y < dstHeight; y++) {
    // Centre-aligned sampling, matching typical resize conventions.
    final srcY = ((y + 0.5) * yScale - 0.5).clamp(0.0, srcHeight - 1.0);
    final y0 = srcY.floor();
    final y1 = math.min(y0 + 1, srcHeight - 1);
    final fy = srcY - y0;
    for (var x = 0; x < dstWidth; x++) {
      final srcX = ((x + 0.5) * xScale - 0.5).clamp(0.0, srcWidth - 1.0);
      final x0 = srcX.floor();
      final x1 = math.min(x0 + 1, srcWidth - 1);
      final fx = srcX - x0;
      final top =
          mask[y0 * srcWidth + x0] * (1 - fx) + mask[y0 * srcWidth + x1] * fx;
      final bottom =
          mask[y1 * srcWidth + x0] * (1 - fx) + mask[y1 * srcWidth + x1] * fx;
      out[y * dstWidth + x] = top * (1 - fy) + bottom * fy;
    }
  }
  return out;
}

/// Applies a 0..1 foreground [mask] ([maskWidth]x[maskHeight], any
/// size — it is bilinearly resized to the photo) as alpha over
/// [image], returning a new RGBA image at the photo's size.
///
/// Existing alpha is multiplied, so re-running on a cut-out only ever
/// removes more. Mask values are clamped to 0..1; pass
/// [normalizeMask] true for U2NetP raw output (min-max first),
/// false for MODNet matte output.
img.Image applyMaskAlpha(
  img.Image image,
  Float32List mask,
  int maskWidth,
  int maskHeight, {
  bool normalizeMask = false,
}) {
  final prepared = normalizeMask ? normalizeMaskMinMax(mask) : mask;
  final sized = resizeMaskBilinear(
    prepared,
    maskWidth,
    maskHeight,
    image.width,
    image.height,
  );
  final out = img.Image(
    width: image.width,
    height: image.height,
    numChannels: 4,
  );
  var i = 0;
  for (final p in image) {
    final m = sized[i].clamp(0.0, 1.0);
    final srcAlpha = image.numChannels == 4 || image.numChannels == 2
        ? p.a.toDouble()
        : 255.0;
    out.setPixelRgba(
      i % image.width,
      i ~/ image.width,
      p.r,
      p.g,
      p.b,
      (srcAlpha * m).round().clamp(0, 255),
    );
    i++;
  }
  return out;
}

/// Converts a planar NCHW float tensor `[1, 3, H, W]` with values in
/// 0..1 (Real-ESRGAN output) to an 8-bit RGB image, clamping
/// out-of-range values the model may emit.
img.Image nchwUnitRgbToImage(Float32List data, int width, int height) {
  final plane = width * height;
  if (data.length < 3 * plane) {
    throw ArgumentError(
      'Tensor has ${data.length} values, expected ${3 * plane}.',
    );
  }
  final out = img.Image(width: width, height: height, numChannels: 3);
  for (var i = 0; i < plane; i++) {
    out.setPixelRgb(
      i % width,
      i ~/ width,
      (data[i].clamp(0.0, 1.0) * 255).round(),
      (data[plane + i].clamp(0.0, 1.0) * 255).round(),
      (data[2 * plane + i].clamp(0.0, 1.0) * 255).round(),
    );
  }
  return out;
}

// ---------------------------------------------------------------------------
// Pure tiling math (Real-ESRGAN)
// ---------------------------------------------------------------------------

/// One upscale tile: the input rectangle fed to the model plus the
/// "core" sub-rectangle (input coordinates) whose upscaled pixels are
/// kept. Cores of all tiles partition the image exactly, so pasting
/// cores needs no blending and overlap only provides context that
/// hides seams.
class TilePlan {
  const TilePlan({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.coreX,
    required this.coreY,
    required this.coreWidth,
    required this.coreHeight,
  });

  final int x;
  final int y;
  final int width;
  final int height;
  final int coreX;
  final int coreY;
  final int coreWidth;
  final int coreHeight;

  @override
  String toString() =>
      'TilePlan(tile $x,$y ${width}x$height core $coreX,$coreY '
      '${coreWidth}x$coreHeight)';
}

/// Tile start offsets along one axis of length [size]: tiles of
/// [tile] px stepped by `tile - overlap`, last tile clamped so it
/// ends exactly at [size]. A single tile when [size] <= [tile].
List<int> tileStarts(int size, int tile, int overlap) {
  if (size <= 0 || tile <= 0) {
    throw ArgumentError('size and tile must be positive.');
  }
  if (overlap < 0 || overlap >= tile) {
    throw ArgumentError('overlap must be in [0, tile).');
  }
  if (size <= tile) return const [0];
  final stride = tile - overlap;
  final starts = <int>[0];
  while (starts.last + tile < size) {
    final next = math.min(starts.last + stride, size - tile);
    if (next <= starts.last) break;
    starts.add(next);
  }
  return starts;
}

/// Core boundaries along one axis: core i spans
/// `[bounds[i], bounds[i+1])`, splitting each overlap at its midpoint.
/// Returns `starts.length + 1` bounds from 0 to [size].
List<int> tileCoreBounds(int size, int tile, int overlap) {
  final starts = tileStarts(size, tile, overlap);
  final bounds = <int>[0];
  for (var i = 0; i + 1 < starts.length; i++) {
    final endOfTile = starts[i] + tile;
    bounds.add(((endOfTile + starts[i + 1]) / 2).round());
  }
  bounds.add(size);
  return bounds;
}

/// Full 2D tile plan for a [width]x[height] image. Defaults are the
/// service defaults: 128 px tiles, 16 px overlap.
List<TilePlan> computeTiles(
  int width,
  int height, {
  int tile = 128,
  int overlap = 16,
}) {
  final xStarts = tileStarts(width, tile, overlap);
  final yStarts = tileStarts(height, tile, overlap);
  final xBounds = tileCoreBounds(width, tile, overlap);
  final yBounds = tileCoreBounds(height, tile, overlap);
  final plans = <TilePlan>[];
  for (var row = 0; row < yStarts.length; row++) {
    for (var col = 0; col < xStarts.length; col++) {
      final x = xStarts[col];
      final y = yStarts[row];
      plans.add(
        TilePlan(
          x: x,
          y: y,
          width: math.min(tile, width - x),
          height: math.min(tile, height - y),
          coreX: xBounds[col],
          coreY: yBounds[row],
          coreWidth: xBounds[col + 1] - xBounds[col],
          coreHeight: yBounds[row + 1] - yBounds[row],
        ),
      );
    }
  }
  return plans;
}

/// Pastes the upscaled core of one tile into [output].
///
/// [tileOutput] is the model's RGB result for the tile input
/// ([TilePlan.width] * [scale] by [TilePlan.height] * [scale]);
/// only the core region (offset/scaled by [scale]) is copied, at
/// `(coreX*scale, coreY*scale)` in [output].
void pasteTileCore(
  img.Image output,
  img.Image tileOutput,
  TilePlan plan,
  int scale,
) {
  final srcX = (plan.coreX - plan.x) * scale;
  final srcY = (plan.coreY - plan.y) * scale;
  final dstX = plan.coreX * scale;
  final dstY = plan.coreY * scale;
  final w = plan.coreWidth * scale;
  final h = plan.coreHeight * scale;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = tileOutput.getPixel(srcX + x, srcY + y);
      output.setPixelRgb(dstX + x, dstY + y, p.r, p.g, p.b);
    }
  }
}

// ---------------------------------------------------------------------------
// Pure OCR: dictionary parsing
// ---------------------------------------------------------------------------

/// Parses the CTC `character_dict` list out of a PaddleOCR
/// `inference.yml` text.
///
/// Handles the shapes the official exports use: single-quoted entries
/// (`- 'ا'`, with `''` as an escaped quote), double-quoted entries,
/// bare entries, and a quoted space (`- ' '`). Parsing stops at the
/// first following line that is not a list item at the same indent.
/// Throws [FormatException] when no `character_dict` is present.
List<String> parseCharacterDict(String ymlText) {
  final lines = ymlText.split('\n');
  var start = -1;
  var keyIndent = 0;
  for (var i = 0; i < lines.length; i++) {
    final match = RegExp(r'^(\s*)character_dict\s*:\s*$').firstMatch(lines[i]);
    if (match != null) {
      start = i + 1;
      keyIndent = match.group(1)!.length;
      break;
    }
  }
  if (start < 0) {
    throw const FormatException('No character_dict found in inference.yml.');
  }
  final dict = <String>[];
  for (var i = start; i < lines.length; i++) {
    final line = lines[i].replaceAll('\r', '');
    if (line.trim().isEmpty) continue;
    final item = RegExp(r'^(\s*)-\s?(.*)$').firstMatch(line);
    if (item == null || item.group(1)!.length < keyIndent) break;
    dict.add(_parseYamlScalar(item.group(2)!.trim()));
  }
  if (dict.isEmpty) {
    throw const FormatException('character_dict is empty in inference.yml.');
  }
  return dict;
}

String _parseYamlScalar(String raw) {
  if (raw.length >= 2 && raw.startsWith("'") && raw.endsWith("'")) {
    return raw.substring(1, raw.length - 1).replaceAll("''", "'");
  }
  if (raw.length >= 2 && raw.startsWith('"') && raw.endsWith('"')) {
    return raw
        .substring(1, raw.length - 1)
        .replaceAll(r'\"', '"')
        .replaceAll(r'\\', r'\');
  }
  return raw;
}

// ---------------------------------------------------------------------------
// Pure OCR: detector post-processing (DBNet probability map)
// ---------------------------------------------------------------------------

/// Detector input size for a [width]x[height] image, PP-OCR style:
/// longest side capped at [limitSide] (960 default), both sides
/// rounded to a multiple of 32, minimum 32. Aspect is preserved
/// (approximately, after rounding).
({int width, int height}) detInputSize(
  int width,
  int height, {
  int limitSide = 960,
}) {
  if (width <= 0 || height <= 0) {
    throw ArgumentError('width/height must be positive.');
  }
  var scale = 1.0;
  final longest = math.max(width, height);
  if (longest > limitSide) scale = limitSide / longest;
  int round32(double v) => math.max(32, (v / 32).round() * 32);
  return (width: round32(width * scale), height: round32(height * scale));
}

/// Thresholds a DBNet probability map and extracts axis-aligned
/// boxes from 8-connected components of above-threshold pixels.
///
/// This is the honest simplification of DBNet post-processing: no
/// polygon fitting or unclip; instead each box is expanded by
/// [expandRatio] of its size on every side (DB's unclip expands by
/// roughly `area * ratio / perimeter`; a proportional expand is the
/// axis-aligned approximation) and clamped to the map.
///
/// Components smaller than [minArea] pixels or thinner than
/// [minSide] px on either side are dropped as noise. Boxes are
/// returned in map coordinates, unsorted.
List<OcrBox> detBoxesFromProbMap(
  Float32List probMap,
  int width,
  int height, {
  double threshold = 0.3,
  int minArea = 12,
  int minSide = 3,
  double expandRatio = 0.12,
}) {
  if (probMap.length != width * height) {
    throw ArgumentError(
      'Prob map has ${probMap.length} values, expected ${width * height}.',
    );
  }
  final visited = Uint8List(width * height);
  final boxes = <OcrBox>[];
  final stack = <int>[];
  for (var start = 0; start < probMap.length; start++) {
    if (visited[start] != 0 || probMap[start] < threshold) continue;
    // Flood fill one component (iterative, 8-connectivity).
    var minX = width, maxX = -1, minY = height, maxY = -1;
    var area = 0;
    var probSum = 0.0;
    stack
      ..clear()
      ..add(start);
    visited[start] = 1;
    while (stack.isNotEmpty) {
      final idx = stack.removeLast();
      final x = idx % width;
      final y = idx ~/ width;
      area++;
      probSum += probMap[idx];
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          final nx = x + dx;
          final ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= width || ny >= height) continue;
          final nIdx = ny * width + nx;
          if (visited[nIdx] == 0 && probMap[nIdx] >= threshold) {
            visited[nIdx] = 1;
            stack.add(nIdx);
          }
        }
      }
    }
    final boxW = maxX - minX + 1;
    final boxH = maxY - minY + 1;
    if (area < minArea || boxW < minSide || boxH < minSide) continue;
    final expandX = (boxW * expandRatio).round();
    final expandY = (boxH * expandRatio).round();
    final x = math.max(0, minX - expandX);
    final y = math.max(0, minY - expandY);
    final right = math.min(width, maxX + 1 + expandX);
    final bottom = math.min(height, maxY + 1 + expandY);
    boxes.add(
      OcrBox(
        x: x,
        y: y,
        width: right - x,
        height: bottom - y,
        score: probSum / area,
      ),
    );
  }
  return boxes;
}

/// Scales [box] from detector-map coordinates to original-image
/// coordinates, clamped inside the image.
OcrBox scaleBoxToImage(
  OcrBox box, {
  required int mapWidth,
  required int mapHeight,
  required int imageWidth,
  required int imageHeight,
}) {
  final sx = imageWidth / mapWidth;
  final sy = imageHeight / mapHeight;
  final x = (box.x * sx).floor().clamp(0, imageWidth - 1);
  final y = (box.y * sy).floor().clamp(0, imageHeight - 1);
  final right = (box.right * sx).ceil().clamp(x + 1, imageWidth);
  final bottom = (box.bottom * sy).ceil().clamp(y + 1, imageHeight);
  return OcrBox(
    x: x,
    y: y,
    width: right - x,
    height: bottom - y,
    score: box.score,
  );
}

/// Sorts boxes into reading order: lines top-to-bottom (boxes whose
/// vertical centres are within half the smaller height share a
/// line), then within a line right-to-left when [rtl] (Urdu/Arabic)
/// or left-to-right otherwise. Returns a new list.
List<OcrBox> sortBoxesReadingOrder(List<OcrBox> boxes, {bool rtl = true}) {
  final sorted = List<OcrBox>.of(boxes)
    ..sort((a, b) => a.centerY.compareTo(b.centerY));
  final lines = <List<OcrBox>>[];
  for (final box in sorted) {
    if (lines.isNotEmpty) {
      final line = lines.last;
      final ref = line.first;
      final tolerance = math.min(ref.height, box.height) / 2;
      if ((box.centerY - ref.centerY).abs() <= tolerance) {
        line.add(box);
        continue;
      }
    }
    lines.add([box]);
  }
  final out = <OcrBox>[];
  for (final line in lines) {
    line.sort((a, b) => rtl ? b.x.compareTo(a.x) : a.x.compareTo(b.x));
    out.addAll(line);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Pure OCR: recognizer pre-processing + CTC decode
// ---------------------------------------------------------------------------

/// Recognizer input tensor for one text-line [crop], PP-OCR
/// `RecResizeImg` style: height fixed at [recHeight] (48), width
/// scaled proportionally and capped at [recWidth] (320), normalized
/// to [-1, 1] in BGR plane order, right-padded with zeros
/// (mid-gray in normalized space) to the full [recWidth].
///
/// Returns the `[1, 3, recHeight, recWidth]` tensor data; the shape
/// is always the full fixed size the exported model declares.
Float32List recInputTensor(
  img.Image crop, {
  int recHeight = 48,
  int recWidth = 320,
}) {
  final ratio = crop.width / crop.height;
  final targetWidth = math.min(
    recWidth,
    math.max(1, (recHeight * ratio).ceil()),
  );
  final resized = resizeStretchRgb(crop, targetWidth, recHeight);
  final plane = recHeight * recWidth;
  final out = Float32List(3 * plane);
  var i = 0;
  for (final p in resized) {
    final x = i % targetWidth;
    final y = i ~/ targetWidth;
    final idx = y * recWidth + x;
    out[idx] = p.b.toDouble() / 127.5 - 1;
    out[plane + idx] = p.g.toDouble() / 127.5 - 1;
    out[2 * plane + idx] = p.r.toDouble() / 127.5 - 1;
    i++;
  }
  return out;
}

/// Result of [ctcGreedyDecode].
class CtcDecodeResult {
  const CtcDecodeResult(this.text, this.confidence);

  final String text;

  /// Mean softmax probability of emitted characters, 0..1
  /// (0 when nothing was emitted).
  final double confidence;
}

/// Greedy CTC decode of recognizer output.
///
/// [logits] is row-major `[timeSteps, numClasses]` (raw logits or
/// probabilities — argmax is the same; confidence uses a softmax so
/// either works approximately). Class 0 is the CTC blank; class
/// `i > 0` maps to `dict[i - 1]`. When the model has one class more
/// than `dict.length + 1` (PaddleOCR's optional space class), that
/// last class decodes as a space. Repeated classes collapse unless
/// separated by a blank, per CTC rules.
///
/// No bidi reordering: characters are returned in emission order.
CtcDecodeResult ctcGreedyDecode(
  Float32List logits,
  int timeSteps,
  int numClasses,
  List<String> dict,
) {
  if (logits.length < timeSteps * numClasses) {
    throw ArgumentError(
      'Logits have ${logits.length} values, expected '
      '${timeSteps * numClasses}.',
    );
  }
  final buffer = StringBuffer();
  var probSum = 0.0;
  var emitted = 0;
  var previous = -1;
  for (var t = 0; t < timeSteps; t++) {
    final base = t * numClasses;
    var best = 0;
    var bestValue = logits[base];
    for (var c = 1; c < numClasses; c++) {
      if (logits[base + c] > bestValue) {
        bestValue = logits[base + c];
        best = c;
      }
    }
    if (best != 0 && best != previous) {
      final String? char;
      if (best - 1 < dict.length) {
        char = dict[best - 1];
      } else if (best - 1 == dict.length) {
        char = ' ';
      } else {
        char = null; // Class beyond dict+space: skip, do not crash.
      }
      if (char != null) {
        buffer.write(char);
        // Softmax probability of the winning class (stable form).
        var denom = 0.0;
        for (var c = 0; c < numClasses; c++) {
          denom += math.exp(logits[base + c] - bestValue);
        }
        probSum += 1.0 / denom;
        emitted++;
      }
    }
    previous = best;
  }
  return CtcDecodeResult(
    buffer.toString(),
    emitted == 0 ? 0 : probSum / emitted,
  );
}

// ---------------------------------------------------------------------------
// Inference service (ONNX sessions)
// ---------------------------------------------------------------------------

/// Runs the model packs. Sessions are cached per model path and
/// reused across calls; call [close] when the tools screen is done
/// to release native memory. Safe to create one per screen.
class MlInferenceService {
  MlInferenceService({OnnxRuntime? runtime})
    : _runtime = runtime ?? OnnxRuntime();

  final OnnxRuntime _runtime;
  final Map<String, Future<OrtSession>> _sessions = {};

  Future<OrtSession> _sessionFor(String modelPath) {
    return _sessions.putIfAbsent(modelPath, () async {
      if (!await File(modelPath).exists()) {
        throw MlInferenceException('Model file not found: $modelPath');
      }
      // flutter_onnxruntime 1.10.0: OnnxRuntime.createSession(path).
      // There is no createSessionFromFile in this version.
      return _runtime.createSession(modelPath);
    });
  }

  /// Releases all cached sessions. The service stays usable; the
  /// next call re-creates sessions on demand.
  Future<void> close() async {
    final sessions = _sessions.values.toList();
    _sessions.clear();
    for (final future in sessions) {
      try {
        await (await future).close();
      } catch (_) {
        // Session never opened (e.g. missing file): nothing to close.
      }
    }
  }

  /// Runs [session] with one float input tensor and returns the
  /// first output as a flat list plus its shape.
  Future<({Float32List data, List<int> shape})> _runFloat(
    OrtSession session,
    Float32List input,
    List<int> shape,
  ) async {
    if (session.inputNames.isEmpty || session.outputNames.isEmpty) {
      throw const MlInferenceException('Model declares no inputs/outputs.');
    }
    final inputValue = await OrtValue.fromList(input, shape);
    Map<String, OrtValue>? outputs;
    try {
      outputs = await session.run({session.inputNames.first: inputValue});
      final output = outputs[session.outputNames.first] ?? outputs.values.first;
      final flat = await output.asFlattenedList();
      final data = Float32List(flat.length);
      for (var i = 0; i < flat.length; i++) {
        data[i] = (flat[i] as num).toDouble();
      }
      return (data: data, shape: List<int>.of(output.shape));
    } finally {
      await inputValue.dispose();
      if (outputs != null) {
        for (final value in outputs.values) {
          await value.dispose();
        }
      }
    }
  }

  img.Image _decode(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const MlInferenceException('Could not decode image bytes.');
    }
    return img.bakeOrientation(decoded);
  }

  // --- Background removal -------------------------------------------------

  /// Removes the background of [image] with the model at
  /// [modelPath] ([mode] must match the pack: `u2netp` or
  /// `modnet`), returning a new RGBA image at the original size.
  Future<img.Image> removeBackgroundImage(
    img.Image image, {
    required String modelPath,
    BgRemoveMode mode = BgRemoveMode.u2netp,
  }) async {
    final session = await _sessionFor(modelPath);
    final inputSize = mode == BgRemoveMode.u2netp ? 320 : 512;
    final resized = resizeStretchRgb(image, inputSize, inputSize);
    final tensor = mode == BgRemoveMode.u2netp
        ? imageToNchwNormalized(resized)
        : imageToNchwModNet(resized);
    final result = await _runFloat(session, tensor, [
      1,
      3,
      inputSize,
      inputSize,
    ]);
    // Output is [1, 1, H, W] for both models (U2NetP's first of its
    // several outputs is the fused mask). Derive H/W from the shape
    // rather than assuming, falling back to the input size.
    var maskW = inputSize;
    var maskH = inputSize;
    if (result.shape.length >= 2) {
      maskH = result.shape[result.shape.length - 2];
      maskW = result.shape[result.shape.length - 1];
    }
    if (result.data.length < maskW * maskH) {
      throw MlInferenceException(
        'Unexpected mask output shape ${result.shape}.',
      );
    }
    final mask = Float32List.sublistView(result.data, 0, maskW * maskH);
    return applyMaskAlpha(
      image,
      mask,
      maskW,
      maskH,
      normalizeMask: mode == BgRemoveMode.u2netp,
    );
  }

  /// [removeBackgroundImage] over encoded bytes, returning PNG bytes
  /// (alpha preserved). EXIF orientation is baked in first.
  Future<Uint8List> removeBackgroundPng(
    Uint8List imageBytes, {
    required String modelPath,
    BgRemoveMode mode = BgRemoveMode.u2netp,
  }) async {
    final cut = await removeBackgroundImage(
      _decode(imageBytes),
      modelPath: modelPath,
      mode: mode,
    );
    return img.encodePng(cut);
  }

  // --- Upscale ------------------------------------------------------------

  /// Upscales [image] x4 with Real-ESRGAN at [modelPath], tiled
  /// ([tile] px tiles, [overlap] px context) so memory stays
  /// bounded on large photos. With [outputScale] 2 the x4 result is
  /// area-downscaled to x2 (cleaner than a native x2 model for
  /// print). Alpha, if present, is dropped: output is RGB.
  ///
  /// Note the output is 16x the input pixels at x4 — a 12 MP photo
  /// becomes 192 MP. Callers should cap input size for print use.
  Future<img.Image> upscaleImage(
    img.Image image, {
    required String modelPath,
    int outputScale = 4,
    int tile = 128,
    int overlap = 16,
    MlProgressCallback? onProgress,
  }) async {
    if (outputScale != 2 && outputScale != 4) {
      throw ArgumentError.value(outputScale, 'outputScale', 'Must be 2 or 4.');
    }
    final session = await _sessionFor(modelPath);
    final source = resizeStretchRgb(image, image.width, image.height);
    const modelScale = 4;
    final output = img.Image(
      width: image.width * modelScale,
      height: image.height * modelScale,
      numChannels: 3,
    );
    final plans = computeTiles(
      image.width,
      image.height,
      tile: tile,
      overlap: overlap,
    );
    var done = 0;
    for (final plan in plans) {
      final tileImage = img.copyCrop(
        source,
        x: plan.x,
        y: plan.y,
        width: plan.width,
        height: plan.height,
      );
      final result = await _runFloat(session, imageToNchwUnitRgb(tileImage), [
        1,
        3,
        plan.height,
        plan.width,
      ]);
      final outW = plan.width * modelScale;
      final outH = plan.height * modelScale;
      if (result.data.length < 3 * outW * outH) {
        throw MlInferenceException(
          'Unexpected upscale output shape ${result.shape} for tile '
          '${plan.width}x${plan.height}.',
        );
      }
      pasteTileCore(
        output,
        nchwUnitRgbToImage(result.data, outW, outH),
        plan,
        modelScale,
      );
      done++;
      onProgress?.call(done, plans.length);
    }
    if (outputScale == 2) {
      return img.copyResize(
        output,
        width: image.width * 2,
        height: image.height * 2,
        interpolation: img.Interpolation.average,
      );
    }
    return output;
  }

  /// [upscaleImage] over encoded bytes, returning PNG bytes.
  Future<Uint8List> upscalePng(
    Uint8List imageBytes, {
    required String modelPath,
    int outputScale = 4,
    int tile = 128,
    int overlap = 16,
    MlProgressCallback? onProgress,
  }) async {
    final up = await upscaleImage(
      _decode(imageBytes),
      modelPath: modelPath,
      outputScale: outputScale,
      tile: tile,
      overlap: overlap,
      onProgress: onProgress,
    );
    return img.encodePng(up);
  }

  // --- Urdu OCR -----------------------------------------------------------

  /// Recognizes Urdu/Arabic text in [image].
  ///
  /// [detModelPath] = `ppocrv5-det` pack, [recModelPath] =
  /// `ppocrv5-arabic-rec` pack, [dictPath] = `ppocrv5-arabic-dict`
  /// pack (the official `inference.yml`). Lines come back in
  /// reading order (top-to-bottom, right-to-left within a line).
  ///
  /// Limits: axis-aligned boxes from connected components (see
  /// [detBoxesFromProbMap]); no perspective rectification; no bidi
  /// reordering of the decoded text.
  Future<OcrResult> ocrUrduImage(
    img.Image image, {
    required String detModelPath,
    required String recModelPath,
    required String dictPath,
    double detThreshold = 0.3,
    MlProgressCallback? onProgress,
  }) async {
    final dictFile = File(dictPath);
    if (!await dictFile.exists()) {
      throw MlInferenceException('Dictionary file not found: $dictPath');
    }
    final dict = parseCharacterDict(await dictFile.readAsString());
    final detSession = await _sessionFor(detModelPath);
    final recSession = await _sessionFor(recModelPath);

    final size = detInputSize(image.width, image.height);
    final detInput = resizeStretchRgb(image, size.width, size.height);
    final detResult = await _runFloat(
      detSession,
      imageToNchwNormalized(detInput, bgr: true),
      [1, 3, size.height, size.width],
    );
    var mapW = size.width;
    var mapH = size.height;
    if (detResult.shape.length >= 2) {
      mapH = detResult.shape[detResult.shape.length - 2];
      mapW = detResult.shape[detResult.shape.length - 1];
    }
    if (detResult.data.length < mapW * mapH) {
      throw MlInferenceException(
        'Unexpected detector output shape ${detResult.shape}.',
      );
    }
    final probMap = Float32List.sublistView(detResult.data, 0, mapW * mapH);
    final mapBoxes = detBoxesFromProbMap(
      probMap,
      mapW,
      mapH,
      threshold: detThreshold,
    );
    final imageBoxes = sortBoxesReadingOrder([
      for (final box in mapBoxes)
        scaleBoxToImage(
          box,
          mapWidth: mapW,
          mapHeight: mapH,
          imageWidth: image.width,
          imageHeight: image.height,
        ),
    ]);

    final lines = <OcrLine>[];
    var done = 0;
    for (final box in imageBoxes) {
      final crop = img.copyCrop(
        image,
        x: box.x,
        y: box.y,
        width: box.width,
        height: box.height,
      );
      final recResult = await _runFloat(
        recSession,
        recInputTensor(crop),
        const [1, 3, 48, 320],
      );
      // Output [1, T, C]: derive T and C from the shape.
      if (recResult.shape.length < 2) {
        throw MlInferenceException(
          'Unexpected recognizer output shape ${recResult.shape}.',
        );
      }
      final numClasses = recResult.shape.last;
      final timeSteps = recResult.shape[recResult.shape.length - 2];
      final decoded = ctcGreedyDecode(
        recResult.data,
        timeSteps,
        numClasses,
        dict,
      );
      final text = decoded.text.trim();
      if (text.isNotEmpty) {
        lines.add(OcrLine(text: text, box: box, score: decoded.confidence));
      }
      done++;
      onProgress?.call(done, imageBoxes.length);
    }
    return OcrResult(lines);
  }

  /// [ocrUrduImage] over encoded bytes (EXIF orientation baked in).
  Future<OcrResult> ocrUrdu(
    Uint8List imageBytes, {
    required String detModelPath,
    required String recModelPath,
    required String dictPath,
    double detThreshold = 0.3,
    MlProgressCallback? onProgress,
  }) {
    return ocrUrduImage(
      _decode(imageBytes),
      detModelPath: detModelPath,
      recModelPath: recModelPath,
      dictPath: dictPath,
      detThreshold: detThreshold,
      onProgress: onProgress,
    );
  }
}
