import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/screens/page_designer_screen.dart';

Future<void> pumpDesigner(WidgetTester tester, NewspaperProject project) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: PageDesignerScreen(key: UniqueKey(), project: project),
    ),
  );
  await tester.pump();
}

/// Bottom line horizontal scroll hoti hai, is liye tap se pehle
/// label ko visible kar lo (merged group ke aakhri features bhi).
Future<void> tapLabel(WidgetTester tester, String label) async {
  // Main tool band list mein ho to pehle hamburger kholo.
  if (find.text(label).evaluate().isEmpty &&
      [
        'Add',
        'Font',
        'Photo',
        'Shape',
        'Layout',
        'Page',
        'Edit',
      ].contains(label)) {
    await tester.tap(find.byTooltip('Menu'));
    await tester.pump();
  }
  final finder = find.text(label);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

/// Add > Text/Photo/Table > Text (merged group flow).
Future<void> addTextElement(WidgetTester tester) async {
  await tapLabel(tester, 'Add');
  await tapLabel(tester, 'Text/Photo/Table');
  await tapLabel(tester, 'Text');
}

/// Add > Line/Banner > Line (merged group flow).
Future<void> addLineElement(WidgetTester tester) async {
  await tapLabel(tester, 'Add');
  await tapLabel(tester, 'Line/Banner');
  await tapLabel(tester, 'Line');
}

/// Tick tooltip se tap karo: Page setup line mein Portrait/
/// Landscape ke selected segment par bhi Icons.check hota hai.
Future<void> tapTick(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Tick — one step back'));
  await tester.pump();
}

Future<void> tapCross(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Cross — one step back'));
  await tester.pump();
}

PageElement mastheadOf(NewspaperProject project) =>
    project.pages.first.elements.firstWhere((e) => e.type == 'masthead');

void main() {
  testWidgets('drill-in: main -> merged groups -> features, tick/cross/back', (
    tester,
  ) async {
    final project = NewspaperProject.create();
    await pumpDesigner(tester, project);

    // Shuru mein bottom tools nahi; hamburger se narrow list.
    expect(find.text('Add'), findsNothing);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pump();
    for (final label in [
      'Add',
      'Font',
      'Photo',
      'Shape',
      'Layout',
      'Page',
      'Edit',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('News Paste'), findsNothing);
    // Neeche left Cross, right Tick hamesha nazar aate hain.
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);
    expect(
      tester.getTopLeft(find.byTooltip('Cross — one step back')).dx,
      lessThan(tester.getTopLeft(find.byTooltip('Tick — one step back')).dx),
    );
    expect(find.byIcon(Icons.menu), findsOneWidget);
    expect(find.text('Layout'), findsOneWidget);
    // Layout tap: sub-tools usi narrow list mein.
    await tester.tap(find.text('Layout'));
    await tester.pump();
    expect(find.text('Layout'), findsNothing);
    expect(find.text('Arrange'), findsOneWidget);
    await tapTick(tester);
    expect(find.text('Add'), findsOneWidget);

    // Page tap -> merged groups usi line mein, main tools gayab.
    // Size/Preset alag nahi, Page setup ke andar merged hain;
    // Zoom/Export bhi ek group hai.
    await tapLabel(tester, 'Page');
    for (final label in ['Page setup', 'Columns', 'Zoom/Export']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    for (final label in [
      'Size',
      'Preset',
      'Column text',
      'Zoom',
      'Master page',
      'Preflight check',
      'PNG export',
      'JPG export',
    ]) {
      expect(find.text(label), findsNothing, reason: label);
    }
    expect(find.text('Add'), findsNothing);

    // Page setup tap -> Size + Preset features EK hi line mein,
    // Size pehle, Preset baad mein; Broadsheet 8 col pehle preset.
    await tapLabel(tester, 'Page setup');
    for (final label in [
      'Size',
      'Page size:',
      'Broadsheet 381×578',
      'Preset',
      'Preset:',
      'Broadsheet • 8 col',
      'Berliner • 6 col',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(
      tester.getTopLeft(find.text('Size')).dy,
      lessThan(tester.getTopLeft(find.text('Preset')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Broadsheet • 8 col')).dy,
      lessThan(tester.getTopLeft(find.text('Berliner • 6 col')).dy),
    );
    expect(find.text('Master page'), findsNothing);

    // Tick = ek step wapas (Page groups).
    await tapTick(tester);
    expect(find.text('Page setup'), findsOneWidget);
    expect(find.text('Broadsheet • 8 col'), findsNothing);

    // Columns group: Columns chips + Column text ek hi line mein
    // (group label + andar ka label, is liye dono 2,2).
    // 8 chip sab se samne, 2/3/4/5/6 sab maujood.
    await tapLabel(tester, 'Columns');
    expect(find.text('Columns'), findsNWidgets(2));
    expect(find.text('Column text'), findsNWidgets(2));
    var lastDy = double.negativeInfinity;
    for (final c in ['8', '2', '3', '4', '5', '6']) {
      expect(find.text(c), findsOneWidget, reason: '$c columns chip');
      final dy = tester.getTopLeft(find.text(c)).dy;
      expect(dy, greaterThan(lastDy), reason: '$c chip order');
      lastDy = dy;
    }
    await tapLabel(tester, '8');
    expect(mastheadOf(project).extra['columns'], 8);

    // Android back = ek step wapas, phir main tools.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Columns'), findsOneWidget);
    expect(find.text('8'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Add'), findsOneWidget);

    // Add groups: Text/Photo/Table aur Line/Banner merged.
    await tapLabel(tester, 'Add');
    for (final label in [
      'News Paste',
      'Text/Photo/Table',
      'Line/Banner',
      'Rank/Lead',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tapLabel(tester, 'Text/Photo/Table');
    for (final label in ['Text', 'Image', 'Table']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('News Paste'), findsNothing);

    // Cross = ek step wapas (Add groups), phir Line/Banner.
    await tapCross(tester);
    expect(find.text('Text/Photo/Table'), findsOneWidget);
    expect(find.text('Text'), findsNothing);
    await tapLabel(tester, 'Line/Banner');
    expect(find.text('Line'), findsOneWidget);
    expect(find.text('Banner'), findsOneWidget);

    // Cross dobara: pehle Add groups, phir main tools.
    await tapCross(tester);
    expect(find.text('Line/Banner'), findsOneWidget);
    expect(find.text('Line'), findsNothing);
    await tapCross(tester);
    expect(find.text('Add'), findsOneWidget);
    expect(find.text('News Paste'), findsNothing);
  });

  testWidgets('Broadsheet preset aur Broadsheet size dono 8 columns', (
    tester,
  ) async {
    // Preset chip (Page > Page setup line ke Preset hisse mein).
    var project = NewspaperProject.create();
    await pumpDesigner(tester, project);
    expect(mastheadOf(project).extra['columns'], 6); // seed 6-grid
    await tapLabel(tester, 'Page');
    await tapLabel(tester, 'Page setup');
    await tapLabel(tester, 'Broadsheet • 8 col');
    expect(project.pages.first.width, PageSizes.broadsheet.width);
    expect(mastheadOf(project).extra['columns'], 8);

    // Page size chip (usi Page setup line ke Size hisse mein).
    project = NewspaperProject.create();
    await pumpDesigner(tester, project);
    await tapLabel(tester, 'Page');
    await tapLabel(tester, 'Page setup');
    await tapLabel(tester, 'Broadsheet 381×578');
    expect(project.pages.first.width, PageSizes.broadsheet.width);
    expect(mastheadOf(project).extra['columns'], 8);
  });

  testWidgets('nayi masthead default 8, purani saved columns mehfooz', (
    tester,
  ) async {
    // Bina masthead wali page: nayi masthead 8 columns.
    final fresh = NewspaperProject(
      id: 'fresh',
      pages: [
        NewspaperPage(
          id: 'p1',
          elements: [
            PageElement(id: 't1', type: 'text', text: 'khabar', y: 300),
          ],
        ),
      ],
    );
    await pumpDesigner(tester, fresh);
    expect(mastheadOf(fresh).extra['columns'], 8);

    // Purana project: saved 4 columns waisay hi rahen.
    final old = NewspaperProject(
      id: 'old',
      pages: [
        NewspaperPage(
          id: 'p1',
          elements: [
            PageElement(
              id: 'm1',
              type: 'masthead',
              text: 'روزنامہ نگراں',
              extra: {'columns': 4},
            ),
          ],
        ),
      ],
    );
    await pumpDesigner(tester, old);
    expect(mastheadOf(old).extra['columns'], 4);
  });

  testWidgets('Delete AppBar mein visible, undo se wapas, locked disabled', (
    tester,
  ) async {
    final project = NewspaperProject.create();
    await pumpDesigner(tester, project);
    expect(find.byTooltip('Delete'), findsNothing);

    // Text add (Add > Text/Photo/Table > Text) -> select +
    // Font merged groups + Delete visible.
    final before = project.pages.first.elements.length;
    await addTextElement(tester);
    expect(project.pages.first.elements.length, before + 1);
    for (final label in [
      'Edit text',
      'Style',
      'Size',
      'Align',
      'Spacing',
      'Colour',
      'Highlight',
      'Outline',
      'Shadow',
      'Border',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.byTooltip('Delete'), findsOneWidget);

    // Delete -> gayab, Undo -> wapas.
    await tester.tap(find.byTooltip('Delete'));
    await tester.pump();
    expect(project.pages.first.elements.length, before);
    expect(find.byTooltip('Delete'), findsNothing);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(project.pages.first.elements.length, before + 1);

    // Line add (Add > Line/Banner > Line) -> Shape merged
    // groups + Delete visible.
    final seedLines = project.pages.first.elements
        .where((e) => e.type == 'line')
        .length;
    await tapTick(tester); // Font -> main
    await addLineElement(tester);
    for (final label in ['Shapes', 'Line style', 'Size/Rotate']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.byTooltip('Delete'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete'));
    await tester.pump();
    expect(
      project.pages.first.elements.where((e) => e.type == 'line').length,
      seedLines, // sirf seed wali lines
    );
  });

  testWidgets('locked element par Delete visible lekin disabled', (
    tester,
  ) async {
    final project = NewspaperProject.create();
    await pumpDesigner(tester, project);
    await addTextElement(tester);
    // Font groups -> main -> Edit; wahan pehle sirf Element
    // group hai, Lock/Delete/Duplicate us ke andar merged hain.
    await tapTick(tester);
    await tapLabel(tester, 'Edit');
    expect(find.text('Element'), findsOneWidget);
    expect(find.byTooltip('Lock'), findsNothing);
    expect(find.byTooltip('Duplicate'), findsNothing);
    await tapLabel(tester, 'Element');
    expect(find.text('Element'), findsOneWidget); // group label
    expect(find.byTooltip('Duplicate'), findsOneWidget);
    await tester.tap(find.byTooltip('Lock'));
    await tester.pump();
    expect(find.byTooltip('Unlock'), findsOneWidget);
    // AppBar + Edit > Element line dono Delete disabled.
    final deleteButtons = tester
        .widgetList<IconButton>(
          find.ancestor(
            of: find.byTooltip('Delete'),
            matching: find.byType(IconButton),
          ),
        )
        .toList();
    expect(deleteButtons, hasLength(2));
    expect(deleteButtons.every((b) => b.onPressed == null), isTrue);
  });

  testWidgets('photo tap par Photo merged groups (auto-switch) + Delete', (
    tester,
  ) async {
    final project = NewspaperProject(
      id: 'photo',
      pages: [
        NewspaperPage(
          id: 'p1',
          elements: [
            PageElement(
              id: 'm1',
              type: 'masthead',
              text: 'روزنامہ نگراں',
              extra: {'columns': 8},
            ),
            PageElement(
              id: 'img1',
              type: 'image',
              text: 'Photo',
              x: 24,
              y: 300,
              width: 320,
              height: 240,
            ),
          ],
        ),
      ],
    );
    await pumpDesigner(tester, project);
    await tester.tap(find.byIcon(Icons.image_outlined));
    await tester.pump();
    expect(find.text('Change photo'), findsOneWidget);
    expect(find.text('Adjust'), findsOneWidget);
    expect(find.text('Box/Shape'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsOneWidget);
    // Box/Shape features usi line mein: Box size + Shape.
    await tapLabel(tester, 'Box/Shape');
    expect(find.text('Box size'), findsOneWidget);
    expect(find.text('Box width'), findsOneWidget);
    expect(find.text('Box height'), findsOneWidget);
    expect(find.text('Shape'), findsOneWidget);
    // Adjust features usi line mein: Photo zoom + Pan + Reset
    // (Photo zoom group label + slider label, is liye 2).
    await tapTick(tester);
    await tapLabel(tester, 'Adjust');
    expect(find.text('Photo zoom'), findsNWidgets(2));
    expect(find.text('Pan'), findsOneWidget);
    expect(find.text('Left / Right'), findsOneWidget);
    expect(find.text('Up / Down'), findsOneWidget);
    expect(find.text('Reset'), findsOneWidget);
    // Double-tap recognizer ka timer khatam ho jaye.
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets(
    'saare merged groups ke features render hote hain (koi option gayab nahi)',
    (tester) async {
      final project = NewspaperProject.create();
      await pumpDesigner(tester, project);

      /// Group kholo, us ke saare merged section labels check
      /// karo (label -> kitni dafa: group label + andar ka
      /// label/chip ho to 2), phir Tick se wapas groups par.
      Future<void> openGroup(String label, Map<String, int> expected) async {
        await tapLabel(tester, label);
        expect(tester.takeException(), isNull, reason: label);
        for (final entry in expected.entries) {
          expect(
            find.text(entry.key),
            findsNWidgets(entry.value),
            reason: '$label > ${entry.key}',
          );
        }
        await tester.tap(find.byTooltip('Tick — one step back'));
        await tester.pump();
      }

      Future<void> toMain() async {
        await tester.tap(find.byTooltip('Tick — one step back'));
        await tester.pump();
      }

      // Text box: saare text options side list mein line by line.
      await addTextElement(tester);
      for (final label in [
        'Edit text',
        'Style',
        'Size',
        'Align',
        'Spacing',
        'Colour',
        'Highlight',
        'Outline',
        'Shadow',
        'Border',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(tester.takeException(), isNull);
      await toMain();

      // Layout merged groups.
      await tapLabel(tester, 'Layout');
      for (final group in {
        'Arrange': {
          'Align': 1,
          'Layer': 1,
          'Lock/Hide': 1,
          'Multi-select': 2,
          'Position': 1,
        },
        'Box/Style': {
          'Border': 2,
          'Inset': 2,
          'Rotate': 1,
          'Opacity': 2,
          'Gradient': 1,
          'Style': 1,
        },
        'Columns/Wrap': {'Wrap': 1, 'Columns/Continuation': 2},
      }.entries) {
        await openGroup(group.key, group.value);
      }
      await toMain();

      // Page merged groups.
      await tapLabel(tester, 'Page');
      for (final group in {
        'Page setup': {'Size': 1, 'Preset': 1, 'Broadsheet • 8 col': 1},
        'Columns': {'Columns': 2, 'Column text': 2},
        'Zoom/Export': {
          'Zoom': 1,
          'Export/Check': 1,
          'Master page': 1,
          'Preflight check': 1,
          'PNG export': 1,
          'JPG export': 1,
        },
      }.entries) {
        await openGroup(group.key, group.value);
      }
      await toMain();

      // Shape merged groups (line add kar ke) + shapes library.
      await addLineElement(tester);
      for (final group in {
        'Shapes': {'Shapes:': 1},
        'Line style': {'Line colour': 1, 'Gradient': 1},
        'Size/Rotate': {'Size': 1, 'Rotate': 1, 'Opacity': 2},
      }.entries) {
        await openGroup(group.key, group.value);
      }
      await toMain();

      // Photo line render (photo select nahi hai).
      await tapLabel(tester, 'Photo');
      expect(find.text('Add photo'), findsOneWidget);
      await toMain();

      // Edit > Element: Lock/Delete/Duplicate merged group mein.
      await tapLabel(tester, 'Edit');
      expect(find.text('Element'), findsOneWidget);
      expect(find.byTooltip('Duplicate'), findsNothing);
      await tapLabel(tester, 'Element');
      expect(find.text('Element'), findsOneWidget); // group label
      expect(find.byTooltip('Duplicate'), findsOneWidget);
      expect(find.byTooltip('Lock'), findsOneWidget);
      // AppBar + Element line, dono Delete.
      expect(find.byTooltip('Delete'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );
}
