import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';

void main() {
  test('project JSON round-trips with branding and elements', () {
    final p = NewspaperProject.create(title: 'Test')
      ..pages.first.elements.add(PageElement.bannerBox('سرخی'))
      ..pages.first.elements.add(PageElement.imageBox('/tmp/a.jpg'));
    final back = NewspaperProject.decode(p.encode());
    expect(back.title, 'Test');
    expect(back.newspaperName, 'روزنامہ نگراں');
    expect(back.pages.first.elements.length, 2);
    expect(back.pages.first.elements[1].imagePath, '/tmp/a.jpg');
    expect(back.pages.first.elements[0].type, PageElementType.banner);
  });
}
