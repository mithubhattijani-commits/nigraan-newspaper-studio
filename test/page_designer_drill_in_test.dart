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

PageElement mastheadOf(NewspaperProject project) =>
    project.pages.first.elements.firstWhere((e) => e.type == 'masthead');

void main() {
  testWidgets('drill-in: main -> sub-tools -> features, tick/cross/back', (
    tester,
  ) async {
    final project = NewspaperProject.create();
    await pumpDesigner(tester, project);

    // Level 0: sirf main tools ki ek line.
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
    expect(find.text('Khabar Paste'), findsNothing);
    expect(find.byIcon(Icons.check), findsNothing);
    expect(find.byIcon(Icons.close), findsNothing);

    // Page tap -> sub-tools usi line mein, main tools gayab.
    await tester.tap(find.text('Page'));
    await tester.pump();
    for (final label in [
      'Size',
      'Preset',
      'Columns',
      'Column text',
      'Zoom',
      'Master page',
      'Preflight check',
      'PNG export',
      'JPG export',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Add'), findsNothing);

    // Preset tap -> features usi line mein; Broadsheet 8 col pehle.
    await tester.tap(find.text('Preset'));
    await tester.pump();
    expect(find.text('Broadsheet • 8 col'), findsOneWidget);
    expect(find.text('Berliner • 6 col'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Broadsheet • 8 col')).dx,
      lessThan(tester.getTopLeft(find.text('Berliner • 6 col')).dx),
    );
    expect(find.text('Master page'), findsNothing);

    // Tick = ek step wapas (sub-tools).
    await tester.tap(find.byIcon(Icons.check));
    await tester.pump();
    expect(find.text('Preset'), findsOneWidget);
    expect(find.text('Broadsheet • 8 col'), findsNothing);

    // Columns features: 8 chip sab se samne, 2/3/4/5/6 sab maujood.
    await tester.tap(find.text('Columns'));
    await tester.pump();
    var lastDx = -1.0;
    for (final c in ['8', '2', '3', '4', '5', '6']) {
      expect(find.text(c), findsOneWidget, reason: '$c columns chip');
      final dx = tester.getTopLeft(find.text(c)).dx;
      expect(dx, greaterThan(lastDx), reason: '$c chip order');
      lastDx = dx;
    }
    await tester.tap(find.text('8'));
    await tester.pump();
    expect(mastheadOf(project).extra['columns'], 8);

    // Android back = ek step wapas, phir main tools.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Columns'), findsOneWidget);
    expect(find.text('8'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Add'), findsOneWidget);

    // Cross bhi ek step wapas.
    await tester.tap(find.text('Add'));
    await tester.pump();
    expect(find.text('Khabar Paste'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(find.text('Add'), findsOneWidget);
    expect(find.text('Khabar Paste'), findsNothing);
  });

  testWidgets('Broadsheet preset aur Broadsheet size dono 8 columns', (
    tester,
  ) async {
    // Preset chip.
    var project = NewspaperProject.create();
    await pumpDesigner(tester, project);
    expect(mastheadOf(project).extra['columns'], 6); // seed 6-grid
    await tester.tap(find.text('Page'));
    await tester.pump();
    await tester.tap(find.text('Preset'));
    await tester.pump();
    await tester.tap(find.text('Broadsheet • 8 col'));
    await tester.pump();
    expect(project.pages.first.width, PageSizes.broadsheet.width);
    expect(mastheadOf(project).extra['columns'], 8);

    // Page size chip.
    project = NewspaperProject.create();
    await pumpDesigner(tester, project);
    await tester.tap(find.text('Page'));
    await tester.pump();
    await tester.tap(find.text('Size'));
    await tester.pump();
    await tester.tap(find.text('Broadsheet 381×578'));
    await tester.pump();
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

    // Text add -> select + Font sub-tools + Delete visible.
    final before = project.pages.first.elements.length;
    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.tap(find.text('Text'));
    await tester.pump();
    expect(project.pages.first.elements.length, before + 1);
    expect(find.text('Style'), findsOneWidget); // Font sub-tools
    expect(find.byTooltip('Delete'), findsOneWidget);

    // Delete -> gayab, Undo -> wapas.
    await tester.tap(find.byTooltip('Delete'));
    await tester.pump();
    expect(project.pages.first.elements.length, before);
    expect(find.byTooltip('Delete'), findsNothing);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(project.pages.first.elements.length, before + 1);

    // Line add -> Shape sub-tools + Delete visible.
    final seedLines = project.pages.first.elements
        .where((e) => e.type == 'line')
        .length;
    await tester.tap(find.byIcon(Icons.check)); // Font -> main
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.tap(find.text('Line'));
    await tester.pump();
    expect(find.text('Shapes'), findsOneWidget);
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
    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.tap(find.text('Text'));
    await tester.pump();
    // Font sub-tools -> main -> Edit line, wahan se lock.
    await tester.tap(find.byIcon(Icons.check));
    await tester.pump();
    await tester.tap(find.text('Edit'));
    await tester.pump();
    await tester.tap(find.byTooltip('Lock'));
    await tester.pump();
    expect(find.byTooltip('Unlock'), findsOneWidget);
    // AppBar + Edit line dono Delete disabled.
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

  testWidgets('photo tap par Photo sub-tools (auto-switch) + Delete', (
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
    expect(find.text('Photo badlein'), findsOneWidget);
    expect(find.text('Box size'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsOneWidget);
    // Box size features usi line mein.
    await tester.tap(find.text('Box size'));
    await tester.pump();
    expect(find.text('Box width'), findsOneWidget);
    expect(find.text('Box height'), findsOneWidget);
    // Double-tap recognizer ka timer khatam ho jaye.
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets(
    'saare sub-tools ke features render hote hain (koi option gayab nahi)',
    (tester) async {
      final project = NewspaperProject.create();
      await pumpDesigner(tester, project);

      Future<void> openSub(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.pump();
        await tester.tap(find.text(label));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: label);
        await tester.tap(find.byTooltip('Tick — ek step wapas')); // features -> sub-tools
        await tester.pump();
      }

      Future<void> toMain() async {
        await tester.tap(find.byTooltip('Tick — ek step wapas')); // sub-tools -> main
        await tester.pump();
      }

      // Font features (text add kar ke).
      await tester.tap(find.text('Add'));
      await tester.pump();
      await tester.tap(find.text('Text'));
      await tester.pump();
      for (final sub in [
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
        await openSub(sub);
      }
      await toMain();

      // Layout features.
      await tester.tap(find.text('Layout'));
      await tester.pump();
      for (final sub in [
        'Wrap',
        'Columns/Baqia',
        'Border',
        'Inset',
        'Rotate',
        'Align',
        'Layer',
        'Hide',
        'Multi-select',
        'Opacity',
        'Gradient',
        'Style',
        'X/Y/W/H',
      ]) {
        await openSub(sub);
      }
      await toMain();

      // Page features.
      await tester.tap(find.text('Page'));
      await tester.pump();
      for (final sub in ['Size', 'Preset', 'Columns', 'Column text', 'Zoom']) {
        await openSub(sub);
      }
      await toMain();

      // Shape features (line add kar ke) + shapes library.
      await tester.tap(find.text('Add'));
      await tester.pump();
      await tester.tap(find.text('Line'));
      await tester.pump();
      for (final sub in [
        'Shapes',
        'Line colour',
        'Size',
        'Gradient',
        'Rotate',
        'Opacity',
      ]) {
        await openSub(sub);
      }
      await toMain();

      // Photo + Edit line render.
      await tester.tap(find.text('Photo'));
      await tester.pump();
      expect(find.text('Photo lagayein'), findsOneWidget);
      await toMain();
      await tester.tap(find.text('Edit'));
      await tester.pump();
      expect(find.byTooltip('Duplicate'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
