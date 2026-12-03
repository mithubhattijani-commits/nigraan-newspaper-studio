import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nigraan_newspaper_studio/services/ml_inference_service.dart';

img.Image _solid(int w, int h, int r, int g, int b) {
  final image = img.Image(width: w, height: h, numChannels: 3);
  for (final p in image) {
    p.setRgb(r, g, b);
  }
  return image;
}

void main() {
  group('normalization', () {
    test('u2netp ImageNet normalize: known pixel values', () {
      final image = _solid(2, 1, 255, 0, 128);
      final tensor = imageToNchwNormalized(image);
      expect(tensor.length, 3 * 2);
      // R plane: (1 - .485) / .229
      expect(tensor[0], closeTo((1 - 0.485) / 0.229, 1e-5));
      // G plane: (0 - .456) / .224
      expect(tensor[2], closeTo((0 - 0.456) / 0.224, 1e-5));
      // B plane: (128/255 - .406) / .225
      expect(tensor[4], closeTo((128 / 255 - 0.406) / 0.225, 1e-5));
    });

    test('BGR order swaps first/third planes (PaddleOCR det)', () {
      final image = _solid(1, 1, 255, 0, 0); // pure red
      final rgb = imageToNchwNormalized(image);
      final bgr = imageToNchwNormalized(image, bgr: true);
      expect(bgr[0], closeTo((0 - 0.485) / 0.229, 1e-5)); // B=0 first
      expect(bgr[2], closeTo((1 - 0.406) / 0.225, 1e-5)); // R=255 last
      expect(rgb[0], isNot(closeTo(bgr[0], 1e-5)));
    });

    test('MODNet normalize maps 0->-1, 255->1, 127.5->0', () {
      final image = img.Image(width: 3, height: 1, numChannels: 3);
      image.setPixelRgb(0, 0, 0, 255, 128);
      image.setPixelRgb(1, 0, 255, 0, 128);
      image.setPixelRgb(2, 0, 128, 128, 128);
      final tensor = imageToNchwModNet(image);
      expect(tensor[0], closeTo(-1, 1e-6));
      expect(tensor[1], closeTo(1, 1e-6));
      expect(tensor[2], closeTo(128 / 127.5 - 1, 1e-5));
    });

    test('unit RGB is 0..1 planar', () {
      final tensor = imageToNchwUnitRgb(_solid(1, 1, 255, 128, 0));
      expect(tensor, [1.0, closeTo(128 / 255, 1e-6), 0.0]);
    });
  });

  group('mask post-processing', () {
    test('min-max normalize stretches to 0..1, flat mask -> zeros', () {
      final out = normalizeMaskMinMax(Float32List.fromList([2, 3, 4, 6]));
      expect(out, [0.0, 0.25, 0.5, 1.0]);
      expect(normalizeMaskMinMax(Float32List.fromList([5, 5])), [0.0, 0.0]);
    });

    test('bilinear resize: identity and 2x2 -> 1x1 average-ish centre', () {
      final mask = Float32List.fromList([0, 1, 1, 0]);
      expect(resizeMaskBilinear(mask, 2, 2, 2, 2), mask);
      final single = resizeMaskBilinear(mask, 2, 2, 1, 1);
      expect(single.single, closeTo(0.5, 1e-6));
      expect(() => resizeMaskBilinear(mask, 3, 3, 1, 1), throwsArgumentError);
    });

    test('applyMaskAlpha: mask becomes alpha, RGB preserved', () {
      final image = _solid(2, 2, 200, 100, 50);
      final mask = Float32List.fromList([1, 0, 0.5, 2]); // 2 clamps to 1
      final out = applyMaskAlpha(image, mask, 2, 2);
      expect(out.numChannels, 4);
      expect(out.getPixel(0, 0).a, 255);
      expect(out.getPixel(1, 0).a, 0);
      expect(out.getPixel(0, 1).a, 128); // 255 * 0.5 rounds to 128
      expect(out.getPixel(1, 1).a, 255);
      expect(out.getPixel(0, 0).r, 200);
      // Input untouched.
      expect(image.numChannels, 3);
    });

    test('applyMaskAlpha with normalizeMask stretches raw u2net output', () {
      final image = _solid(2, 1, 10, 20, 30);
      final out = applyMaskAlpha(
        image,
        Float32List.fromList([-1, 3]),
        2,
        1,
        normalizeMask: true,
      );
      expect(out.getPixel(0, 0).a, 0);
      expect(out.getPixel(1, 0).a, 255);
    });

    test('mask smaller than image is upscaled smoothly', () {
      final image = _solid(4, 4, 0, 0, 0);
      final out = applyMaskAlpha(
        image,
        Float32List.fromList([1, 0, 0, 1]),
        2,
        2,
      );
      expect(out.getPixel(0, 0).a, greaterThan(200));
      expect(out.getPixel(3, 0).a, lessThan(55));
    });

    test('nchwUnitRgbToImage clamps and lays out planes', () {
      // 2x1: R=[1, -0.5], G=[0.5, 2], B=[0, 0]
      final data = Float32List.fromList([1, -0.5, 0.5, 2, 0, 0]);
      final image = nchwUnitRgbToImage(data, 2, 1);
      expect(image.getPixel(0, 0).r, 255);
      expect(image.getPixel(0, 0).g, 128);
      expect(image.getPixel(1, 0).r, 0);
      expect(image.getPixel(1, 0).g, 255);
    });
  });

  group('tiling math', () {
    test('small image is a single tile covering everything', () {
      final plans = computeTiles(100, 80);
      expect(plans.length, 1);
      expect(plans.single.width, 100);
      expect(plans.single.coreWidth, 100);
      expect(plans.single.coreHeight, 80);
    });

    test('exact tile size is one tile; one pixel over splits', () {
      expect(computeTiles(128, 128).length, 1);
      expect(tileStarts(129, 128, 16), [0, 1]);
    });

    test('starts step by tile-overlap and clamp at the end', () {
      // 300 px, tile 128, overlap 16 -> stride 112: 0, 112, then
      // clamped to 300-128=172.
      expect(tileStarts(300, 128, 16), [0, 112, 172]);
      expect(tileCoreBounds(300, 128, 16), [0, 120, 206, 300]);
    });

    test('cores partition the image exactly, tiles stay in bounds', () {
      for (final (w, h) in [(300, 200), (1024, 768), (129, 65), (128, 500)]) {
        final plans = computeTiles(w, h);
        var coreArea = 0;
        for (final plan in plans) {
          expect(plan.x + plan.width, lessThanOrEqualTo(w));
          expect(plan.y + plan.height, lessThanOrEqualTo(h));
          expect(plan.coreX, greaterThanOrEqualTo(plan.x));
          expect(plan.coreY, greaterThanOrEqualTo(plan.y));
          expect(
            plan.coreX + plan.coreWidth,
            lessThanOrEqualTo(plan.x + plan.width),
          );
          expect(
            plan.coreY + plan.coreHeight,
            lessThanOrEqualTo(plan.y + plan.height),
          );
          coreArea += plan.coreWidth * plan.coreHeight;
        }
        expect(coreArea, w * h, reason: 'cores must tile $w x $h exactly');
      }
    });

    test('invalid overlap throws', () {
      expect(() => tileStarts(300, 128, 128), throwsArgumentError);
      expect(() => tileStarts(300, 128, -1), throwsArgumentError);
    });

    test('pasteTileCore copies only the core at scale', () {
      final output = _solid(8, 4, 0, 0, 0); // 2x1 image at scale 4
      final tileOut = _solid(8, 4, 255, 0, 0);
      const plan = TilePlan(
        x: 0,
        y: 0,
        width: 2,
        height: 1,
        coreX: 1,
        coreY: 0,
        coreWidth: 1,
        coreHeight: 1,
      );
      pasteTileCore(output, tileOut, plan, 4);
      expect(output.getPixel(3, 0).r, 0); // left of core untouched
      expect(output.getPixel(4, 0).r, 255); // core starts at 1*4
      expect(output.getPixel(7, 3).r, 255);
    });
  });

  group('dictionary parsing', () {
    const yml = '''
Global:
  model_name: arabic_PP-OCRv5_mobile_rec
PreProcess:
  transform_ops:
  - DecodeImage:
      img_mode: BGR
PostProcess:
  name: CTCLabelDecode
  character_dict:
  - 'ا'
  - 'ب'
  - '-'
  - ' '
  - "x"
  - bare
  - 'it''s'
Hpi:
  backend_configs: {}
''';

    test('parses quoted, space, dash and bare entries, stops at dedent', () {
      expect(parseCharacterDict(yml), [
        'ا',
        'ب',
        '-',
        ' ',
        'x',
        'bare',
        "it's",
      ]);
    });

    test('missing character_dict throws', () {
      expect(
        () => parseCharacterDict('Global:\n  x: 1\n'),
        throwsFormatException,
      );
    });
  });

  group('CTC greedy decode', () {
    // Classes: 0=blank, 1='ا', 2='ب', 3='ت'
    const dict = ['ا', 'ب', 'ت'];

    Float32List logitsFor(List<int> winners, int classes) {
      final logits = Float32List(winners.length * classes);
      for (var t = 0; t < winners.length; t++) {
        for (var c = 0; c < classes; c++) {
          logits[t * classes + c] = c == winners[t] ? 10 : -10;
        }
      }
      return logits;
    }

    test('collapses repeats, blank separates repeats', () {
      // ا ا blank ا ب ب -> اب? No: ا (repeat collapsed), blank, ا, ب
      final result = ctcGreedyDecode(
        logitsFor([1, 1, 0, 1, 2, 2], 4),
        6,
        4,
        dict,
      );
      expect(result.text, 'ااب');
      expect(result.confidence, closeTo(1.0, 0.01));
    });

    test('all blank -> empty text, zero confidence', () {
      final result = ctcGreedyDecode(logitsFor([0, 0, 0], 4), 3, 4, dict);
      expect(result.text, '');
      expect(result.confidence, 0);
    });

    test('extra class beyond dict+1 decodes as space', () {
      // 5 classes: blank + 3 dict + space class (index 4)
      final result = ctcGreedyDecode(logitsFor([1, 4, 2], 5), 3, 5, dict);
      expect(result.text, 'ا ب');
    });

    test('confidence is mean softmax of emitted chars', () {
      // Two classes equally likely at the emitting step -> ~0.5.
      final logits = Float32List.fromList([0, 0, 0, 0]); // T=1, C=4? no
      final result = ctcGreedyDecode(
        Float32List.fromList([0, 0, -100, -100]),
        1,
        4,
        dict,
      );
      // Winner is blank (first max) -> nothing emitted.
      expect(result.text, '');
      expect(logits.length, 4);
      final result2 = ctcGreedyDecode(
        Float32List.fromList([-100, 0, 0, -100]),
        1,
        4,
        dict,
      );
      expect(result2.text, 'ا');
      expect(result2.confidence, closeTo(0.5, 0.01));
    });
  });

  group('detector post-processing', () {
    test('detInputSize caps longest side, multiples of 32', () {
      expect(detInputSize(640, 480), (width: 640, height: 480));
      final big = detInputSize(4000, 3000);
      expect(big.width, 960);
      expect(big.height, 736); // 720 -> nearest multiple of 32
      expect(big.width % 32, 0);
      expect(big.height % 32, 0);
      final tiny = detInputSize(10, 10);
      expect(tiny, (width: 32, height: 32));
    });

    test('connected components become boxes, noise dropped', () {
      const w = 40;
      const h = 30;
      final prob = Float32List(w * h);
      void fill(int x0, int y0, int x1, int y1, double v) {
        for (var y = y0; y <= y1; y++) {
          for (var x = x0; x <= x1; x++) {
            prob[y * w + x] = v;
          }
        }
      }

      fill(5, 4, 20, 9, 0.9); // one text line
      fill(8, 20, 30, 25, 0.8); // second line
      fill(35, 2, 36, 3, 0.95); // 2x2 noise -> dropped (minSide/area)
      final boxes = detBoxesFromProbMap(prob, w, h, expandRatio: 0);
      expect(boxes.length, 2);
      final sorted = sortBoxesReadingOrder(boxes);
      expect(sorted[0].x, 5);
      expect(sorted[0].y, 4);
      expect(sorted[0].width, 16);
      expect(sorted[0].height, 6);
      expect(sorted[0].score, closeTo(0.9, 1e-6));
      expect(sorted[1].x, 8);
      expect(sorted[1].y, 20);
      expect(sorted[1].score, closeTo(0.8, 1e-6));
    });

    test('below-threshold map gives no boxes; expand grows box', () {
      const w = 50;
      const h = 50;
      final prob = Float32List(w * h);
      for (var y = 20; y < 30; y++) {
        for (var x = 20; x < 40; x++) {
          prob[y * w + x] = 0.9;
        }
      }
      expect(detBoxesFromProbMap(prob, w, h, threshold: 0.95), isEmpty);
      final boxes = detBoxesFromProbMap(prob, w, h, expandRatio: 0.1);
      expect(boxes.single.width, 20 + 2 * 2); // 10% of 20 = 2 each side
      expect(boxes.single.height, 10 + 2 * 1);
      expect(boxes.single.x, 18);
    });

    test('scaleBoxToImage maps and clamps', () {
      const box = OcrBox(x: 10, y: 10, width: 20, height: 10, score: 0.5);
      final scaled = scaleBoxToImage(
        box,
        mapWidth: 100,
        mapHeight: 100,
        imageWidth: 400,
        imageHeight: 200,
      );
      expect(
        scaled,
        const OcrBox(x: 40, y: 20, width: 80, height: 20, score: 0.5),
      );
    });

    test('reading order: lines top-down, RTL within line', () {
      const topRight = OcrBox(x: 200, y: 10, width: 80, height: 20);
      const topLeft = OcrBox(x: 20, y: 12, width: 80, height: 20);
      const bottom = OcrBox(x: 100, y: 60, width: 80, height: 20);
      expect(sortBoxesReadingOrder([topLeft, bottom, topRight]), [
        topRight,
        topLeft,
        bottom,
      ]);
      expect(sortBoxesReadingOrder([topLeft, bottom, topRight], rtl: false), [
        topLeft,
        topRight,
        bottom,
      ]);
    });
  });

  group('recognizer pre-processing', () {
    test('tensor is fixed 3x48x320, BGR [-1,1], right zero-padded', () {
      // Pure red crop, square -> resized to 48x48, rest padding.
      final tensor = recInputTensor(_solid(10, 10, 255, 0, 0));
      expect(tensor.length, 3 * 48 * 320);
      const plane = 48 * 320;
      expect(tensor[0], closeTo(-1, 1e-6)); // B plane: 0 -> -1
      expect(tensor[plane], closeTo(-1, 1e-6)); // G plane
      expect(tensor[2 * plane], closeTo(1, 1e-6)); // R plane: 255 -> 1
      // Padding region (x >= 48) is zero in every plane.
      expect(tensor[100], 0);
      expect(tensor[plane + 100], 0);
      expect(tensor[2 * plane + 100], 0);
    });

    test('very wide crop caps at 320 width (no padding)', () {
      final tensor = recInputTensor(_solid(2000, 10, 255, 255, 255));
      expect(tensor[319], closeTo(1, 1e-6));
    });
  });

  group('service guards (no native runtime needed)', () {
    test('missing model file throws MlInferenceException', () async {
      final service = MlInferenceService();
      await expectLater(
        service.removeBackgroundImage(
          _solid(4, 4, 0, 0, 0),
          modelPath: '/nonexistent/u2netp.onnx',
        ),
        throwsA(isA<MlInferenceException>()),
      );
      await service.close();
    });

    test('upscale rejects outputScale other than 2/4', () async {
      final service = MlInferenceService();
      await expectLater(
        service.upscaleImage(
          _solid(4, 4, 0, 0, 0),
          modelPath: '/nonexistent/model.onnx',
          outputScale: 3,
        ),
        throwsArgumentError,
      );
    });

    test('undecodable bytes throw MlInferenceException', () async {
      final service = MlInferenceService();
      await expectLater(
        service.removeBackgroundPng(
          Uint8List.fromList([1, 2, 3]),
          modelPath: '/nonexistent/u2netp.onnx',
        ),
        throwsA(isA<MlInferenceException>()),
      );
    });
  });
}
