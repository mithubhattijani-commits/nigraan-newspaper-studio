import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nigraan_newspaper_studio/services/photo_desk_service.dart';

img.Image solid(int w, int h, int r, int g, int b) {
  final image = img.Image(width: w, height: h, numChannels: 3);
  for (final p in image) {
    p.setRgb(r, g, b);
  }
  return image;
}

/// Horizontal gray gradient: left = [from], right = [to].
img.Image gradient(int w, int h, int from, int to) {
  final image = img.Image(width: w, height: h, numChannels: 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final v = (from + (to - from) * x / (w - 1)).round();
      image.setPixelRgb(x, y, v, v, v);
    }
  }
  return image;
}

(int, int, int) px(img.Image image, int x, int y) {
  final p = image.getPixel(x, y);
  return (p.r.toInt(), p.g.toInt(), p.b.toInt());
}

void main() {
  group('normalize / decode / encode', () {
    test('input image is never mutated', () {
      final src = solid(8, 8, 100, 100, 100);
      adjustBrightnessContrastExposure(src, brightness: 0.5);
      blurPhoto(src, radius: 3);
      expect(px(src, 4, 4), (100, 100, 100));
    });

    test('grayscale source becomes RGB', () {
      final gray = img.Image(width: 4, height: 4, numChannels: 1);
      for (final p in gray) {
        p.setRgb(77, 77, 77);
      }
      final out = normalizePhotoDeskImage(gray);
      expect(out.numChannels, 3);
      expect(px(out, 0, 0), (77, 77, 77));
    });

    test('alpha channel is preserved through edits', () {
      final rgba = img.Image(width: 4, height: 4, numChannels: 4);
      for (final p in rgba) {
        p.setRgba(200, 50, 50, 128);
      }
      final out = adjustSaturationVibrance(rgba, saturation: 0.5);
      expect(out.numChannels, 4);
      expect(out.getPixel(0, 0).a, 128);
    });

    test('jpg encode -> decode round trip keeps size', () {
      final bytes = encodePhotoDeskJpg(solid(20, 10, 10, 120, 200));
      final back = decodePhotoDeskImage(bytes);
      expect(back, isNotNull);
      expect(back!.width, 20);
      expect(back.height, 10);
    });

    test('undecodable bytes return null', () {
      expect(decodePhotoDeskImage(Uint8List.fromList([1, 2, 3])), isNull);
    });
  });

  group('crop / straighten / rotate', () {
    test('crop returns exact rectangle', () {
      final out = cropPhoto(gradient(100, 50, 0, 255),
          x: 10, y: 5, width: 30, height: 20);
      expect(out.width, 30);
      expect(out.height, 20);
    });

    test('partially off-image crop is trimmed, fully off throws', () {
      final out = cropPhoto(solid(10, 10, 0, 0, 0),
          x: -5, y: 0, width: 10, height: 10);
      expect(out.width, 5);
      expect(
        () => cropPhoto(solid(10, 10, 0, 0, 0),
            x: 50, y: 0, width: 5, height: 5),
        throwsArgumentError,
      );
    });

    test('normalized crop uses fractions', () {
      final out = cropPhotoNormalized(solid(200, 100, 0, 0, 0),
          left: 0.25, top: 0.5, width: 0.5, height: 0.5);
      expect(out.width, 100);
      expect(out.height, 50);
    });

    test('aspect crop honours focus', () {
      // Left half black, right half white; square crop focused right
      // must be white, focused left must be black.
      final src = img.Image(width: 100, height: 50, numChannels: 3);
      for (final p in src) {
        final v = p.x < 50 ? 0 : 255;
        p.setRgb(v, v, v);
      }
      final right =
          cropPhotoToAspect(src, aspectRatio: 1, focusX: 1);
      final left = cropPhotoToAspect(src, aspectRatio: 1, focusX: 0);
      expect(right.width, 50);
      expect(px(right, 25, 25), (255, 255, 255));
      expect(px(left, 25, 25), (0, 0, 0));
    });

    test('rotate 90 swaps dimensions', () {
      final out = rotatePhoto(solid(40, 20, 9, 9, 9), 90);
      expect(out.width, 20);
      expect(out.height, 40);
    });

    test('straighten crops empty corners, keeps aspect', () {
      final out = straightenPhoto(solid(200, 100, 180, 40, 40), 5);
      expect(out.width, lessThan(200));
      expect(out.height, lessThan(100));
      expect(out.width / out.height, closeTo(2.0, 0.05));
      // No black/transparent corner pixels anywhere.
      for (final p in out) {
        expect(p.r, greaterThan(100));
      }
    });

    test('cropAndStraighten combines both steps', () {
      final out = cropAndStraightenPhoto(solid(200, 100, 50, 60, 70),
          straightenDegrees: -3, left: 0.25, width: 0.5);
      expect(out.width, lessThan(100));
      expect(out.height, greaterThan(50));
    });
  });

  group('resize + DPI', () {
    test('resize with one dimension keeps aspect', () {
      final out = resizePhoto(solid(200, 100, 0, 0, 0), width: 50);
      expect(out.width, 50);
      expect(out.height, 25);
    });

    test('resizeToFit never upscales by default', () {
      final src = solid(40, 20, 0, 0, 0);
      expect(resizePhotoToFit(src, maxWidth: 100, maxHeight: 100).width, 40);
      expect(
          resizePhotoToFit(src,
                  maxWidth: 100, maxHeight: 100, allowUpscale: true)
              .width,
          100);
      final down = resizePhotoToFit(solid(400, 200, 0, 0, 0),
          maxWidth: 100, maxHeight: 100);
      expect((down.width, down.height), (100, 50));
    });

    test('requiredPixelsForPrint rounds up', () {
      expect(requiredPixelsForPrint(printMm: 25.4, dpi: 300), 300);
      expect(requiredPixelsForPrint(printMm: 100, dpi: 300), 1182);
    });

    test('resizePhotoForPrint downscales to print pixels only', () {
      final big = solid(2362, 1181, 0, 0, 0); // 200mm @300dpi wide
      final out = resizePhotoForPrint(big, printWidthMm: 100);
      expect(out.width, closeTo(1182, 2));
      // Small photo is left alone (no fake upscale).
      final small = resizePhotoForPrint(solid(300, 150, 0, 0, 0),
          printWidthMm: 100);
      expect(small.width, 300);
    });

    test('effective DPI maths and warning thresholds', () {
      final sharp = effectiveDpi(
          pixelWidth: 1200,
          pixelHeight: 800,
          printWidthMm: 100,
          printHeightMm: 66.7);
      expect(sharp.dpi, closeTo(304.8, 1));
      expect(sharp.warning, DpiWarning.excellent);
      expect(sharp.isPrintReady, isTrue);
      expect(sharp.message, contains('DPI'));

      final stretched = effectiveDpi(
          pixelWidth: 1200,
          pixelHeight: 800,
          printWidthMm: 250,
          printHeightMm: 166.7);
      expect(stretched.warning, DpiWarning.low);
      expect(stretched.isPrintReady, isFalse);

      expect(dpiWarningFor(300), DpiWarning.excellent);
      expect(dpiWarningFor(200), DpiWarning.good);
      expect(dpiWarningFor(120), DpiWarning.low);
      expect(dpiWarningFor(119), DpiWarning.tooLow);
      expect(
        () => effectiveDpi(
            pixelWidth: 0,
            pixelHeight: 10,
            printWidthMm: 100,
            printHeightMm: 100),
        throwsArgumentError,
      );
    });
  });

  group('histogram + levels', () {
    test('histogram of half black / half white', () {
      final src = img.Image(width: 100, height: 10, numChannels: 3);
      for (final p in src) {
        final v = p.x < 50 ? 0 : 255;
        p.setRgb(v, v, v);
      }
      final hist = histogramPhoto(src);
      expect(hist.totalPixels, 1000);
      expect(hist.luminance[0], 500);
      expect(hist.luminance[255], 500);
      expect(hist.meanLuminance, closeTo(127.5, 0.1));
      expect(hist.shadowClipPercent, closeTo(50, 0.1));
      expect(hist.highlightClipPercent, closeTo(50, 0.1));
      expect(hist.normalizedLuminance[0], 1.0);
      expect(hist.normalizedLuminance[128], 0.0);
    });

    test('levels stretch black/white points', () {
      final src = gradient(101, 4, 50, 200);
      final out = applyLevels(src, blackPoint: 50, whitePoint: 200);
      expect(px(out, 0, 0).$1, 0);
      expect(px(out, 100, 0).$1, 255);
      expect(px(out, 50, 0).$1, closeTo(128, 2));
    });

    test('levels gamma > 1 brightens midtones, output range applies', () {
      final src = solid(4, 4, 64, 64, 64);
      final bright = applyLevels(src, gamma: 2);
      expect(px(bright, 0, 0).$1, greaterThan(64));
      final capped =
          applyLevels(solid(4, 4, 255, 255, 255), outputWhite: 244);
      expect(px(capped, 0, 0).$1, 244);
      final lifted = applyLevels(solid(4, 4, 0, 0, 0), outputBlack: 10);
      expect(px(lifted, 0, 0).$1, 10);
      expect(() => applyLevels(src, blackPoint: 200, whitePoint: 100),
          throwsArgumentError);
    });

    test('auto levels finds the real black/white of a flat photo', () {
      final suggestion = autoLevelsSuggestion(gradient(200, 10, 60, 190));
      expect(suggestion.blackPoint, closeTo(60, 3));
      expect(suggestion.whitePoint, closeTo(190, 3));
    });

    test('auto levels on a single-tone image is identity', () {
      final suggestion = autoLevelsSuggestion(solid(10, 10, 128, 128, 128));
      expect(suggestion.blackPoint, 0);
      expect(suggestion.whitePoint, 255);
      expect(suggestion.gamma, 1);
    });
  });

  group('tone + colour', () {
    test('exposure +1 stop doubles, -1 halves', () {
      final src = solid(4, 4, 50, 50, 50);
      expect(
          px(adjustBrightnessContrastExposure(src, exposureStops: 1), 0, 0)
              .$1,
          100);
      expect(
          px(adjustBrightnessContrastExposure(src, exposureStops: -1), 0, 0)
              .$1,
          25);
    });

    test('brightness shifts, contrast spreads around middle gray', () {
      final src = gradient(101, 2, 100, 156);
      final brighter =
          adjustBrightnessContrastExposure(src, brightness: 0.25);
      expect(px(brighter, 0, 0).$1, 132);
      final contrasted =
          adjustBrightnessContrastExposure(src, contrast: 0.5);
      expect(px(contrasted, 0, 0).$1, lessThan(100));
      expect(px(contrasted, 100, 0).$1, greaterThan(156));
      // Out-of-range sliders clamp instead of exploding.
      final clamped =
          adjustBrightnessContrastExposure(src, brightness: 99);
      expect(px(clamped, 0, 0).$1, 228);
    });

    test('white balance temperature warms, tint goes magenta', () {
      final src = solid(4, 4, 120, 120, 120);
      final warm = adjustWhiteBalance(src, temperature: 1);
      final (wr, _, wb) = px(warm, 0, 0);
      expect(wr, greaterThan(120));
      expect(wb, lessThan(120));
      final magenta = adjustWhiteBalance(src, tint: 1);
      final (mr, mg, mb) = px(magenta, 0, 0);
      expect(mg, lessThan(120));
      expect(mr, greaterThan(120));
      expect(mb, greaterThan(120));
    });

    test('auto white balance neutralises a colour cast', () {
      // Orange cast: R high, B low, with some variation.
      final src = img.Image(width: 40, height: 10, numChannels: 3);
      for (final p in src) {
        final v = 80 + p.x * 2;
        p.setRgb(v + 60, v, v - 40);
      }
      final out = autoWhiteBalance(src);
      var sumR = 0.0, sumG = 0.0, sumB = 0.0;
      for (final p in out) {
        sumR += p.r;
        sumG += p.g;
        sumB += p.b;
      }
      final n = out.width * out.height;
      expect((sumR / n - sumG / n).abs(), lessThan(3));
      expect((sumB / n - sumG / n).abs(), lessThan(3));
    });

    test('saturation -1 is grayscale, +1 increases colour spread', () {
      final src = solid(4, 4, 180, 90, 60);
      final (gr, gg, gb) =
          px(adjustSaturationVibrance(src, saturation: -1), 0, 0);
      expect(gr, gg);
      expect(gg, gb);
      final (sr, _, sb) =
          px(adjustSaturationVibrance(src, saturation: 1), 0, 0);
      expect(sr - sb, greaterThan(180 - 60));
    });

    test('vibrance boosts muted colour more than saturated colour', () {
      int spread(img.Image image) {
        final (r, g, b) = px(image, 0, 0);
        final values = [r, g, b]..sort();
        return values.last - values.first;
      }

      final muted = solid(4, 4, 140, 120, 110);
      final vivid = solid(4, 4, 240, 40, 40);
      final mutedGain =
          spread(adjustSaturationVibrance(muted, vibrance: 1)) - spread(muted);
      final vividGain =
          spread(adjustSaturationVibrance(vivid, vibrance: 1)) - spread(vivid);
      expect(mutedGain, greaterThan(0));
      expect(mutedGain / spread(muted),
          greaterThan(vividGain / spread(vivid)));
    });

    test('channel-mix grayscale weights and presets', () {
      final redOnly = grayscaleChannelMix(solid(4, 4, 200, 0, 0),
          red: 1, green: 0, blue: 0);
      expect(px(redOnly, 0, 0), (200, 200, 200));
      // Red filter: red subject bright, blue sky dark.
      final subject =
          grayscalePreset(solid(4, 4, 200, 60, 60), GrayMixPreset.redFilter);
      final sky =
          grayscalePreset(solid(4, 4, 60, 60, 200), GrayMixPreset.redFilter);
      expect(px(subject, 0, 0).$1, greaterThan(px(sky, 0, 0).$1));
      // Luminance preset matches Rec.601.
      final lum = grayscalePreset(
          solid(4, 4, 255, 0, 0), GrayMixPreset.luminance);
      expect(px(lum, 0, 0).$1, closeTo(76, 1));
    });
  });

  group('sharpen / noise / blur / pixelate', () {
    img.Image stepEdge() {
      final src = img.Image(width: 40, height: 10, numChannels: 3);
      for (final p in src) {
        final v = p.x < 20 ? 80 : 170;
        p.setRgb(v, v, v);
      }
      return src;
    }

    test('unsharp mask overshoots at an edge, amount 0 is identity', () {
      final src = stepEdge();
      final sharp = sharpenUnsharpMask(src, radius: 2, amount: 1);
      // Just left of the edge gets darker, just right gets brighter.
      expect(px(sharp, 19, 5).$1, lessThan(80));
      expect(px(sharp, 20, 5).$1, greaterThan(170));
      // Flat area far from the edge is untouched.
      expect(px(sharp, 2, 5).$1, 80);
      expect(px(sharpenUnsharpMask(src, amount: 0), 19, 5).$1, 80);
    });

    test('unsharp threshold protects low-contrast detail', () {
      final src = stepEdge();
      final guarded =
          sharpenUnsharpMask(src, radius: 2, amount: 1, threshold: 255);
      expect(px(guarded, 19, 5).$1, 80);
      expect(px(guarded, 20, 5).$1, 170);
    });

    test('median noise reduction removes a salt pixel', () {
      final src = solid(15, 15, 100, 100, 100);
      src.setPixelRgb(7, 7, 255, 255, 255);
      final cleaned = reduceNoise(src);
      expect(px(cleaned, 7, 7), (100, 100, 100));
      // Strength 0 keeps the noise.
      expect(px(reduceNoise(src, strength: 0), 7, 7), (255, 255, 255));
    });

    test('gaussian noise reduction softens but keeps average', () {
      final src = solid(15, 15, 100, 100, 100);
      src.setPixelRgb(7, 7, 255, 255, 255);
      final cleaned = reduceNoise(src,
          mode: NoiseReductionMode.gaussian, radius: 2, strength: 0.5);
      final v = px(cleaned, 7, 7).$1;
      expect(v, lessThan(255));
      expect(v, greaterThan(100));
    });

    test('blur reduces checkerboard contrast', () {
      final src = img.Image(width: 20, height: 20, numChannels: 3);
      for (final p in src) {
        final v = (p.x + p.y) % 2 == 0 ? 0 : 255;
        p.setRgb(v, v, v);
      }
      final blurred = blurPhoto(src, radius: 3);
      final v = px(blurred, 10, 10).$1;
      expect(v, greaterThan(60));
      expect(v, lessThan(195));
      expect(px(blurPhoto(src, radius: 0), 10, 10).$1, px(src, 10, 10).$1);
    });

    test('blur keeps flat areas exact at small and large radius', () {
      final flat = solid(30, 30, 80, 120, 160);
      expect(px(blurPhoto(flat, radius: 2), 15, 15), (80, 120, 160));
      expect(px(blurPhoto(flat, radius: 20), 15, 15), (80, 120, 160));
      // Negative straighten angle must not behave like 87 degrees.
      final straightened = straightenPhoto(solid(200, 100, 90, 90, 90), -5);
      expect(straightened.width, greaterThan(150));
      expect(straightened.height, greaterThan(70));
    });

    test('pixelate makes uniform blocks', () {
      final out = pixelatePhoto(gradient(40, 20, 0, 255), blockSize: 10);
      expect(px(out, 1, 1), px(out, 8, 8));
      expect(px(out, 11, 1), px(out, 18, 8));
      expect(px(out, 1, 1).$1, lessThan(px(out, 31, 1).$1));
    });

    test('region pixelate/blur leave the outside untouched', () {
      final src = gradient(60, 30, 0, 255);
      final pixelated = pixelatePhotoRegion(src,
          x: 20, y: 5, width: 20, height: 20, blockSize: 10);
      expect(px(pixelated, 2, 15), px(src, 2, 15));
      expect(px(pixelated, 22, 10), px(pixelated, 28, 18));

      // Step edge inside the region: blur must soften the boundary
      // (a linear gradient would be unchanged by a correct blur).
      final step = img.Image(width: 60, height: 30, numChannels: 3);
      for (final p in step) {
        final v = p.x < 30 ? 0 : 255;
        p.setRgb(v, v, v);
      }
      final blurred = blurPhotoRegion(step,
          x: 20, y: 5, width: 20, height: 20, radius: 8, featherPx: 0);
      expect(px(blurred, 2, 15), px(step, 2, 15));
      expect(px(blurred, 29, 15).$1, greaterThan(40));
      expect(px(blurred, 29, 15).$1, lessThan(215));
      expect(
        () => blurPhotoRegion(src, x: 500, y: 0, width: 5, height: 5),
        throwsArgumentError,
      );
    });
  });

  group('border', () {
    test('uniform border grows canvas and paints the frame', () {
      final out = addPhotoBorder(solid(20, 10, 255, 255, 255),
          thickness: 3, red: 0, green: 0, blue: 0);
      expect(out.width, 26);
      expect(out.height, 16);
      expect(px(out, 0, 0), (0, 0, 0));
      expect(px(out, 13, 8), (255, 255, 255));
    });

    test('thicker bottom strip for captions', () {
      final out = addPhotoBorder(solid(20, 10, 255, 255, 255),
          thickness: 2, bottom: 12);
      expect(out.height, 10 + 2 + 12);
      expect(px(out, 10, 20), (0, 0, 0));
    });

    test('zero border is identity, negative throws', () {
      final src = solid(5, 5, 1, 2, 3);
      expect(addPhotoBorder(src, thickness: 0).width, 5);
      expect(() => addPhotoBorder(src, thickness: -1), throwsArgumentError);
    });
  });

  group('newspaper preset + ink', () {
    test('preset stretches a flat photo into newsprint-safe range', () {
      final flat = gradient(200, 20, 70, 180);
      final out = applyNewspaperPreset(
        flat,
        options: const NewspaperPresetOptions(sharpenAmount: 0),
      );
      final hist = histogramPhoto(out);
      // Shadows lifted to ~10, highlights capped at ~244, and the
      // tonal range is much wider than the original 70-180.
      expect(px(out, 0, 10).$1, lessThan(40));
      expect(px(out, 199, 10).$1, greaterThan(210));
      expect(hist.meanLuminance, greaterThan(80));
      expect(hist.meanLuminance, lessThan(175));
    });

    test('preset grayscale option gives r == g == b', () {
      final colour = img.Image(width: 30, height: 10, numChannels: 3);
      for (final p in colour) {
        p.setRgb(200, 80 + p.x, 40);
      }
      final out = applyNewspaperPreset(
        colour,
        options: const NewspaperPresetOptions(grayscale: true),
      );
      for (final p in out) {
        expect(p.r, p.g);
        expect(p.g, p.b);
      }
    });

    test('preset resizes down to target, never up by default', () {
      final big = gradient(800, 400, 40, 220);
      final down = applyNewspaperPreset(
        big,
        options: const NewspaperPresetOptions(targetWidthPx: 400),
      );
      expect(down.width, 400);
      expect(down.height, 200);
      final small = applyNewspaperPreset(
        gradient(200, 100, 40, 220),
        options: const NewspaperPresetOptions(targetWidthPx: 400),
      );
      expect(small.width, 200);
    });

    test('preset with report returns dpi + ink + histogram', () {
      final result = applyNewspaperPresetWithReport(
        gradient(1200, 800, 50, 210),
        printWidthMm: 100,
        printHeightMm: 66.7,
      );
      expect(result.dpi.warning, DpiWarning.excellent);
      expect(result.histogram.totalPixels, 1200 * 800);
      expect(result.ink.totalInkPercent, greaterThan(0));
    });

    test('ink estimate: white 0, black K only, red M+Y', () {
      final white = estimateNewsprintInk(solid(10, 10, 255, 255, 255),
          printWidthMm: 100, printHeightMm: 100);
      expect(white.totalInkPercent, closeTo(0, 0.01));
      expect(white.exceedsInkLimit, isFalse);

      final black = estimateNewsprintInk(solid(10, 10, 0, 0, 0),
          printWidthMm: 100, printHeightMm: 100);
      expect(black.blackPercent, closeTo(100, 0.01));
      expect(black.cyanPercent, closeTo(0, 0.01));
      expect(black.totalInkPercent, closeTo(100, 0.01));
      // 100x100 mm at 100% total ink ~= 0.01 ml by the stated model.
      expect(black.estimatedInkMlPerCopy, closeTo(0.01, 0.001));

      final red = estimateNewsprintInk(solid(10, 10, 255, 0, 0),
          printWidthMm: 100, printHeightMm: 100);
      expect(red.magentaPercent, closeTo(100, 0.01));
      expect(red.yellowPercent, closeTo(100, 0.01));
      expect(red.blackPercent, closeTo(0, 0.01));
    });

    test('ink estimate flags over-inked dark saturated pixels', () {
      final dark = estimateNewsprintInk(solid(10, 10, 10, 0, 20),
          printWidthMm: 100, printHeightMm: 100);
      expect(dark.maxTotalInkPercent, greaterThan(240));
      expect(dark.exceedsInkLimit, isTrue);
    });

    test('isolate byte entry point round-trips and validates', () {
      final jpg = encodePhotoDeskJpg(gradient(120, 60, 60, 200));
      final out = newspaperPresetJpgBytes(
          (jpg, const NewspaperPresetOptions(grayscale: true)));
      final decoded = decodePhotoDeskImage(out);
      expect(decoded, isNotNull);
      expect(decoded!.width, 120);
      expect(
        () => newspaperPresetJpgBytes(
            (Uint8List.fromList([9, 9, 9]), const NewspaperPresetOptions())),
        throwsArgumentError,
      );
    });
  });
}
