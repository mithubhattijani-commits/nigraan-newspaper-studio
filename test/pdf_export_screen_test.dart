import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/screens/pdf_export_screen.dart';
import 'package:nigraan_newspaper_studio/services/pdf_export_service.dart';

void main() {
  testWidgets('two different custom pages default to Auto, not forced', (
    tester,
  ) async {
    final project = NewspaperProject.create();
    project.pages.first.applyCustomSizeMm(300, 400);
    project.addPage().applyCustomSizeMm(250, 350);
    await tester.pumpWidget(
      MaterialApp(home: PdfExportScreen(project: project)),
    );
    final auto = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'Auto (page size)'),
    );
    final custom = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'Custom'),
    );
    expect(auto.selected, isTrue);
    expect(custom.selected, isFalse);
    expect(find.textContaining('mukhtalif hain'), findsOneWidget);
  });

  testWidgets('same custom size pages default to Custom', (tester) async {
    final project = NewspaperProject.create();
    project.pages.first.applyCustomSizeMm(300, 400);
    project.addPage().applyCustomSizeMm(300, 400);
    await tester.pumpWidget(
      MaterialApp(home: PdfExportScreen(project: project)),
    );
    final custom = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'Custom'),
    );
    expect(custom.selected, isTrue);
  });

  test('italic/underline/highlight/outline/shadow change PDF raster', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    NewspaperProject make(Map<String, dynamic> extra) {
      final project = NewspaperProject.create();
      project.pages.first.elements.add(
        PageElement(
          id: 'h',
          type: 'headline',
          text: 'سرخی خبر',
          x: 24,
          y: 24,
          width: 500,
          height: 120,
          fontSize: 48,
          extra: extra,
        ),
      );
      return project;
    }

    final plain = await PdfExportService.buildPdf(make({}));
    final styled = await PdfExportService.buildPdf(
      make({
        'italic': true,
        'underline': true,
        'highlightMode': 'line',
        'highlightColorValue': 0xFFFFFF00,
        'strokeWidth': 2.0,
        'strokeColorValue': 0xFFB71C1C,
        'shadowBlur': 6.0,
        'shadowDx': 4.0,
        'shadowDy': 4.0,
      }),
    );
    expect(latin1.decode(styled.take(4).toList()), '%PDF');
    expect(styled.length, isNot(plain.length));
  });
}
