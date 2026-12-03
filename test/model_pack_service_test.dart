import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nigraan_newspaper_studio/services/model_pack_service.dart';

/// Offline fake: serves [body] in small chunks, honours Range unless
/// [honourRange] is false, or fails with [statusCode].
class _FakeClient extends http.BaseClient {
  _FakeClient(this.body, {this.honourRange = true, this.statusCode = 200});

  final List<int> body;
  final bool honourRange;
  final int statusCode;
  int requests = 0;
  String? lastRangeHeader;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests++;
    lastRangeHeader = request.headers['Range'];
    if (statusCode != 200) {
      return http.StreamedResponse(
        Stream.value(utf8.encode('error')),
        statusCode,
      );
    }
    var start = 0;
    var status = 200;
    final range = lastRangeHeader;
    if (honourRange && range != null) {
      start = int.parse(range.replaceAll(RegExp(r'[^0-9]'), ''));
      if (start >= body.length) {
        return http.StreamedResponse(const Stream.empty(), 416);
      }
      status = 206;
    }
    final slice = body.sublist(start);
    final chunks = <List<int>>[
      for (var i = 0; i < slice.length; i += 2)
        slice.sublist(i, (i + 2).clamp(0, slice.length)),
    ];
    return http.StreamedResponse(
      Stream.fromIterable(chunks),
      status,
      contentLength: slice.length,
    );
  }
}

// 'abc' — published SHA-256 test vector, so the fake pack hash is known
// independently of the implementation under test.
const _abcSha256 =
    'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';

ModelPack _pack({String? sha256 = _abcSha256, int sizeBytes = 3}) => ModelPack(
  id: 'test-pack',
  name: 'Test Pack',
  fileName: 'test.onnx',
  url: 'https://example.com/test.onnx',
  sizeBytes: sizeBytes,
  sha256: sha256,
  license: 'Apache-2.0',
);

