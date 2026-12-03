import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/models/project.dart';
import 'package:nigraan_newspaper_studio/services/project_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  final storage = ProjectStorage.instance;
  final created = <String>[];

  NewspaperProject make(String id, String title) {
    created.add(id);
    return NewspaperProject(id: id, title: title);
  }

  setUpAll(() async {
    docs = await Directory.systemTemp.createTemp('nns_delete_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => docs.path,
        );
  });

  tearDown(() async {
    for (final id in created) {
      await storage.delete(id);
    }
    created.clear();
  });

  tearDownAll(() async {
    if (await docs.exists()) await docs.delete(recursive: true);
  });

  test('delete sirf wohi project hatata hai, baqi safe rehte hain', () async {
    await storage.save(make('del-a', 'Pehla'));
    await storage.save(make('del-b', 'Doosra'));
    await storage.save(make('del-c', 'Teesra'));

    expect(await storage.delete('del-b'), isTrue);

    final ids = (await storage.listProjects()).map((p) => p.id).toSet();
    expect(ids, containsAll(<String>['del-a', 'del-c']));
    expect(ids, isNot(contains('del-b')));
    expect(await storage.load('del-b'), isNull);
    expect((await storage.load('del-a'))?.title, 'Pehla');
    expect((await storage.load('del-c'))?.title, 'Teesra');

    // Dobara delete / na-maujood id: false, koi crash nahi, baqi safe.
    expect(await storage.delete('del-b'), isFalse);
    expect(await storage.delete(''), isFalse);
    expect((await storage.listProjects()).length, greaterThanOrEqualTo(2));
  });

  test('pending autosave delete shuda project wapas nahi laata', () async {
    final p = make('del-auto', 'Autosave Wala');
    await storage.save(p);
    storage.autosave(p, delay: const Duration(milliseconds: 50));

    expect(await storage.delete('del-auto'), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(await storage.load('del-auto'), isNull);
    final ids = (await storage.listProjects()).map((e) => e.id);
    expect(ids, isNot(contains('del-auto')));
  });
}
