import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/screens/home_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpHome(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 300)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('Magic Box home: English, 12 tools in 2-column cards, tabs', (
    tester,
  ) async {
    await _pumpHome(tester);

    expect(find.text('Nigraan Newspaper Studio'), findsOneWidget);
    expect(find.byIcon(Icons.language), findsOneWidget);
    expect(find.text('Write / paste news'), findsOneWidget);
    expect(find.text('Add a photo'), findsOneWidget);
    expect(find.text('Design page / PDF'), findsOneWidget);
    for (final label in [
      'Write News',
      'Urdu Composing',
      'Add Photo',
      'Page Designer',
      'Templates',
      'Headline Style',
      'Masthead Maker',
      'PDF Export',
      'Newspaper Cutting',
      'Pro Tools',
      'My Projects',
      'Settings',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    final grid = tester.widget<GridView>(find.byType(GridView).first);
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 2);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Create'), findsOneWidget);
    expect(find.text('Projects'), findsOneWidget);
    expect(find.text('Export'), findsOneWidget);
  });

  testWidgets('Create tab keeps the 3 guided steps', (tester) async {
    await _pumpHome(tester);
    await tester.tap(find.text('Create'));
    await tester.pump();
    expect(find.text('Write / paste news'), findsOneWidget);
    expect(find.text('Add a photo'), findsOneWidget);
    expect(find.text('Design page / PDF'), findsOneWidget);
    expect(find.text('Write with Urdu Composing'), findsOneWidget);
    expect(find.text('Make PDF directly (A3/A4)'), findsOneWidget);
  });
}