void main() {
  group('Sha256 published vectors', () {
    test('empty, abc, 56-byte boundary, chunked million-a', () {
      expect(
        Sha256().digestHex(),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect((Sha256()..add(utf8.encode('abc'))).digestHex(), _abcSha256);
      expect(
        (Sha256()..add(
              utf8.encode(
                'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
              ),
            ))
            .digestHex(),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
      final chunked = Sha256();
      final chunk = List<int>.filled(1000, 0x61); // 'a'
      for (var i = 0; i < 1000; i++) {
        chunked.add(chunk);
      }
      expect(
        chunked.digestHex(),
        'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0',
      );
    });
  });

  group('registry', () {
    test('unique ids, https URLs, sizes and hashes present', () {
      final ids = modelPacks.map((p) => p.id).toSet();
      expect(ids.length, modelPacks.length);
      for (final pack in modelPacks) {
        expect(pack.url, startsWith('https://'), reason: pack.id);
        expect(pack.sizeBytes, greaterThan(0), reason: pack.id);
        expect(
          pack.sha256,
          matches(RegExp(r'^[0-9a-f]{64}$')),
          reason: pack.id,
        );
        expect(pack.license, isNotEmpty, reason: pack.id);
      }
      final service = ModelPackService(client: _FakeClient(const []));
      expect(
        service.totalDownloadSizeBytes,
        modelPacks.fold<int>(0, (sum, p) => sum + p.sizeBytes),
      );
      expect(service.packById('u2netp').fileName, 'u2netp.onnx');
      expect(() => service.packById('nope'), throwsArgumentError);
    });
  });

  group('ModelPackService', () {
    late Directory tempDir;
    late _FakeClient client;
    late ModelPackService service;
    late ModelPack pack;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('model_pack_test');
      client = _FakeClient(utf8.encode('abc'));
      pack = _pack();
      service = ModelPackService(
        client: client,
        baseDirProvider: () async => tempDir,
        packs: [pack],
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('download verifies, renames into place, reports progress', () async {
      final progress = <ModelPackProgress>[];
      final file = await service.ensureDownloaded(
        pack,
        onProgress: progress.add,
      );

      expect(await file.readAsString(), 'abc');
      expect(file.path, endsWith('models/test.onnx'));
      expect(await File('${file.path}.part').exists(), isFalse);
      expect(await service.isInstalled(pack), isTrue);
      expect(await service.isInstalled(pack, verifyHash: true), isTrue);
      expect(progress, isNotEmpty);
      expect(progress.last.receivedBytes, 3);
      expect(progress.last.fraction, 1.0);
      for (var i = 1; i < progress.length; i++) {
        expect(
          progress[i].receivedBytes,
          greaterThanOrEqualTo(progress[i - 1].receivedBytes),
        );
      }
    });

    test('download-once: installed pack makes no HTTP request', () async {
      await service.ensureDownloaded(pack);
      expect(client.requests, 1);
      await service.ensureDownloaded(pack);
      await service.download(pack);
      expect(client.requests, 1);
    });

    test('resumes a leftover .part with a Range request', () async {
      final file = await service.fileFor(pack);
      await File('${file.path}.part').writeAsString('a');

      final done = await service.ensureDownloaded(pack);
      expect(client.lastRangeHeader, 'bytes=1-');
      expect(await done.readAsString(), 'abc');
    });

    test('server ignoring Range (200) restarts cleanly', () async {
      client = _FakeClient(utf8.encode('abc'), honourRange: false);
      service = ModelPackService(
        client: client,
        baseDirProvider: () async => tempDir,
        packs: [pack],
      );
      final file = await service.fileFor(pack);
      await File('${file.path}.part').writeAsString('a');

      final done = await service.ensureDownloaded(pack);
      expect(await done.readAsString(), 'abc');
      expect(await done.length(), 3);
    });

    test('complete leftover .part is verified locally, no download', () async {
      final file = await service.fileFor(pack);
      await File('${file.path}.part').writeAsString('abc');

      final done = await service.ensureDownloaded(pack);
      expect(client.requests, 0);
      expect(await done.readAsString(), 'abc');
    });

    test('hash mismatch throws and leaves no file behind', () async {
      pack = _pack(sha256: '0' * 64);
      service = ModelPackService(
        client: client,
        baseDirProvider: () async => tempDir,
        packs: [pack],
      );
      await expectLater(
        service.ensureDownloaded(pack),
        throwsA(isA<ModelPackException>()),
      );
      final file = await service.fileFor(pack);
      expect(await file.exists(), isFalse);
      expect(await File('${file.path}.part').exists(), isFalse);
      expect(await service.isInstalled(pack), isFalse);
    });

    test('truncated download throws and keeps .part for resume', () async {
      pack = _pack(sizeBytes: 10);
      service = ModelPackService(
        client: client,
        baseDirProvider: () async => tempDir,
        packs: [pack],
      );
      await expectLater(
        service.ensureDownloaded(pack),
        throwsA(isA<ModelPackException>()),
      );
      final file = await service.fileFor(pack);
      expect(await file.exists(), isFalse);
      expect(await File('${file.path}.part').length(), 3);
    });

    test('HTTP error throws with status code', () async {
      client = _FakeClient(const [], statusCode: 404);
      service = ModelPackService(
        client: client,
        baseDirProvider: () async => tempDir,
        packs: [pack],
      );
      await expectLater(
        service.ensureDownloaded(pack),
        throwsA(
          isA<ModelPackException>().having(
            (e) => e.statusCode,
            'statusCode',
            404,
          ),
        ),
      );
    });

    test(
      'wrong-size installed file is not installed; delete cleans up',
      () async {
        final file = await service.fileFor(pack);
        await file.writeAsString('ab');
        expect(await service.isInstalled(pack), isFalse);

        await service.ensureDownloaded(pack);
        expect(await service.installedSizeBytes(pack), 3);
        expect(await service.totalInstalledSizeBytes(), 3);

        await service.delete(pack);
        expect(await file.exists(), isFalse);
        expect(await service.totalInstalledSizeBytes(), 0);
      },
    );
  });
}
