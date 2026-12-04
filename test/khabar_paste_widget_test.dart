import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/screens/page_designer_screen.dart';

void main() {
  testWidgets('Khabar Paste dialog: style/columns/photo choices apply', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Empty clipboard in tests.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final project = NewspaperProject.create();
    await tester.pumpWidget(
      MaterialApp(home: PageDesignerScreen(project: project)),
    );
    await tester.pump();

    // Hamburger list se Add, phir sub-tools usi list mein.
    expect(find.text('News Paste'), findsNothing);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.tap(find.text('News Paste'));
    await tester.pumpAndSettle();

    // All layout choices are offered in the dialog.
    for (final label in [
      'Featured',
      'Standard',
      'Small',
      'Breaking',
      'Highlight',
      'Single',
      'Double',
      'Multi',
      'No photo',
      'Photo box',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }

    await tester.enterText(
      find.byType(TextField).first,
      'بڑی خبر کی سرخی\nذیلی سرخی یہ ہے\nخلاصہ پیرا یہاں ہے۔\n\n'
      'اصل خبر کا متن یہاں تفصیل سے لکھا گیا ہے تاکہ صفحے پر لگ سکے۔',
    );
    await tester.tap(find.text('Breaking'));
    await tester.tap(find.text('Single'));
    await tester.tap(find.text('Photo box'));
    await tester.pump();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    final elements = project.pages.first.elements;
    final headline = elements.firstWhere(
      (e) =>
          e.extra['kind'] == 'story-headline' &&
          e.extra['khabarStyle'] == 'breaking',
    );
    expect(headline.text, 'بڑی خبر کی سرخی');
    expect(headline.extra['khabarStyle'], 'breaking');
    expect(headline.backgroundColorValue, 0xFFB71C1C);
    expect(elements.any((e) => e.extra['kind'] == 'breaking-tag'), isTrue);
    expect(elements.any((e) => e.extra['kind'] == 'deck'), isTrue);
    expect(elements.any((e) => e.extra['kind'] == 'summary'), isTrue);
    final bodies = elements
        .where((e) => e.extra['kind'] == 'khabar-body')
        .toList();
    expect(bodies, hasLength(1)); // Single column
    expect(bodies.single.text, contains('اصل خبر کا متن'));
    expect(
      elements.any(
        (e) => e.type == 'image' && e.extra['kind'] == 'khabar-image',
      ),
      isTrue,
    );
  });
}
