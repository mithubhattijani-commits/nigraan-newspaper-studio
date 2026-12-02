import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/services/user_templates.dart';

void main() {
  test('user template JSON round-trip aur fresh page ids', () {
    final page = NewspaperPage(
      id: 'page-1',
      width: 1123,
      height: 1587,
      elements: [
        PageElement(
          id: 'masthead-1',
          type: 'masthead',
          text: 'روزنامہ نگراں',
          extra: {'mastheadStyle': 'Black Bar', 'mastheadShape': 'globe'},
        ),
        PageElement.textBox('خبر', x: 24, y: 200),
      ],
    );
    final t = UserTemplate(id: 'tpl-1', name: 'Mera Front', page: page);
    final back = UserTemplate.fromJson(t.toJson());
    expect(back.name, 'Mera Front');
    expect(back.isA3, isTrue);
    expect(back.elementCount, 2);
    expect(back.page.elements.first.extra['mastheadShape'], 'globe');

    final fresh = back.freshPage();
    expect(fresh.width, 1123);
    expect(fresh.elements.length, 2);
    // Fresh ids: apply karne par purane ids se takrao nahi.
    expect(fresh.elements.first.id, isNot('masthead-1'));
    expect(fresh.elements.first.text, 'روزنامہ نگراں');
  });
}
