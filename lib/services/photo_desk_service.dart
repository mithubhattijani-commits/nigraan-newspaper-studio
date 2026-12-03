/// Photoshop-style "Photo Desk" core for Nigraan Newspaper Studio.
///
/// Pure Dart on top of `package:image`: no Flutter imports, no I/O, no
/// global state. Every function is top-level and takes/returns plain
/// values (`img.Image`, `Uint8List`, numbers, or the small data classes
/// below), so any of them can run inside `compute()` / an isolate.
///
/// Conventions used across the whole API:
///  * Input images are NEVER mutated; every edit returns a new image.
///  * Output is always 8-bit RGB (3 channels) or RGBA (4 channels, only
///    when the source had an alpha channel). Palette, grayscale and
///    16-bit sources are converted by [normalizePhotoDeskImage].
///  * Slider-style parameters are clamped to their documented range
///    instead of throwing, so UI sliders can pass raw values safely.
///    Structural parameters (sizes, rectangles, print dimensions) throw
///    [ArgumentError] when they cannot produce a valid result.
///  * Colour maths is done in sRGB space (like Photoshop's default
///    8-bit mode), which is what newspaper prepress expects here.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

// ---------------------------------------------------------------------------
// Data classes
// ---------------------------------------------------------------------------

/// Print-quality verdict for an effective-DPI value, tuned for newsprint.
///
/// Newsprint halftones are coarse (typically 85-120 lpi), so 200 DPI is
/// already comfortable and 300 DPI is more than enough; below 120 DPI
/// halftone dots visibly break up on paper.
enum DpiWarning {
  /// >= 300 DPI: print-sharp on any paper.
  excellent,

  /// 200-299 DPI: fully fine for newspaper printing.
  good,

  /// 120-199 DPI: usable, slight softness on newsprint.
  low,

  /// < 120 DPI: will look blurry/pixelated in print.
  tooLow,
}

/// Result of [effectiveDpi]: how sharp a photo will print at a given
/// physical size on the page.
class EffectiveDpi {
  const EffectiveDpi({
    required this.dpiX,
    required this.dpiY,
    required this.printWidthMm,
    required this.printHeightMm,
  });

  /// Horizontal resolution in dots (pixels) per inch.
  final double dpiX;

  /// Vertical resolution in dots (pixels) per inch.
  final double dpiY;

  /// Physical width the photo will occupy on paper, in millimetres.
  final double printWidthMm;

  /// Physical height the photo will occupy on paper, in millimetres.
  final double printHeightMm;

  /// The limiting (lower) of [dpiX] and [dpiY]; this is the number
  /// that decides print sharpness.
  double get dpi => math.min(dpiX, dpiY);

  /// Quality verdict for [dpi]; see [DpiWarning].
  DpiWarning get warning => dpiWarningFor(dpi);

  /// True when the photo is at least newspaper-good (>= 200 DPI).
  bool get isPrintReady => dpi >= 200;

  /// Short Roman-Urdu message the UI can show as-is.
  String get message => switch (warning) {
        DpiWarning.excellent =>
          'Photo print ke liye bohat sharp hai (${dpi.round()} DPI).',
        DpiWarning.good =>
          'Photo newspaper print ke liye theek hai (${dpi.round()} DPI).',
        DpiWarning.low =>
          'Photo thodi dhundli chhapegi (${dpi.round()} DPI). '
              'Box chhota karen ya bari photo lagayen.',
        DpiWarning.tooLow =>
          'Photo print mein bohat dhundli hogi (${dpi.round()} DPI). '
              'Bari photo lagayen ya box chhota karen.',
      };

  @override
  String toString() =>
      'EffectiveDpi(${dpi.toStringAsFixed(1)} DPI, $warning, '
      '${printWidthMm}x$printHeightMm mm)';
}

/// Per-channel + luminance histogram of an image (256 bins each).
class HistogramData {
  const HistogramData({
    required this.red,
    required this.green,
    required this.blue,
    required this.luminance,
    required this.totalPixels,
    required this.meanLuminance,
    required this.medianLuminance,
    required this.shadowClipPercent,
    required this.highlightClipPercent,
  });

  /// Bin counts for the red channel, index = value 0-255.
  final List<int> red;

  /// Bin counts for the green channel, index = value 0-255.
  final List<int> green;

  /// Bin counts for the blue channel, index = value 0-255.
  final List<int> blue;

  /// Bin counts for Rec. 601 luminance, index = value 0-255.
  final List<int> luminance;

  /// Number of pixels counted (width * height).
  final int totalPixels;

  /// Average luminance, 0-255.
  final double meanLuminance;

  /// Median luminance, 0-255.
  final int medianLuminance;

  /// Percentage of pixels crushed to (near) black, luminance <= 2.
  final double shadowClipPercent;

  /// Percentage of pixels blown to (near) white, luminance >= 253.
  final double highlightClipPercent;

  /// Luminance bins scaled to 0.0-1.0 against the tallest bin, ready
  /// to draw as bars in the UI.
  List<double> get normalizedLuminance {
    var peak = 0;
    for (final count in luminance) {
      if (count > peak) peak = count;
    }
    if (peak == 0) return List<double>.filled(256, 0);
    return [for (final count in luminance) count / peak];
  }
}

/// Black/white point + gamma suggested by [autoLevelsSuggestion],
/// ready to pass to [applyLevels].
class AutoLevelsSuggestion {
  const AutoLevelsSuggestion({
    required this.blackPoint,
    required this.whitePoint,
    required this.gamma,
  });

  /// Suggested input black point, 0-254.
  final int blackPoint;

  /// Suggested input white point, blackPoint+1 .. 255.
  final int whitePoint;

  /// Suggested midtone gamma (1.0 = no change).
  final double gamma;

  @override
  String toString() =>
      'AutoLevelsSuggestion(black: $blackPoint, white: $whitePoint, '
      'gamma: ${gamma.toStringAsFixed(2)})';
}

/// Noise-reduction strategy for [reduceNoise].
enum NoiseReductionMode {
  /// Per-channel median filter. Best for salt-and-pepper / sensor
  /// speckle; keeps edges. Slower on big photos.
  median,

  /// Gaussian blur blended back with the original. Faster and softer;
  /// good for mild grain.
  gaussian,
}

/// Channel weights for [grayscaleChannelMix] presets, Photoshop
/// "Black & White" style starting points.
enum GrayMixPreset {
  /// Rec. 601 luminance (0.299 / 0.587 / 0.114). Neutral conversion.
  luminance,

  /// Red-filter look: blue skies go dark, skin goes light.
  redFilter,

  /// Green-filter look: foliage separates, portraits get contrast.
  greenFilter,

  /// Blue-filter look: haze/fog is emphasised, very moody.
  blueFilter,

  /// High-contrast mix favouring red+green, almost no blue.
  highContrast,
}

/// Approximate CMYK ink coverage of a photo at a given print size,
/// from [estimateNewsprintInk]. All coverages are averages over the
/// whole photo area, in percent (0-100 per channel).
class InkEstimate {
  const InkEstimate({
    required this.cyanPercent,
    required this.magentaPercent,
    required this.yellowPercent,
    required this.blackPercent,
    required this.maxTotalInkPercent,
    required this.printWidthMm,
    required this.printHeightMm,
    required this.inkLimitPercent,
  });

  /// Average cyan coverage, 0-100 %.
  final double cyanPercent;

  /// Average magenta coverage, 0-100 %.
  final double magentaPercent;

  /// Average yellow coverage, 0-100 %.
  final double yellowPercent;

  /// Average black (K) coverage, 0-100 %.
  final double blackPercent;

  /// Worst single-pixel total ink (C+M+Y+K), 0-400 %. Newsprint
  /// usually allows about 220-260 % before ink pools / set-off.
  final double maxTotalInkPercent;

