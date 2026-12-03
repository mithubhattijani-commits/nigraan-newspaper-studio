import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/screens/home_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpHome(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(900, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
  // Loading (project list, platform channel) khatam honay dein;
  // remote/update check test mein fail ho kar defaults par rehta hai.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 300)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('home par 3 bare numbered steps samne hain', (tester) async {
    await _pumpHome(tester);

    expect(find.text('1. Khabar likhein / paste karein'), findsOneWidget);
    expect(find.text('2. Photo lagayein'), findsOneWidget);
    expect(find.text('3. Page banayein / PDF'), findsOneWidget);

    // Step 1 ke andar Urdu Composing ka chhota option,
    // Step 3 ke andar seedha PDF ka wazeh rasta.
    expect(find.text('Urdu Composing se likhein'), findsOneWidget);
    expect(find.text('Seedha PDF banayein (A3/A4)'), findsOneWidget);

    // Guided: shuru mein Step 1 'Agla step' highlight hai.
    expect(find.text('Agla step'), findsOneWidget);
  });

  testWidgets('Mazeed Tools mein baqi saare options hain', (tester) async {
    await _pumpHome(tester);

    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('Mazeed Tools'),
      200,
      scrollable: scrollable,
    );
    expect(find.text('Mazeed Tools'), findsOneWidget);

    // Koi purana option delete nahi: sab Mazeed Tools mein maujood hain.
    for (final label in [
      'Templates',
      'Headline Style',
      'Newspaper Cutting',
      'Masthead Maker',
      'Pro Tools',
      'PDF Banayein',
      'Auto Layout / Design',
      'Page Manager',
      'New Newspaper',
      'Open',
      'My Projects',
      'Settings',
    ]) {
      await tester.scrollUntilVisible(
        find.text(label),
        200,
        scrollable: scrollable,
      );
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });
}
