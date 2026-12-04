import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/services/designer_tools_service.dart';

PageElement el(
  String id, {
  String type = 'text',
  String text = 'khabar',
  double x = 0,
  double y = 0,
  double w = 100,
  double h = 50,
  int z = 0,
  Map<String, dynamic>? extra,
}) => PageElement(
  id: id,
  type: type,
  text: text,
  x: x,
  y: y,
  width: w,
  height: h,
  zIndex: z,
  extra: extra,
);

void main() {
  group('align', () {
    test('left/center/right/top/middle/bottom to selection box', () {
      final a = el('a', x: 100, y: 200, w: 100, h: 50);
      final b = el('b', x: 300, y: 400, w: 200, h: 100);
      alignElements([a, b], AlignMode.left);
      expect(a.x, 100);
      expect(b.x, 100);
      alignElements([a, b], AlignMode.right);
      expect(a.x + a.width, b.x + b.width);
      alignElements([a, b], AlignMode.centerH);
      expect(a.x + a.width / 2, b.x + b.width / 2);
      alignElements([a, b], AlignMode.top);
      expect(a.y, b.y);
      alignElements([a, b], AlignMode.bottom);
      expect(a.y + a.height, b.y + b.height);
      alignElements([a, b], AlignMode.middle);
      expect(a.y + a.height / 2, b.y + b.height / 2);
    });

    test('single element aligns to page rect; locked never moves', () {
      final a = el('a', x: 10, y: 10, w: 100, h: 50);
      alignElements(
        [a],
        AlignMode.centerH,
        relativeTo: const PageRect(24, 24, 746, 1075),
      );
      expect(a.x, 24 + (746 - 100) / 2);
      final locked = el('l', x: 500, extra: {'locked': true});
      final moved = alignElements([a, locked], AlignMode.left);
      expect(locked.x, 500);
      expect(moved, isNot(contains('l')));
    });
  });

  group('distribute', () {
    test('equal horizontal gaps, outermost fixed', () {
      final a = el('a', x: 0, w: 100);
      final b = el('b', x: 130, w: 100);
      final c = el('c', x: 500, w: 100);
      distributeElements([c, a, b], DistributeAxis.horizontal);
      expect(a.x, 0);
      expect(c.x, 500);
      expect(b.x - (a.x + a.width), c.x - (b.x + b.width));
    });
    test('vertical + fewer than 3 is a no-op', () {
      final a = el('a', y: 0, h: 10);
      final b = el('b', y: 500, h: 10);
      expect(distributeElements([a, b], DistributeAxis.vertical), isEmpty);
      final c = el('c', y: 60, h: 10);
      distributeElements([a, b, c], DistributeAxis.vertical);
      expect(c.y, 250);
    });
  });

  group('group', () {
    test('group/ungroup/expand/move', () {
      final a = el('a'), b = el('b', x: 200), c = el('c', x: 400);
      expect(groupElements([a]), isNull);
      final gid = groupElements([a, b], idGen: () => 'g1');
      expect(gid, 'g1');
      expect(groupMembers([a, b, c], 'g1').length, 2);
      expect(expandSelectionToGroups([a, b, c], [a]).map((e) => e.id), [
        'a',
        'b',
      ]);
      moveGroup([a, b], 10, 5);
      expect((a.x, b.x, a.y), (10.0, 210.0, 5.0));
      expect(ungroupElements([a, b]), 2);
      expect(groupIdOf(a), isNull);
    });
  });

  group('layers', () {
    test('forward/backward/front/back with normalization', () {
      final els = [el('a', z: 5), el('b', z: 5), el('c', z: 9)];
      expect(sortedByLayer(els).map((e) => e.id), ['a', 'b', 'c']);
      expect(reorderLayer(els, 'a', LayerOp.bringForward), isTrue);
      expect(sortedByLayer(els).map((e) => e.id), ['b', 'a', 'c']);
      expect(reorderLayer(els, 'a', LayerOp.toFront), isTrue);
      expect(sortedByLayer(els).last.id, 'a');
      expect(reorderLayer(els, 'a', LayerOp.bringForward), isFalse);
      expect(reorderLayer(els, 'a', LayerOp.toBack), isTrue);
      expect(sortedByLayer(els).first.id, 'a');
      expect(reorderLayer(els, 'missing', LayerOp.toFront), isFalse);
      expect(els.map((e) => e.zIndex).toSet().length, 3);
    });
    test('hide/show + visible order', () {
      final a = el('a', z: 1), b = el('b', z: 0);
      setHidden(a, true);
      expect(isHidden(a), isTrue);
      expect(visibleInLayerOrder([a, b]).map((e) => e.id), ['b']);
      setHidden(a, false);
      expect(visibleInLayerOrder([a, b]).map((e) => e.id), ['b', 'a']);
    });
  });

  group('numeric placement', () {
    test('parseDimension units and comma decimal', () {
      expect(parseDimension('120'), 120);
      expect(parseDimension('12,5'), 12.5);
      expect(parseDimension('25.4mm'), closeTo(96, 0.01));
      expect(parseDimension('1in'), 96);
      expect(parseDimension('72pt'), 96);
      expect(parseDimension('abc'), isNull);
      expect(parseDimension(''), isNull);
    });
    test('clamp to margins with corrections', () {
      final r = clampRectToMargins(
        const PageRect(-50, 5000, 5, 9999),
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(r.rect.x, 24);
      expect(r.rect.width, 20);
      expect(r.rect.height, 1123 - 48);
      expect(r.rect.y, 24);
      expect(r.wasCorrected, isTrue);
      final ok = clampRectToMargins(
        const PageRect(100, 100, 200, 100),
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(ok.wasCorrected, isFalse);
    });
    test('applyNumericPlacement mutates element', () {
      final a = el('a');
      applyNumericPlacement(
        a,
        x: 1000,
        width: 200,
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(a.x, 794 - 24 - 200);
    });
  });

  group('copy-style / opacity / shadow / gradient', () {
    test('extract + apply round-trip, geometry untouched', () {
      final src = el('s', x: 10)
        ..fontSize = 40
        ..colorValue = 0xFFB71C1C
        ..backgroundColorValue = 0xFF111111
        ..extra['opacity'] = 0.5;
      applyGradient(src, gradientPresets.first);
      final dst = el('d', x: 300, y: 300);
      applyStyle(dst, extractStyle(src));
      expect(dst.fontSize, 40);
      expect(dst.colorValue, 0xFFB71C1C);
      expect(dst.backgroundColorValue, 0xFF111111);
      expect(opacityOf(dst), 0.5);
      expect(gradientOf(dst)!.name, 'Nigraan Green');
      expect((dst.x, dst.y), (300.0, 300.0));
      // Deep copy: mutating source gradient must not leak.
      (src.extra['gradient'] as Map)['name'] = 'changed';
      expect(gradientOf(dst)!.name, 'Nigraan Green');
    });
    test('opacity clamp + shadow presets round-trip', () {
      final a = el('a');
      setOpacity(a, 1.7);
      expect(opacityOf(a), 1);
      expect(a.extra.containsKey('opacity'), isFalse);
      setOpacity(a, -1);
      expect(opacityOf(a), 0);
      ShadowSpec.soft.applyTo(a);
      expect(ShadowSpec.fromElement(a), ShadowSpec.soft);
      expect(ShadowSpec.none.isNone, isTrue);
    });
    test('gradient direction + invalid gradient rejected', () {
      const g = GradientDef(
        name: 'x',
        colors: [0, 1],
        stops: [0, 1],
        angleDeg: 0,
      );
      expect(g.direction.$1, closeTo(1, 1e-9));
      expect(g.direction.$2, closeTo(0, 1e-9));
      final a = el(
        'a',
        extra: {
          'gradient': {
            'colors': [1],
            'stops': [0],
          },
        },
      );
      expect(gradientOf(a), isNull);
    });
  });

  group('shapes', () {
    test('library has all six kinds with sane geometry', () {
      expect(
        shapesLibrary.map((s) => s.kind).toSet(),
        ShapeKind.values.toSet(),
      );
      final star = shapeDefOf(ShapeKind.star);
      expect(star.points.length, 10);
      for (final s in shapesLibrary) {
        for (final p in s.points) {
          expect(p.$1, inInclusiveRange(0, 1));
          expect(p.$2, inInclusiveRange(0, 1));
        }
      }
      final e = makeShapeElement(star, x: 50, y: 60);
      expect(e.type, 'shape');
      expect(shapeKindOf(e), ShapeKind.star);
      expect(PageElement.fromJson(e.toJson()).extra['shapeKind'], 'star');
    });
  });

  group('preflight', () {
    NewspaperPage page(List<PageElement> els) =>
        NewspaperPage(id: 'p1', elements: els);

    test('flags overflow, empty, missing photo, outside margin', () {
      final issues = preflightPage(
        page([
          el('over', x: 24, y: 24, w: 100, h: 40, text: 'x' * 500),
          el('empty', x: 24, y: 100, text: '  '),
          el('photo', type: 'image', x: 24, y: 200),
          el('edge', x: 4, y: 300, w: 100, h: 40),
        ]),
      );
      final codes = issues.map((i) => i.code).toSet();
      expect(
        codes,
        containsAll([
          PreflightCode.textOverflow,
          PreflightCode.emptyBox,
          PreflightCode.missingPhoto,
          PreflightCode.outsideMargin,
        ]),
      );
      expect(issues.first.severity, PreflightSeverity.error);
    });

    test('low-res DPI, clean page passes, hidden is info only', () {
      final photo = el(
        'ph',
        type: 'image',
        x: 24,
        y: 24,
        w: 480,
        h: 300,
        extra: {'imagePath': '/tmp/a.jpg'},
      );
      final low = preflightPage(
        page([photo]),
        imagePixelSizes: {'ph': (480, 300)},
      ); // 96 DPI at 5in wide
      expect(low.single.code, PreflightCode.lowResPhoto);
      final hi = preflightPage(
        page([photo]),
        imagePixelSizes: {'ph': (2400, 1500)},
      );
      expect(hi, isEmpty);
      final hidden = el('h', x: 24, y: 24, extra: {'hidden': true});
      final issues = preflightPage(page([hidden]));
      expect(issues.single.severity, PreflightSeverity.info);
    });

    test('linked columns and bleed elements are not false-flagged', () {
      final linked = el(
        'l',
        x: 24,
        y: 24,
        text: '',
        extra: {'linkGroup': 'g', 'linkOrder': 1},
      );
      final bleed = el(
        'bl',
        type: 'image',
        x: 0,
        y: 0,
        w: 794,
        h: 200,
        extra: {'imagePath': '/tmp/b.jpg', 'bleed': true},
      );
      expect(preflightPage(page([linked, bleed])), isEmpty);
    });

    test('no false warnings: template margin, dense font, auto-fit', () {
      final headline = el(
        'h1',
        type: 'headline',
        x: 16,
        y: 100,
        w: 300,
        h: 60,
        text: 'یہ ایک ہیڈ لائن ہے',
        extra: {'autoFit': true},
      )..fontSize = 40;
      final dense = el('d1', x: 16, y: 200, w: 300, h: 80, text: 'خبر کا متن')
        ..fontSize = 6;
      expect(preflightPage(page([headline, dense])), isEmpty);
    });

    test('issue names are clean English/Urdu, no technical ids', () {
      final issues = preflightPage(
        page([el('photo-123', type: 'image', x: 24, y: 24)]),
      );
      final issue = issues.single;
      expect(issue.displayTitle(false), 'Photo box is empty');
      expect(issue.displayTitle(true), isNotEmpty);
      expect(issue.displayElement(false), 'Photo box');
      expect(issue.displayTitle(false), isNot(contains('photo-123')));
      expect(issue.displayMessage(false), isNot(contains('missingPhoto')));
    });

    test('auto fix: empty boxes, margin, font, overflow; news kept', () {
      final story = 'یہ خبر کا مکمل متن ہے جو حذف نہیں ہونا چاہیے۔ ' * 8;
      final over = el('over', x: 4, y: 24, w: 220, h: 40, text: story)
        ..fontSize = 14;
      final tiny = el('tiny', x: 24, y: 500, w: 220, h: 60, text: 'چھوٹا متن')
        ..fontSize = 4;
      final p = page([
        over,
        tiny,
        el('photo', type: 'image', x: 24, y: 600, text: ''),
        el('empty', x: 24, y: 700, text: '  '),
      ]);
      final result = autoFixPage(p);
      expect(result.emptyBoxesRemoved, 2);
      expect(p.elements.map((e) => e.id), containsAll(['over', 'tiny']));
      expect(over.text, story); // news never deleted/shortened
      expect(over.x, greaterThanOrEqualTo(preflightSafeMargin));
      expect(tiny.fontSize, preflightMinFontSize);
      expect(
        preflightPage(p).map((i) => i.code),
        isNot(contains(PreflightCode.textOverflow)),
      );
      // Idempotent: background engine can run again safely.
      expect(autoFixPage(p).total, 0);
    });

    test('auto fix project runs on every page', () {
      final project = NewspaperProject(
        id: 'proj',
        pages: [
          page([el('a', type: 'image', x: 24, y: 24, text: '')]),
          page([el('b', x: 2, y: 24, text: 'خبر')]),
        ],
      );
      final result = autoFixProject(project);
      expect(result.emptyBoxesRemoved, 1);
      expect(result.boxesMovedInside, 1);
      expect(autoFixProject(project).total, 0);
    });
  });

  group('master page + crop marks', () {
    test('master elements: peshani/date/page number, apply replaces', () {
      final p = NewspaperPage(
        id: 'p1',
        pageNumber: 3,
        elements: [el('story', x: 24, y: 300, z: 0)],
      );
      final masters = applyMaster(p, dateText: '3 Dec 2026');
      final kinds = masters.map((e) => e.extra['kind']).toSet();
      expect(
        kinds,
        containsAll(['peshani', 'date-line', 'page-number', 'tagline']),
      );
      expect(
        masters.firstWhere((e) => e.extra['kind'] == 'page-number').text,
        contains('3'),
      );
      expect(masters.every((e) => e.zIndex < 0), isTrue);
      applyMaster(p);
      expect(
        p.elements.where((e) => e.extra['master'] == true).length,
        masters.length,
      );
      expect(p.elements.any((e) => e.id == 'story'), isTrue);
    });

    test('crop marks geometry: 8 marks outside trim, bleed rect', () {
      final g = cropMarksGeometry(pageWidth: 794, pageHeight: 1123);
      expect(g.marks.length, 8);
      expect(g.bleedRect.x, -11.34);
      expect(g.bleedRect.width, closeTo(794 + 22.68, 1e-9));
      // No mark endpoint inside the trim area.
      for (final m in g.marks) {
        final inside = m.x1 > 0 && m.x1 < 794 && m.y1 > 0 && m.y1 < 1123;
        expect(inside, isFalse);
      }
      expect(elementBleeds(el('a', x: 0, y: 100), 794, 1123), isTrue);
      expect(elementBleeds(el('b', x: 100, y: 100), 794, 1123), isFalse);
    });
  });
}