  /// Print width used for the volume estimate, mm.
  final double printWidthMm;

  /// Print height used for the volume estimate, mm.
  final double printHeightMm;

  /// Total-ink limit the estimate was judged against, percent.
  final double inkLimitPercent;

  /// Average total ink coverage (C+M+Y+K), 0-400 %.
  double get totalInkPercent =>
      cyanPercent + magentaPercent + yellowPercent + blackPercent;

  /// True when some pixels exceed [inkLimitPercent] total ink, i.e.
  /// shadows may plug up / smear on newsprint.
  bool get exceedsInkLimit => maxTotalInkPercent > inkLimitPercent;

  /// Rough ink volume for ONE printed copy, in millilitres.
  ///
  /// Approximation only: assumes about 1.0 g of ink per m2 at 100 %
  /// coverage of one channel and ink density near 1 g/ml. Real usage
  /// depends on press, paper and dot gain; use for relative costing
  /// ("this full-page photo costs about X per copy"), not accounting.
  double get estimatedInkMlPerCopy {
    final areaM2 = (printWidthMm / 1000) * (printHeightMm / 1000);
    return areaM2 * (totalInkPercent / 100) * 1.0;
  }

  @override
  String toString() =>
      'InkEstimate(C ${cyanPercent.toStringAsFixed(1)}%, '
      'M ${magentaPercent.toStringAsFixed(1)}%, '
      'Y ${yellowPercent.toStringAsFixed(1)}%, '
      'K ${blackPercent.toStringAsFixed(1)}%, '
      'total ${totalInkPercent.toStringAsFixed(1)}%, '
      'max ${maxTotalInkPercent.toStringAsFixed(0)}%)';
}

/// Options for the one-tap newspaper pipeline, [applyNewspaperPreset].
///
/// Plain fields only, so an instance can be sent to an isolate.
class NewspaperPresetOptions {
  const NewspaperPresetOptions({
    this.grayscale = false,
    this.autoWhiteBalance = true,
    this.autoLevels = true,
    this.levelsClipPercent = 0.1,
    this.contrast = 0.08,
    this.saturation = -0.12,
    this.shadowLift = 10,
    this.highlightCap = 244,
    this.targetWidthPx,
    this.targetHeightPx,
    this.allowUpscale = false,
    this.sharpenAmount = 0.7,
    this.sharpenRadius = 2,
  });

  /// Convert to black & white (most newspaper photos). Default keeps
  /// colour; set true for B/W pages.
  final bool grayscale;

  /// Gray-world white-balance correction before levels.
  final bool autoWhiteBalance;

  /// Stretch black/white points from the histogram.
  final bool autoLevels;

  /// Percent of pixels clipped at each end by auto levels.
  final double levelsClipPercent;

  /// Extra contrast, -1..1 (newsprint dot gain flattens photos, so a
  /// small boost is the default).
  final double contrast;

  /// Saturation change, -1..1. Slightly negative by default because
  /// newsprint cannot hold fully saturated colour.
  final double saturation;

  /// Output black floor 0-60: shadows are lifted to this value so
  /// they do not plug solid on newsprint.
  final int shadowLift;

  /// Output white ceiling 180-255: highlights are capped here so a
  /// minimum halftone dot survives instead of blowing to paper white.
  final int highlightCap;

  /// Optional final width in pixels (e.g. from
  /// [requiredPixelsForPrint]). Height scales with aspect unless
  /// [targetHeightPx] is also given.
  final int? targetWidthPx;

  /// Optional final height in pixels; see [targetWidthPx].
  final int? targetHeightPx;

  /// Allow enlarging to the target size. Off by default: upscaling
  /// adds no detail and only bloats the PDF.
  final bool allowUpscale;

  /// Unsharp-mask amount applied LAST (after any resize), 0-3.
  /// 0 disables sharpening.
  final double sharpenAmount;

  /// Unsharp-mask radius in pixels, 1-10.
  final int sharpenRadius;
}

/// Image plus the print report produced by
/// [applyNewspaperPresetWithReport].
class NewspaperPresetResult {
  const NewspaperPresetResult({
    required this.image,
    required this.histogram,
    required this.ink,
    required this.dpi,
  });

  /// The processed photo.
  final img.Image image;

  /// Histogram of the processed photo.
  final HistogramData histogram;

  /// Ink estimate of the processed photo at the requested print size.
  final InkEstimate ink;

  /// Effective DPI of the processed photo at the requested print size.
  final EffectiveDpi dpi;
}

// ---------------------------------------------------------------------------
// Internal helpers
// ---------------------------------------------------------------------------

int _clamp255(num v) => v.round().clamp(0, 255).toInt();

double _clampRange(num v, double lo, double hi) =>
    v.toDouble().clamp(lo, hi).toDouble();

/// Rec. 601 luminance of an 8-bit RGB triple, 0-255.
double _luma(num r, num g, num b) => 0.299 * r + 0.587 * g + 0.114 * b;

/// Applies [fn] to every pixel of a normalized copy of [src] and
/// returns the copy. Alpha is preserved untouched.
img.Image _mapPixels(
  img.Image src,
  (int, int, int) Function(int r, int g, int b) fn,
) {
  final out = normalizePhotoDeskImage(src);
  for (final p in out) {
    final (r, g, b) = fn(p.r.toInt(), p.g.toInt(), p.b.toInt());
    p.setRgb(r, g, b);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Decode / encode / normalize
// ---------------------------------------------------------------------------

/// Decodes JPEG/PNG/etc. bytes and bakes EXIF orientation into the
/// pixels, so every later edit works on the photo as the user sees it.
/// Returns null when the bytes are not a decodable image.
img.Image? decodePhotoDeskImage(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  return normalizePhotoDeskImage(img.bakeOrientation(decoded));
}

/// Encodes as JPEG. [quality] is clamped to 1-100 (92 is a good
/// newspaper-photo default: visually clean, small file).
Uint8List encodePhotoDeskJpg(img.Image image, {int quality = 92}) =>
    img.encodeJpg(normalizePhotoDeskImage(image),
        quality: quality.clamp(1, 100).toInt());

/// Encodes as PNG (lossless; use for graphics/borders, not photos).
Uint8List encodePhotoDeskPng(img.Image image) =>
    img.encodePng(normalizePhotoDeskImage(image));

/// Returns a fresh 8-bit RGB/RGBA copy of [src].
///
/// Palette, grayscale, gray+alpha and 16-bit sources are converted;
/// an alpha channel is kept only when the source had one. This is the
/// normalisation every other function in this file applies first, and
/// it is also why inputs are never mutated.
img.Image normalizePhotoDeskImage(img.Image src) {
  final hasAlpha = src.numChannels == 2 || src.numChannels == 4;
  if (!src.hasPalette &&
      src.format == img.Format.uint8 &&
      (src.numChannels == 3 || src.numChannels == 4)) {
    return img.Image.from(src);
  }
  final out = img.Image(
    width: src.width,
    height: src.height,
    numChannels: hasAlpha ? 4 : 3,
  );
  for (final p in src) {
    final int r;
    final int g;
    final int b;
    if (src.numChannels <= 2) {
      // rNormalized, NOT luminanceNormalized: the latter is linear-light
      // luminance and would darken the gray value (77 -> 23).
      final v = _clamp255(p.rNormalized * 255);
      r = v;
      g = v;
      b = v;
    } else {
      r = _clamp255(p.rNormalized * 255);
      g = _clamp255(p.gNormalized * 255);
      b = _clamp255(p.bNormalized * 255);
    }
    if (hasAlpha) {
      out.setPixelRgba(p.x, p.y, r, g, b, _clamp255(p.aNormalized * 255));
    } else {
      out.setPixelRgb(p.x, p.y, r, g, b);
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// Crop / straighten / rotate
// ---------------------------------------------------------------------------

/// Crops to the pixel rectangle ([x], [y], [width], [height]).
///
/// The rectangle is intersected with the image bounds, so partially
/// off-image rectangles are trimmed instead of failing. Throws
/// [ArgumentError] when nothing of the rectangle lies inside the
/// image or width/height are not positive.
img.Image cropPhoto(
  img.Image src, {
  required int x,
  required int y,
  required int width,
  required int height,
}) {
  if (width <= 0 || height <= 0) {
    throw ArgumentError('Crop width/height must be positive.');
  }
  final left = math.max(0, x);
  final top = math.max(0, y);
  final right = math.min(src.width, x + width);
  final bottom = math.min(src.height, y + height);
  if (right <= left || bottom <= top) {
    throw ArgumentError('Crop rectangle lies outside the image.');
  }
  return normalizePhotoDeskImage(img.copyCrop(
    normalizePhotoDeskImage(src),
    x: left,
    y: top,
    width: right - left,
    height: bottom - top,
  ));
}

/// Crops using fractions of the image size (0.0-1.0), the natural
/// form for a UI crop overlay. [left]/[top] are the top-left corner,
/// [width]/[height] the size, all as fractions. Values are clamped
/// into the image; a zero-area result throws [ArgumentError].
img.Image cropPhotoNormalized(
  img.Image src, {
  required double left,
  required double top,
  required double width,
  required double height,
}) {
  final l = _clampRange(left, 0, 1);
  final t = _clampRange(top, 0, 1);
  final w = _clampRange(width, 0, 1 - l);
  final h = _clampRange(height, 0, 1 - t);
  if (w <= 0 || h <= 0) {
    throw ArgumentError('Normalized crop has no area inside the image.');
  }
  return cropPhoto(
    src,
    x: (l * src.width).round(),
    y: (t * src.height).round(),
    width: math.max(1, (w * src.width).round()),
    height: math.max(1, (h * src.height).round()),
  );
}

/// Largest centred crop with the given [aspectRatio] (width / height,
/// e.g. 3/2 for a classic newspaper photo, 1 for square).
///
/// [focusX]/[focusY] (0.0-1.0) move the crop window toward that part
/// of the photo: 0.5/0.5 is centred, 0.5/0.0 keeps the top (faces).
img.Image cropPhotoToAspect(
  img.Image src, {
  required double aspectRatio,
  double focusX = 0.5,
  double focusY = 0.5,
}) {
  if (aspectRatio <= 0) {
    throw ArgumentError('aspectRatio must be positive.');
  }
  final current = src.width / src.height;
  final int cropW;
  final int cropH;
  if (current > aspectRatio) {
    cropH = src.height;
    cropW = math.max(1, (src.height * aspectRatio).round());
  } else {
    cropW = src.width;
    cropH = math.max(1, (src.width / aspectRatio).round());
  }
  final fx = _clampRange(focusX, 0, 1);
  final fy = _clampRange(focusY, 0, 1);
  return cropPhoto(
    src,
    x: ((src.width - cropW) * fx).round(),
    y: ((src.height - cropH) * fy).round(),
    width: cropW,
    height: cropH,
  );
}

/// Rotates by [angleDegrees] (positive = clockwise, Photoshop
/// convention as implemented by `package:image`). The canvas grows to
/// fit the rotated photo; exposed corners are transparent black
/// (alpha 0 when the source has alpha). For horizon fixing use
/// [straightenPhoto], which also crops the empty corners away.
img.Image rotatePhoto(img.Image src, double angleDegrees) {
  if (angleDegrees % 360 == 0) return normalizePhotoDeskImage(src);
  return normalizePhotoDeskImage(img.copyRotate(
    normalizePhotoDeskImage(src),
    angle: angleDegrees,
    interpolation: img.Interpolation.linear,
  ));
}

/// Straightens a tilted photo by [angleDegrees] (small angles, e.g.
/// -5..5, are the intended use) and centre-crops to the largest
/// rectangle of the original aspect ratio that contains no empty
/// corners. Set [cropEmptyCorners] false to keep the full rotated
/// canvas (same as [rotatePhoto]).
img.Image straightenPhoto(
  img.Image src,
  double angleDegrees, {
  bool cropEmptyCorners = true,
}) {
  final rotated = rotatePhoto(src, angleDegrees);
  if (!cropEmptyCorners) return rotated;
  // Reduce to a residual tilt in (-45, 45] plus whole quarter turns.
  // (Dart's % is always positive: -3 % 90 == 87, not -3.)
  var tilt = angleDegrees % 90;
  if (tilt > 45) tilt -= 90;
  if (tilt == 0) return rotated;
  final quarterTurns = ((angleDegrees - tilt) / 90).round();
  // Largest same-aspect rectangle whose rotated corners still lie
  // inside the original frame: scale s must satisfy both
  //   s*(w*cos + h*sin) <= w   and   s*(w*sin + h*cos) <= h.
  // An odd number of quarter turns swaps the target aspect.
  final rad = tilt.abs() * math.pi / 180;
  final cosA = math.cos(rad);
  final sinA = math.sin(rad);
  final w = (quarterTurns.isOdd ? src.height : src.width).toDouble();
  final h = (quarterTurns.isOdd ? src.width : src.height).toDouble();
  final s = math.min(w / (w * cosA + h * sinA), h / (w * sinA + h * cosA));
  final cropW = math.max(1, (w * s).floor());
  final cropH = math.max(1, (h * s).floor());
  return cropPhoto(
    rotated,
    x: (rotated.width - cropW) ~/ 2,
    y: (rotated.height - cropH) ~/ 2,
    width: cropW,
    height: cropH,
  );
}

/// Photoshop crop-tool flow in one call: straighten by
/// [straightenDegrees] first, then crop to the normalized rectangle
/// ([left], [top], [width], [height] fractions of the straightened
/// photo). Either step may be skipped (0 degrees / full frame).
img.Image cropAndStraightenPhoto(
  img.Image src, {
  double straightenDegrees = 0,
  double left = 0,
  double top = 0,
  double width = 1,
  double height = 1,
}) {
  var out = straightenDegrees == 0
      ? normalizePhotoDeskImage(src)
      : straightenPhoto(src, straightenDegrees);
  if (left != 0 || top != 0 || width != 1 || height != 1) {
    out = cropPhotoNormalized(out,
        left: left, top: top, width: width, height: height);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Resize + print size / DPI
// ---------------------------------------------------------------------------

/// Resizes to [width] and/or [height] pixels.
///
/// With only one dimension given, the other scales to keep the aspect
/// ratio. With both given and [maintainAspect] true (default), the
/// photo fits INSIDE the box; with false it is stretched to exactly
/// the box. Downscaling uses area averaging (clean newspaper
/// thumbnails), upscaling uses cubic interpolation.
img.Image resizePhoto(
  img.Image src, {
  int? width,
  int? height,
  bool maintainAspect = true,
}) {
  if (width == null && height == null) {
    throw ArgumentError('Give at least one of width / height.');
  }
  if ((width != null && width <= 0) || (height != null && height <= 0)) {
    throw ArgumentError('Resize width/height must be positive.');
  }
  final downscale =
      (width == null || width <= src.width) &&
          (height == null || height <= src.height);
  return normalizePhotoDeskImage(img.copyResize(
    normalizePhotoDeskImage(src),
    width: width,
    height: height,
    maintainAspect: maintainAspect,
    interpolation:
        downscale ? img.Interpolation.average : img.Interpolation.cubic,
  ));
}

/// Scales down (never up, unless [allowUpscale]) so the photo fits
/// inside [maxWidth] x [maxHeight] pixels, aspect preserved. A photo
/// that already fits is returned as an unchanged copy.
img.Image resizePhotoToFit(
  img.Image src, {
  required int maxWidth,
  required int maxHeight,
  bool allowUpscale = false,
}) {
  if (maxWidth <= 0 || maxHeight <= 0) {
    throw ArgumentError('maxWidth/maxHeight must be positive.');
  }
  final scale = math.min(maxWidth / src.width, maxHeight / src.height);
  if (scale >= 1 && !allowUpscale) return normalizePhotoDeskImage(src);
  return resizePhoto(
    src,
    width: math.max(1, (src.width * scale).round()),
    height: math.max(1, (src.height * scale).round()),
    maintainAspect: false,
  );
}

/// Pixels needed to print [printMm] millimetres at [dpi]
/// (e.g. 100 mm at 300 DPI = 1181 px). Rounds up so the print never
/// falls below the requested DPI.
int requiredPixelsForPrint({required double printMm, double dpi = 300}) {
  if (printMm <= 0 || dpi <= 0) {
    throw ArgumentError('printMm and dpi must be positive.');
  }
  return (printMm / 25.4 * dpi).ceil();
}

/// Resizes a photo for a physical print box: the long edge is scaled
/// to exactly cover [printWidthMm] (and [printHeightMm] when given)
/// at [dpi], aspect preserved. Downscale-only unless [allowUpscale];
/// a photo with fewer pixels than needed is returned unchanged (see
/// [effectiveDpi] for the warning to show the user in that case).
img.Image resizePhotoForPrint(
  img.Image src, {
  required double printWidthMm,
  double? printHeightMm,
  double dpi = 300,
  bool allowUpscale = false,
}) {
  final targetW = requiredPixelsForPrint(printMm: printWidthMm, dpi: dpi);
  final targetH = printHeightMm == null
      ? null
      : requiredPixelsForPrint(printMm: printHeightMm, dpi: dpi);
  // Scale so BOTH dimensions reach the target (cover), aspect kept.
  var scale = targetW / src.width;
  if (targetH != null) scale = math.max(scale, targetH / src.height);
  if (scale >= 1 && !allowUpscale) return normalizePhotoDeskImage(src);
  if ((scale - 1).abs() < 0.001) return normalizePhotoDeskImage(src);
  return resizePhoto(
    src,
    width: math.max(1, (src.width * scale).round()),
    height: math.max(1, (src.height * scale).round()),
    maintainAspect: false,
  );
}

/// Quality verdict for a DPI value; see [DpiWarning] for thresholds.
DpiWarning dpiWarningFor(double dpi) {
  if (dpi >= 300) return DpiWarning.excellent;
  if (dpi >= 200) return DpiWarning.good;
  if (dpi >= 120) return DpiWarning.low;
  return DpiWarning.tooLow;
}

/// Effective print resolution of a [pixelWidth] x [pixelHeight] photo
/// placed at [printWidthMm] x [printHeightMm] on paper.
///
/// This is the number the UI should warn on: a 1200 px photo in a
/// 100 mm box is 305 DPI (excellent), the same photo stretched over
/// 250 mm is only 122 DPI (low).
EffectiveDpi effectiveDpi({
  required int pixelWidth,
  required int pixelHeight,
  required double printWidthMm,
  required double printHeightMm,
}) {
  if (pixelWidth <= 0 || pixelHeight <= 0) {
    throw ArgumentError('Pixel dimensions must be positive.');
  }
  if (printWidthMm <= 0 || printHeightMm <= 0) {
    throw ArgumentError('Print dimensions must be positive.');
  }
  return EffectiveDpi(
    dpiX: pixelWidth / (printWidthMm / 25.4),
    dpiY: pixelHeight / (printHeightMm / 25.4),
    printWidthMm: printWidthMm,
    printHeightMm: printHeightMm,
  );
}

/// Convenience wrapper: [effectiveDpi] for an image object.
EffectiveDpi effectiveDpiForImage(
  img.Image image, {
  required double printWidthMm,
  required double printHeightMm,
}) =>
    effectiveDpi(
      pixelWidth: image.width,
      pixelHeight: image.height,
      printWidthMm: printWidthMm,
      printHeightMm: printHeightMm,
    );

// ---------------------------------------------------------------------------
// Histogram + levels
// ---------------------------------------------------------------------------

/// Computes the 256-bin red/green/blue/luminance histogram plus
/// mean/median luminance and shadow/highlight clipping percentages.
HistogramData histogramPhoto(img.Image src) {
  final image = normalizePhotoDeskImage(src);
  final red = List<int>.filled(256, 0);
  final green = List<int>.filled(256, 0);
  final blue = List<int>.filled(256, 0);
  final luminance = List<int>.filled(256, 0);
  var sum = 0.0;
  for (final p in image) {
    final r = p.r.toInt();
    final g = p.g.toInt();
    final b = p.b.toInt();
    red[r]++;
    green[g]++;
    blue[b]++;
    final y = _clamp255(_luma(r, g, b));
    luminance[y]++;
    sum += y;
  }
  final total = image.width * image.height;
  var cumulative = 0;
  var median = 255;
  for (var i = 0; i < 256; i++) {
    cumulative += luminance[i];
    if (cumulative >= (total + 1) ~/ 2) {
      median = i;
      break;
    }
  }
  var shadow = 0;
  var highlight = 0;
  for (var i = 0; i <= 2; i++) {
    shadow += luminance[i];
  }
  for (var i = 253; i < 256; i++) {
    highlight += luminance[i];
  }
  return HistogramData(
    red: red,
    green: green,
    blue: blue,
    luminance: luminance,
    totalPixels: total,
    meanLuminance: total == 0 ? 0 : sum / total,
    medianLuminance: median,
    shadowClipPercent: total == 0 ? 0 : shadow * 100 / total,
    highlightClipPercent: total == 0 ? 0 : highlight * 100 / total,
  );
}

/// Suggests levels from the luminance histogram, Photoshop
/// "Auto Levels" style: the black/white points are placed where
/// [clipPercent] of pixels fall outside them at each end, and gamma
/// is chosen to move the median toward middle gray (clamped to a
/// sane 0.6-1.8 so flat photos are not destroyed).
AutoLevelsSuggestion autoLevelsSuggestion(
  img.Image src, {
  double clipPercent = 0.1,
}) {
  final hist = histogramPhoto(src);
  final clip = _clampRange(clipPercent, 0, 10);
  final clipCount = hist.totalPixels * clip / 100;
  var black = 0;
  var cumulative = 0;
  for (var i = 0; i < 256; i++) {
    cumulative += hist.luminance[i];
    if (cumulative > clipCount) {
      black = i;
      break;
    }
  }
  var white = 255;
  cumulative = 0;
  for (var i = 255; i >= 0; i--) {
    cumulative += hist.luminance[i];
    if (cumulative > clipCount) {
      white = i;
      break;
    }
  }
  if (white <= black) {
    // Flat/single-tone image: nothing safe to stretch.
    return const AutoLevelsSuggestion(blackPoint: 0, whitePoint: 255, gamma: 1);
  }
  // Gamma that maps the (stretched) median to 0.5.
  final medianNorm =
      ((hist.medianLuminance - black) / (white - black)).clamp(0.02, 0.98);
  var gamma = 1.0;
  if (medianNorm != 0.5) {
    gamma = (math.log(0.5) / math.log(medianNorm)).clamp(0.6, 1.8).toDouble();
    // applyLevels uses value^(1/gamma), so invert: a dark median
    // (medianNorm < 0.5) must yield gamma > 1 to brighten midtones.
    gamma = 1 / gamma;
    gamma = gamma.clamp(0.6, 1.8).toDouble();
  }
  return AutoLevelsSuggestion(
    blackPoint: black,
    whitePoint: white,
    gamma: gamma,
  );
}

/// Photoshop Levels: input [blackPoint]/[whitePoint] (0-255) are
/// remapped to [outputBlack]/[outputWhite], with midtone [gamma]
/// (1.0 = none, > 1 brightens midtones, < 1 darkens them).
///
/// The same lookup table is applied to all three channels, so hue is
/// preserved. Invalid point ordering throws [ArgumentError].
img.Image applyLevels(
  img.Image src, {
  int blackPoint = 0,
  int whitePoint = 255,
  double gamma = 1.0,
  int outputBlack = 0,
  int outputWhite = 255,
}) {
  if (blackPoint < 0 || whitePoint > 255 || whitePoint <= blackPoint) {
    throw ArgumentError(
        'Need 0 <= blackPoint < whitePoint <= 255.');
  }
  if (outputBlack < 0 || outputWhite > 255 || outputWhite < outputBlack) {
    throw ArgumentError(
        'Need 0 <= outputBlack <= outputWhite <= 255.');
  }
  final g = _clampRange(gamma, 0.1, 10);
  final lut = List<int>.generate(256, (i) {
    var t = (i - blackPoint) / (whitePoint - blackPoint);
    t = t.clamp(0.0, 1.0).toDouble();
    t = math.pow(t, 1 / g).toDouble();
    return _clamp255(outputBlack + t * (outputWhite - outputBlack));
  });
  return _mapPixels(src, (r, g2, b) => (lut[r], lut[g2], lut[b]));
}

// ---------------------------------------------------------------------------
// Tone + colour adjustments (all slider ranges clamped)
// ---------------------------------------------------------------------------

/// Brightness / contrast / exposure in one pass, Photoshop
/// "Brightness/Contrast" + Camera-Raw exposure style.
///
///  * [exposureStops]: -3..+3 EV; multiplies light by 2^stops.
///  * [brightness]: -1..+1; additive shift of up to +/-128 levels,
///    applied after exposure.
///  * [contrast]: -1..+1; 0 = none, positive stretches values away
///    from middle gray (128), negative flattens toward it.
img.Image adjustBrightnessContrastExposure(
  img.Image src, {
  double brightness = 0,
  double contrast = 0,
  double exposureStops = 0,
}) {
  final bright = _clampRange(brightness, -1, 1) * 128;
  final c = _clampRange(contrast, -1, 1);
  // Classic contrast factor; c = 1 would divide by zero, so cap it.
  final factor = c >= 0
      ? (1 + c) / (1 - math.min(c, 0.99))
      : 1 + c;
  final exposure = math.pow(2, _clampRange(exposureStops, -3, 3)).toDouble();
  int adjust(int v) {
    var x = v * exposure + bright;
    x = (x - 128) * factor + 128;
    return _clamp255(x);
  }

  return _mapPixels(src, (r, g, b) => (adjust(r), adjust(g), adjust(b)));
}

/// Manual white balance, Camera-Raw style sliders.
///
///  * [temperature]: -1 (cool/blue) .. +1 (warm/yellow).
///  * [tint]: -1 (green) .. +1 (magenta).
///
/// Implemented as per-channel gains around the green channel, the
/// standard approximation for an 8-bit sRGB photo.
img.Image adjustWhiteBalance(
  img.Image src, {
  double temperature = 0,
  double tint = 0,
}) {
  final temp = _clampRange(temperature, -1, 1);
  final tn = _clampRange(tint, -1, 1);
  final rGain = 1 + 0.28 * temp + 0.10 * tn;
  final gGain = 1 - 0.14 * tn;
  final bGain = 1 - 0.28 * temp + 0.10 * tn;
  return _mapPixels(
    src,
    (r, g, b) => (_clamp255(r * rGain), _clamp255(g * gGain),
        _clamp255(b * bGain)),
  );
}

/// Automatic white balance by the gray-world assumption: channel
/// gains are chosen so the average colour becomes neutral gray.
/// Gains are clamped to 0.5-2.0 so a photo of, say, a green field is
/// corrected, not turned magenta. Already-neutral photos are
/// returned (almost) unchanged.
img.Image autoWhiteBalance(img.Image src) {
  final image = normalizePhotoDeskImage(src);
  var sumR = 0.0;
  var sumG = 0.0;
  var sumB = 0.0;
  for (final p in image) {
    sumR += p.r;
    sumG += p.g;
    sumB += p.b;
  }
  final count = image.width * image.height;
  if (count == 0) return image;
  final meanR = sumR / count;
  final meanG = sumG / count;
  final meanB = sumB / count;
  final gray = (meanR + meanG + meanB) / 3;
  double gain(double mean) =>
      mean <= 0 ? 1 : (gray / mean).clamp(0.5, 2.0).toDouble();
  final rGain = gain(meanR);
  final gGain = gain(meanG);
  final bGain = gain(meanB);
  return _mapPixels(
    image,
    (r, g, b) => (_clamp255(r * rGain), _clamp255(g * gGain),
        _clamp255(b * bGain)),
  );
}

/// Saturation + vibrance, Photoshop style.
///
///  * [saturation]: -1 (full grayscale) .. +1 (double saturation),
///    applied uniformly.
///  * [vibrance]: -1..+1; boosts muted colours more than already
///    saturated ones (and protects skin tones from clipping), which
///    is exactly how Photoshop's vibrance behaves approximately.
img.Image adjustSaturationVibrance(
  img.Image src, {
  double saturation = 0,
  double vibrance = 0,
}) {
  final sat = _clampRange(saturation, -1, 1);
  final vib = _clampRange(vibrance, -1, 1);
  return _mapPixels(src, (r, g, b) {
    final gray = _luma(r, g, b);
    final mx = math.max(r, math.max(g, b)).toDouble();
    final mn = math.min(r, math.min(g, b)).toDouble();
    // Current saturation 0 (gray) .. 1 (pure colour).
    final currentSat = mx <= 0 ? 0.0 : (mx - mn) / mx;
    final factor = (1 + sat) * (1 + vib * (1 - currentSat));
    return (
      _clamp255(gray + (r - gray) * factor),
      _clamp255(gray + (g - gray) * factor),
      _clamp255(gray + (b - gray) * factor),
    );
  });
}

/// Black & white conversion by channel mixing, Photoshop
/// "Black & White" / Channel Mixer style: each output pixel is
/// `red*R + green*G + blue*B`.
///
/// With [normalizeWeights] (default) the weights are scaled to sum
/// to 1 so overall brightness is preserved; turn it off for raw
/// mixer behaviour (weights summing above 1 brighten and may clip).
img.Image grayscaleChannelMix(
  img.Image src, {
  double red = 0.299,
  double green = 0.587,
  double blue = 0.114,
  bool normalizeWeights = true,
}) {
  var wr = red;
  var wg = green;
  var wb = blue;
  final sum = wr + wg + wb;
  if (normalizeWeights) {
    if (sum == 0) {
      throw ArgumentError('Channel weights must not sum to zero.');
    }
    wr /= sum;
    wg /= sum;
    wb /= sum;
  }
  return _mapPixels(src, (r, g, b) {
    final v = _clamp255(wr * r + wg * g + wb * b);
    return (v, v, v);
  });
}

/// [grayscaleChannelMix] with a ready-made [GrayMixPreset].
img.Image grayscalePreset(img.Image src, GrayMixPreset preset) {
  final (r, g, b) = switch (preset) {
    GrayMixPreset.luminance => (0.299, 0.587, 0.114),
    GrayMixPreset.redFilter => (0.70, 0.25, 0.05),
    GrayMixPreset.greenFilter => (0.20, 0.70, 0.10),
    GrayMixPreset.blueFilter => (0.10, 0.25, 0.65),
    GrayMixPreset.highContrast => (0.55, 0.50, -0.05),
  };
  return grayscaleChannelMix(src, red: r, green: g, blue: b);
}

// ---------------------------------------------------------------------------
// Sharpen / noise / blur / pixelate
// ---------------------------------------------------------------------------

/// Gaussian blur of a normalized image; alpha is copied unchanged.
///
/// Implemented here instead of `img.gaussianBlur`, whose separable
/// passes truncate to 8-bit between passes and darken flat areas by
/// about 2 levels (flat 80 -> 78), which would make unsharp masking
/// brighten flat skin/sky. Small radii use an exact separable
/// gaussian kernel (sigma = 2*radius/3); larger radii use three
/// sliding-window box blurs, the standard O(1)-per-pixel gaussian
/// approximation, so a radius-50 privacy blur stays fast on a
/// full-size phone photo.
img.Image _gaussianBlurImage(img.Image src, int radius) {
  final image = normalizePhotoDeskImage(src);
  if (radius <= 0) return image;
  final w = image.width;
  final h = image.height;
  var buffer = Uint8List(w * h * 3);
  var i = 0;
  for (final p in image) {
    buffer[i++] = p.r.toInt();
    buffer[i++] = p.g.toInt();
    buffer[i++] = p.b.toInt();
  }
  if (radius <= 3) {
    final sigma = radius * 2 / 3;
    final kernel = List<double>.generate(2 * radius + 1, (k) {
      final d = k - radius;
      return math.exp(-(d * d) / (2 * sigma * sigma));
    });
    final kernelSum = kernel.fold<double>(0, (a, b) => a + b);
    for (var k = 0; k < kernel.length; k++) {
      kernel[k] /= kernelSum;
    }
    buffer = _convolveSeparable(buffer, w, h, kernel, radius);
  } else {
    // Box radius whose 3-pass variance matches sigma = 2*radius/3:
    // 3 boxes of radius b have sigma = sqrt(b*(b+1)).
    final sigma = radius * 2 / 3;
    final boxRadius =
        math.max(1, ((math.sqrt(1 + 4 * sigma * sigma) - 1) / 2).round());
    for (var pass = 0; pass < 3; pass++) {
      buffer = _boxBlurSeparable(buffer, w, h, boxRadius);
    }
  }
  final out = normalizePhotoDeskImage(src);
  i = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      out.setPixelRgb(x, y, buffer[i], buffer[i + 1], buffer[i + 2]);
      i += 3;
    }
  }
  return out;
}

/// Separable convolution of an interleaved RGB buffer with a
/// symmetric [kernel] of the given [radius]; edges are clamped.
/// The intermediate pass is float, so flat areas stay exact.
Uint8List _convolveSeparable(
    Uint8List src, int w, int h, List<double> kernel, int radius) {
  final tmp = Float32List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var r = 0.0, g = 0.0, b = 0.0;
      for (var k = -radius; k <= radius; k++) {
        final xx = (x + k).clamp(0, w - 1).toInt();
        final idx = (y * w + xx) * 3;
        final weight = kernel[k + radius];
        r += src[idx] * weight;
        g += src[idx + 1] * weight;
        b += src[idx + 2] * weight;
      }
      final o = (y * w + x) * 3;
      tmp[o] = r;
      tmp[o + 1] = g;
      tmp[o + 2] = b;
    }
  }
  final out = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var r = 0.0, g = 0.0, b = 0.0;
      for (var k = -radius; k <= radius; k++) {
        final yy = (y + k).clamp(0, h - 1).toInt();
        final idx = (yy * w + x) * 3;
        final weight = kernel[k + radius];
        r += tmp[idx] * weight;
        g += tmp[idx + 1] * weight;
        b += tmp[idx + 2] * weight;
      }
      final o = (y * w + x) * 3;
      out[o] = _clamp255(r);
      out[o + 1] = _clamp255(g);
      out[o + 2] = _clamp255(b);
    }
  }
  return out;
}

/// One separable box blur (horizontal + vertical sliding window) of
/// an interleaved RGB buffer; edges are clamped. O(1) per pixel.
Uint8List _boxBlurSeparable(Uint8List src, int w, int h, int radius) {
  final window = 2 * radius + 1;
  final tmp = Uint8List(w * h * 3);
  // Horizontal pass.
  for (var y = 0; y < h; y++) {
    var sumR = 0, sumG = 0, sumB = 0;
    for (var k = -radius; k <= radius; k++) {
      final idx = (y * w + k.clamp(0, w - 1).toInt()) * 3;
      sumR += src[idx];
      sumG += src[idx + 1];
      sumB += src[idx + 2];
    }
    for (var x = 0; x < w; x++) {
      final o = (y * w + x) * 3;
      tmp[o] = (sumR / window).round();
      tmp[o + 1] = (sumG / window).round();
      tmp[o + 2] = (sumB / window).round();
      final outIdx = (y * w + (x - radius).clamp(0, w - 1).toInt()) * 3;
      final inIdx = (y * w + (x + radius + 1).clamp(0, w - 1).toInt()) * 3;
      sumR += src[inIdx] - src[outIdx];
      sumG += src[inIdx + 1] - src[outIdx + 1];
      sumB += src[inIdx + 2] - src[outIdx + 2];
    }
  }
  // Vertical pass.
  final out = Uint8List(w * h * 3);
  for (var x = 0; x < w; x++) {
    var sumR = 0, sumG = 0, sumB = 0;
    for (var k = -radius; k <= radius; k++) {
      final idx = (k.clamp(0, h - 1).toInt() * w + x) * 3;
      sumR += tmp[idx];
      sumG += tmp[idx + 1];
      sumB += tmp[idx + 2];
    }
    for (var y = 0; y < h; y++) {
      final o = (y * w + x) * 3;
      out[o] = (sumR / window).round();
      out[o + 1] = (sumG / window).round();
      out[o + 2] = (sumB / window).round();
      final outIdx = ((y - radius).clamp(0, h - 1).toInt() * w + x) * 3;
      final inIdx = ((y + radius + 1).clamp(0, h - 1).toInt() * w + x) * 3;
      sumR += tmp[inIdx] - tmp[outIdx];
      sumG += tmp[inIdx + 1] - tmp[outIdx + 1];
      sumB += tmp[inIdx + 2] - tmp[outIdx + 2];
    }
  }
  return out;
}

/// Unsharp-mask sharpening, Photoshop "Unsharp Mask" style:
/// `out = original + (original - blurred) * amount`.
///
///  * [radius]: blur radius in pixels, 1-10 (1-2 for print photos).
///  * [amount]: strength 0-3 (0.5-1.0 typical for newsprint, where
///    halftone screening softens edges).
///  * [threshold]: 0-255; per-channel differences at or below this
///    are left alone, so flat skin/sky does not get gritty.
img.Image sharpenUnsharpMask(
  img.Image src, {
  int radius = 2,
  double amount = 1.0,
  int threshold = 0,
}) {
  final original = normalizePhotoDeskImage(src);
  final amt = _clampRange(amount, 0, 3);
  if (amt == 0) return original;
  final blurred =
      _gaussianBlurImage(src, radius.clamp(1, 10).toInt());
  final thr = threshold.clamp(0, 255).toInt();
  int sharpen(int orig, int blur) {
    final diff = orig - blur;
    if (diff.abs() <= thr) return orig;
    return _clamp255(orig + diff * amt);
  }

  final out = normalizePhotoDeskImage(src);
  for (var y = 0; y < out.height; y++) {
    for (var x = 0; x < out.width; x++) {
      final o = original.getPixel(x, y);
      final bl = blurred.getPixel(x, y);
      out.setPixelRgb(
        x,
        y,
        sharpen(o.r.toInt(), bl.r.toInt()),
        sharpen(o.g.toInt(), bl.g.toInt()),
        sharpen(o.b.toInt(), bl.b.toInt()),
      );
    }
  }
  return out;
}

/// Noise reduction.
///
///  * [mode]: [NoiseReductionMode.median] (edge-preserving, kills
///    speckle) or [NoiseReductionMode.gaussian] (soft blend).
///  * [radius]: window/blur radius 1-3 for median (window is
///    (2*radius+1)^2), 1-10 for gaussian.
///  * [strength]: 0-1 blend of the cleaned result over the original;
///    1 = full effect, lower keeps some natural grain/detail.
img.Image reduceNoise(
  img.Image src, {
  NoiseReductionMode mode = NoiseReductionMode.median,
  int radius = 1,
  double strength = 1.0,
}) {
  final original = normalizePhotoDeskImage(src);
  final s = _clampRange(strength, 0, 1);
  if (s == 0) return original;
  final img.Image cleaned;
  if (mode == NoiseReductionMode.gaussian) {
    cleaned = _gaussianBlurImage(src, radius.clamp(1, 10).toInt());
  } else {
    final r = radius.clamp(1, 3).toInt();
    cleaned = normalizePhotoDeskImage(src);
    final windowR = <int>[];
    final windowG = <int>[];
    final windowB = <int>[];
    for (var y = 0; y < original.height; y++) {
      for (var x = 0; x < original.width; x++) {
        windowR.clear();
        windowG.clear();
        windowB.clear();
        for (var dy = -r; dy <= r; dy++) {
          final yy = (y + dy).clamp(0, original.height - 1).toInt();
          for (var dx = -r; dx <= r; dx++) {
            final xx = (x + dx).clamp(0, original.width - 1).toInt();
            final p = original.getPixel(xx, yy);
            windowR.add(p.r.toInt());
            windowG.add(p.g.toInt());
            windowB.add(p.b.toInt());
          }
        }
        windowR.sort();
        windowG.sort();
        windowB.sort();
        final mid = windowR.length ~/ 2;
        cleaned.setPixelRgb(x, y, windowR[mid], windowG[mid], windowB[mid]);
      }
    }
  }
  if (s >= 1) {
    // Preserve alpha from the original (filters may touch it).
    return _withAlphaOf(cleaned, original);
  }
  final out = normalizePhotoDeskImage(src);
  for (var y = 0; y < out.height; y++) {
    for (var x = 0; x < out.width; x++) {
      final o = original.getPixel(x, y);
      final c = cleaned.getPixel(x, y);
      out.setPixelRgb(
        x,
        y,
        _clamp255(o.r + (c.r - o.r) * s),
        _clamp255(o.g + (c.g - o.g) * s),
        _clamp255(o.b + (c.b - o.b) * s),
      );
    }
  }
  return out;
}

/// Copies alpha from [alphaSource] onto [image] when both have it.
/// Used after package:image filters, which can blur the alpha edge.
img.Image _withAlphaOf(img.Image image, img.Image alphaSource) {
  final out = normalizePhotoDeskImage(image);
  if (out.numChannels != 4 || alphaSource.numChannels != 4) return out;
  for (var y = 0; y < out.height; y++) {
    for (var x = 0; x < out.width; x++) {
      final p = out.getPixel(x, y);
      out.setPixelRgba(x, y, p.r, p.g, p.b,
          alphaSource.getPixel(x, y).a);
    }
  }
  return out;
}

/// Gaussian blur of the whole photo, [radius] 0-50 px
/// (0 returns an unchanged copy).
img.Image blurPhoto(img.Image src, {int radius = 5}) {
  final original = normalizePhotoDeskImage(src);
  if (radius <= 0) return original;
  final blurred =
      _gaussianBlurImage(src, radius.clamp(1, 50).toInt());
  return _withAlphaOf(blurred, original);
}

/// Pixelates the whole photo into [blockSize] x [blockSize] average
/// colour blocks (privacy / mosaic effect). Block size 1 or less
/// returns an unchanged copy.
img.Image pixelatePhoto(img.Image src, {int blockSize = 12}) {
  final original = normalizePhotoDeskImage(src);
  if (blockSize <= 1) return original;
  final pixelated = img.pixelate(
    normalizePhotoDeskImage(src),
    size: blockSize,
    mode: img.PixelateMode.average,
  );
  return _withAlphaOf(pixelated, original);
}

/// Composites [effected] over [original] inside a rectangle, with an
/// optional feathered edge so privacy blur does not leave a hard box.
img.Image _compositeRegion(
  img.Image original,
  img.Image effected, {
  required int x,
  required int y,
  required int width,
  required int height,
  required int featherPx,
}) {
  if (width <= 0 || height <= 0) {
    throw ArgumentError('Region width/height must be positive.');
  }
  final left = math.max(0, x);
  final top = math.max(0, y);
  final right = math.min(original.width, x + width);
  final bottom = math.min(original.height, y + height);
  if (right <= left || bottom <= top) {
    throw ArgumentError('Region lies outside the image.');
  }
  final out = normalizePhotoDeskImage(original);
  final feather = math.max(0, featherPx);
  for (var py = top; py < bottom; py++) {
    for (var px = left; px < right; px++) {
      var alpha = 1.0;
      if (feather > 0) {
        final edge = math.min(
          math.min(px - left, right - 1 - px),
          math.min(py - top, bottom - 1 - py),
        );
        alpha = ((edge + 1) / (feather + 1)).clamp(0.0, 1.0).toDouble();
      }
      final o = original.getPixel(px, py);
      final e = effected.getPixel(px, py);
      out.setPixelRgb(
        px,
        py,
        _clamp255(o.r + (e.r - o.r) * alpha),
        _clamp255(o.g + (e.g - o.g) * alpha),
        _clamp255(o.b + (e.b - o.b) * alpha),
      );
    }
  }
  return out;
}

/// Blurs only a rectangular region (e.g. a face or number plate for
/// privacy), leaving the rest of the photo sharp. The blur is
/// computed from the whole photo first, so edges blend naturally;
/// [featherPx] additionally softens the rectangle boundary.
img.Image blurPhotoRegion(
  img.Image src, {
  required int x,
  required int y,
  required int width,
  required int height,
  int radius = 12,
  int featherPx = 4,
}) {
  final original = normalizePhotoDeskImage(src);
  return _compositeRegion(
    original,
    blurPhoto(original, radius: radius),
    x: x,
    y: y,
    width: width,
    height: height,
    featherPx: featherPx,
  );
}

/// Pixelates only a rectangular region (privacy mosaic over a face /
/// plate), leaving the rest sharp. See [blurPhotoRegion].
img.Image pixelatePhotoRegion(
  img.Image src, {
  required int x,
  required int y,
  required int width,
  required int height,
  int blockSize = 14,
  int featherPx = 0,
}) {
  final original = normalizePhotoDeskImage(src);
  return _compositeRegion(
    original,
    pixelatePhoto(original, blockSize: blockSize),
    x: x,
    y: y,
    width: width,
    height: height,
    featherPx: featherPx,
  );
}

// ---------------------------------------------------------------------------
// Border
// ---------------------------------------------------------------------------

/// Adds a solid border AROUND the photo (canvas grows; the photo
/// itself is not covered), Photoshop "Canvas Size" style.
///
/// [thickness] is the default for all sides; [left]/[top]/[right]/
/// [bottom] override individual sides (e.g. a thicker bottom strip
/// for a caption). Colour is [red]/[green]/[blue]/[alpha] 0-255;
/// the classic newspaper keyline is black (0,0,0) or white.
img.Image addPhotoBorder(
  img.Image src, {
  int thickness = 4,
  int? left,
  int? top,
  int? right,
  int? bottom,
  int red = 0,
  int green = 0,
  int blue = 0,
  int alpha = 255,
}) {
  final l = left ?? thickness;
  final t = top ?? thickness;
  final r = right ?? thickness;
  final b = bottom ?? thickness;
  if (l < 0 || t < 0 || r < 0 || b < 0) {
    throw ArgumentError('Border thickness must not be negative.');
  }
  final photo = normalizePhotoDeskImage(src);
  if (l == 0 && t == 0 && r == 0 && b == 0) return photo;
  final hasAlpha = photo.numChannels == 4 || alpha < 255;
  final out = img.Image(
    width: photo.width + l + r,
    height: photo.height + t + b,
    numChannels: hasAlpha ? 4 : 3,
  );
  final br = _clamp255(red);
  final bg = _clamp255(green);
  final bb = _clamp255(blue);
  final ba = _clamp255(alpha);
  for (final p in out) {
    if (hasAlpha) {
      p.setRgba(br, bg, bb, ba);
    } else {
      p.setRgb(br, bg, bb);
    }
  }
  for (var y = 0; y < photo.height; y++) {
    for (var x = 0; x < photo.width; x++) {
      final p = photo.getPixel(x, y);
      if (hasAlpha) {
        out.setPixelRgba(x + l, y + t, p.r, p.g, p.b,
            photo.numChannels == 4 ? p.a : 255);
      } else {
        out.setPixelRgb(x + l, y + t, p.r, p.g, p.b);
      }
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// One-tap newspaper preset + ink estimate
// ---------------------------------------------------------------------------

/// One-tap newspaper photo pipeline. In order:
///
///  1. auto white balance (gray-world) for colour photos,
///  2. auto levels from the histogram, with newsprint-safe output
///     range (shadows lifted, highlights capped: see
///     [NewspaperPresetOptions.shadowLift] / `highlightCap`),
///  3. slight contrast boost + saturation trim for dot gain,
///  4. optional grayscale conversion,
///  5. optional resize to the print pixel size (downscale only by
///     default),
///  6. unsharp-mask sharpening last, after any resize.
///
/// Every step is one of the public functions above, so the preset is
/// exactly reproducible manually from the Photo Desk sliders.
img.Image applyNewspaperPreset(
  img.Image src, {
  NewspaperPresetOptions options = const NewspaperPresetOptions(),
}) {
  var out = normalizePhotoDeskImage(src);
  if (options.autoWhiteBalance && !options.grayscale) {
    out = autoWhiteBalance(out);
  }
  if (options.autoLevels) {
    final suggestion =
        autoLevelsSuggestion(out, clipPercent: options.levelsClipPercent);
    out = applyLevels(
      out,
      blackPoint: suggestion.blackPoint,
      whitePoint: suggestion.whitePoint,
      gamma: suggestion.gamma,
      outputBlack: options.shadowLift.clamp(0, 60).toInt(),
      outputWhite: options.highlightCap.clamp(180, 255).toInt(),
    );
  }
  if (options.contrast != 0) {
    out = adjustBrightnessContrastExposure(out, contrast: options.contrast);
  }
  if (options.grayscale) {
    out = grayscalePreset(out, GrayMixPreset.luminance);
  } else if (options.saturation != 0) {
    out = adjustSaturationVibrance(out, saturation: options.saturation);
  }
  if (options.targetWidthPx != null || options.targetHeightPx != null) {
    final targetW = options.targetWidthPx;
    final targetH = options.targetHeightPx;
    final needsResize = (targetW != null &&
            (options.allowUpscale
                ? targetW != out.width
                : targetW < out.width)) ||
        (targetH != null &&
            (options.allowUpscale
                ? targetH != out.height
                : targetH < out.height));
    if (needsResize) {
      out = resizePhoto(
        out,
        width: targetW,
        height: targetH,
        maintainAspect: true,
      );
    }
  }
  if (options.sharpenAmount > 0) {
    out = sharpenUnsharpMask(
      out,
      radius: options.sharpenRadius,
      amount: options.sharpenAmount,
    );
  }
  return out;
}

/// [applyNewspaperPreset] plus a print report (histogram, ink
/// estimate, effective DPI) for the photo at its page box size
/// [printWidthMm] x [printHeightMm]. This is what the UI needs to
/// show "ready / warning" after one tap.
NewspaperPresetResult applyNewspaperPresetWithReport(
  img.Image src, {
  required double printWidthMm,
  required double printHeightMm,
  NewspaperPresetOptions options = const NewspaperPresetOptions(),
}) {
  final image = applyNewspaperPreset(src, options: options);
  return NewspaperPresetResult(
    image: image,
    histogram: histogramPhoto(image),
    ink: estimateNewsprintInk(
      image,
      printWidthMm: printWidthMm,
      printHeightMm: printHeightMm,
    ),
    dpi: effectiveDpiForImage(
      image,
      printWidthMm: printWidthMm,
      printHeightMm: printHeightMm,
    ),
  );
}

/// Isolate entry point: decode -> newspaper preset -> JPEG bytes.
///
/// Takes a single record argument so it can be passed straight to
/// Flutter's `compute()`:
/// `compute(newspaperPresetJpgBytes, (bytes, options))`.
/// Throws [ArgumentError] when [bytes] is not a decodable image.
Uint8List newspaperPresetJpgBytes(
  (Uint8List bytes, NewspaperPresetOptions options) args,
) {
  final decoded = decodePhotoDeskImage(args.$1);
  if (decoded == null) {
    throw ArgumentError('Bytes are not a decodable image.');
  }
  return encodePhotoDeskJpg(
    applyNewspaperPreset(decoded, options: args.$2),
  );
}

/// Estimates CMYK ink coverage of [src] printed at
/// [printWidthMm] x [printHeightMm], using the standard naive
/// RGB -> CMYK conversion (K = 1 - max(R,G,B), full GCR).
///
/// This is a prepress APPROXIMATION for newsprint planning: real
/// separations use ICC profiles, dot-gain curves and press-specific
/// total-ink limits. It is accurate enough to warn "this photo is
/// very dark, shadows will plug" and to compare relative ink cost
/// between photos/sizes. [inkLimitPercent] defaults to 240 %, a
/// common newsprint total-area-coverage limit.
InkEstimate estimateNewsprintInk(
  img.Image src, {
  required double printWidthMm,
  required double printHeightMm,
  double inkLimitPercent = 240,
}) {
  if (printWidthMm <= 0 || printHeightMm <= 0) {
    throw ArgumentError('Print dimensions must be positive.');
  }
  final image = normalizePhotoDeskImage(src);
  var sumC = 0.0;
  var sumM = 0.0;
  var sumY = 0.0;
  var sumK = 0.0;
  var maxTotal = 0.0;
  for (final p in image) {
    final r = p.r / 255;
    final g = p.g / 255;
    final b = p.b / 255;
    final k = 1 - math.max(r, math.max(g, b));
    double channel(double v) => k >= 1 ? 0 : (1 - v - k) / (1 - k);
    final c = channel(r);
    final m = channel(g);
    final y = channel(b);
    sumC += c;
    sumM += m;
    sumY += y;
    sumK += k;
    final total = (c + m + y + k) * 100;
    if (total > maxTotal) maxTotal = total;
  }
  final count = image.width * image.height;
  double pct(double sum) => count == 0 ? 0 : sum * 100 / count;
  return InkEstimate(
    cyanPercent: pct(sumC),
    magentaPercent: pct(sumM),
    yellowPercent: pct(sumY),
    blackPercent: pct(sumK),
    maxTotalInkPercent: maxTotal,
    printWidthMm: printWidthMm,
    printHeightMm: printHeightMm,
    inkLimitPercent: inkLimitPercent,
  );
}
