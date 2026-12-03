/// Download-once ML model packs (ONNX) for on-device tools.
///
/// Packs download on first use into `<app-documents>/models/`, are verified
/// by exact size + SHA-256, and are never re-downloaded while installed.
/// Downloads are resume-safe: bytes land in `<file>.part` first (HTTP Range
/// resume when the server supports it) and are renamed into place only
/// after verification, so a killed app never leaves a half model behind.
///
/// No inference code lives here — this file only owns the pack registry
/// and the download/verify/delete lifecycle.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// One downloadable model file.
class ModelPack {
  const ModelPack({
    required this.id,
    required this.name,
    required this.fileName,
    required this.url,
    required this.sizeBytes,
    required this.license,
    this.sha256,
    this.description = '',
  });

  /// Stable id used in code and UI, e.g. `u2netp`.
  final String id;

  /// Human-readable name for the Engines/models screen.
  final String name;

  /// File name on disk inside the models directory.
  final String fileName;

  /// Exact download URL (commit-pinned where the host allows it).
  final String url;

  /// Exact expected size in bytes. `0` means unknown (size check skipped).
  final int sizeBytes;

  /// SPDX-style license of the model weights, e.g. `Apache-2.0`.
  final String license;

  /// Expected lowercase hex SHA-256, or null to skip hash verification.
  final String? sha256;

  final String description;

  double get sizeMb => sizeBytes / (1024 * 1024);

  @override
  String toString() => 'ModelPack($id, $fileName, $sizeBytes B)';
}

/// Verified 2026-12-03 (curl HEAD + host metadata; u2netp also downloaded
/// and hashed locally). All URLs are direct files, no landing pages.
///
/// MODNet note: this is the fp32 export (25.9 MB). A quantized export
/// exists at the same pinned commit (`onnx/model_quantized.onnx`,
/// 6,632,188 B, sha256
/// 92e49898c3e05a6d7a944fc67a8cb87c4aad754ffb6ebd949528c7d1105fee3a)
/// if download size matters more than exact fp32 behaviour.
const List<ModelPack> modelPacks = [
  ModelPack(
    id: 'u2netp',
    name: 'U2NetP Background Remove',
    fileName: 'u2netp.onnx',
    url:
        'https://github.com/danielgatis/rembg/releases/download/'
        'v0.0.0/u2netp.onnx',
    sizeBytes: 4574861,
    sha256: '309c8469258dda742793dce0ebea8e6dd393174f89934733ecc8b14c76f4ddd8',
    license: 'Apache-2.0',
    description:
        'Lightweight salient-object segmentation for general '
        'background removal (U-2-Net via rembg).',
  ),
  ModelPack(
    id: 'modnet',
    name: 'MODNet Portrait Matting',
    fileName: 'modnet.onnx',
    url:
        'https://huggingface.co/Xenova/modnet/resolve/'
        'fa2fa546052fba4c08921230a26cc69a333fca12/onnx/model.onnx',
    sizeBytes: 25888640,
    sha256: '07c308cf0fc7e6e8b2065a12ed7fc07e1de8febb7dc7839d7b7f15dd66584df9',
    license: 'Apache-2.0',
    description:
        'Trimap-free portrait matting with soft hair edges '
        '(ZHKKKe/MODNet, ONNX export by Xenova).',
  ),
  ModelPack(
    id: 'realesrgan-x4v3',
    name: 'Real-ESRGAN General x4 v3',
    fileName: 'realesr-general-x4v3.onnx',
    url:
        'https://huggingface.co/vlad-grig/realesr-general-x4v3-onnx/'
        'resolve/0e95d93e454cf6b5de9bdf5a1c9e7ec340d38231/onnx/model.onnx',
    sizeBytes: 4866420,
    sha256: '7b10e80021ec3e0ff35017ae5022791879d93a799b2e201e1010a37510202266',
    license: 'BSD-3-Clause',
    description:
        '4x photo upscale / enhance, dynamic HxW input '
        '[1,3,H,W] float32 RGB 0..1 (xinntao/Real-ESRGAN weights).',
  ),
  ModelPack(
    id: 'ppocrv5-det',
    name: 'PP-OCRv5 Text Detection',
    fileName: 'pp-ocrv5_mobile_det.onnx',
    url:
        'https://huggingface.co/PaddlePaddle/PP-OCRv5_mobile_det_onnx/'
        'resolve/e6f4fa85f00e168c862bc462aebca69eef9b3d3d/inference.onnx',
    sizeBytes: 4826518,
    sha256: 'a431985659dc921974177a95adcfbb90fd9e51989a5e04d70d0b75f597b6e61d',
    license: 'Apache-2.0',
    description:
        'PaddleOCR PP-OCRv5 mobile text detector (official '
        'PaddlePaddle ONNX export).',
  ),
  ModelPack(
    id: 'ppocrv5-arabic-rec',
    name: 'PP-OCRv5 Arabic/Urdu Recognition',
    fileName: 'arabic_pp-ocrv5_mobile_rec.onnx',
    url:
        'https://huggingface.co/PaddlePaddle/'
        'arabic_PP-OCRv5_mobile_rec_onnx/resolve/'
        '14aaedcd75825982689ecf5cd64ab33ee083215a/inference.onnx',
    sizeBytes: 7998947,
    sha256: '799113ebf267fbe742deb99eb36e8d42c9ddc5291ceacf92add41b4d52a59110',
    license: 'Apache-2.0',
    description:
        'PaddleOCR PP-OCRv5 mobile recognizer for Arabic script '
        '(Arabic, Urdu, Persian, Pashto, Sindhi, English).',
  ),
  ModelPack(
    id: 'ppocrv5-arabic-dict',
    name: 'PP-OCRv5 Arabic Dictionary',
    fileName: 'arabic_pp-ocrv5_dict.yml',
    url:
        'https://huggingface.co/PaddlePaddle/'
        'arabic_PP-OCRv5_mobile_rec_onnx/resolve/'
        '14aaedcd75825982689ecf5cd64ab33ee083215a/inference.yml',
    sizeBytes: 6165,
    sha256: '21368419e6c016c31db55d316d59e11c128e1913e6e6fe10287084710043d3a6',
    license: 'Apache-2.0',
    description:
        'Official inference.yml carrying the CTC character_dict '
        'for the Arabic/Urdu recognizer.',
  ),
];

/// Progress of one pack download.
class ModelPackProgress {
  const ModelPackProgress({
    required this.pack,
    required this.receivedBytes,
    required this.totalBytes,
  });

  final ModelPack pack;

  /// Bytes on disk so far, including any resumed prefix.
  final int receivedBytes;

  /// Expected total, or 0 when unknown.
  final int totalBytes;

  /// 0..1, or null when the total is unknown.
  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

typedef ModelPackProgressCallback = void Function(ModelPackProgress progress);

class ModelPackException implements Exception {
  const ModelPackException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => statusCode == null
      ? 'ModelPackException: $message'
      : 'ModelPackException: $message (HTTP $statusCode)';
}

/// Download-once pack manager.
///
/// [client] and [baseDirProvider] are injectable so unit tests run fully
/// offline against a temp directory and a fake HTTP client.
class ModelPackService {
  ModelPackService({
    http.Client? client,
    Future<Directory> Function()? baseDirProvider,
    this.packs = modelPacks,
  }) : _client = client ?? http.Client(),
       _baseDirProvider = baseDirProvider ?? getApplicationDocumentsDirectory;

  final http.Client _client;
  final Future<Directory> Function() _baseDirProvider;

  /// Registry this service manages (defaults to [modelPacks]).
  final List<ModelPack> packs;

  final Map<String, Future<File>> _inFlight = {};

  ModelPack packById(String id) {
    for (final pack in packs) {
      if (pack.id == id) return pack;
    }
    throw ArgumentError.value(id, 'id', 'Unknown model pack');
  }

  /// Sum of registry sizes — what downloading everything would cost.
  int get totalDownloadSizeBytes =>
      packs.fold(0, (sum, pack) => sum + pack.sizeBytes);

  Future<Directory> modelsDir() async {
    final base = await _baseDirProvider();
    final dir = Directory('${base.path}/models');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> fileFor(ModelPack pack) async {
    final dir = await modelsDir();
    return File('${dir.path}/${pack.fileName}');
  }

  Future<String> pathFor(ModelPack pack) async => (await fileFor(pack)).path;

  /// True when the final file exists with the exact expected size.
  /// Pass [verifyHash] to also check SHA-256 (slower, catches corruption).
  Future<bool> isInstalled(ModelPack pack, {bool verifyHash = false}) async {
    final file = await fileFor(pack);
    if (!await file.exists()) return false;
    if (pack.sizeBytes > 0 && await file.length() != pack.sizeBytes) {
      return false;
    }
    if (verifyHash && pack.sha256 != null) {
      return await _sha256OfFile(file) == pack.sha256!.toLowerCase();
    }
    return true;
  }

  /// Bytes on disk for [pack] (0 when not installed; `.part` not counted).
  Future<int> installedSizeBytes(ModelPack pack) async {
    final file = await fileFor(pack);
    return await file.exists() ? file.length() : 0;
  }

  Future<int> totalInstalledSizeBytes() async {
    var total = 0;
    for (final pack in packs) {
      total += await installedSizeBytes(pack);
    }
    return total;
  }

  /// Returns the installed file, downloading it first only if missing or
  /// size/hash-invalid. This is the download-once entry point.
  Future<File> ensureDownloaded(
    ModelPack pack, {
    ModelPackProgressCallback? onProgress,
    bool verifyHash = false,
  }) async {
    if (await isInstalled(pack, verifyHash: verifyHash)) {
      return fileFor(pack);
    }
    return download(pack, onProgress: onProgress);
  }

  /// Downloads [pack] (resuming a leftover `.part` when possible).
  ///
  /// Concurrent calls for the same pack share one download; only the
  /// first caller's [onProgress] is used. With [force], an installed
  /// file is replaced after the new download verifies.
  Future<File> download(
    ModelPack pack, {
    ModelPackProgressCallback? onProgress,
    bool force = false,
  }) {
    final running = _inFlight[pack.id];
    if (running != null) return running;
    final future = _download(pack, onProgress: onProgress, force: force);
    _inFlight[pack.id] = future;
    future.whenComplete(() {
      if (identical(_inFlight[pack.id], future)) _inFlight.remove(pack.id);
    }).ignore();
    return future;
  }

  /// Deletes the installed file and any partial download.
  Future<void> delete(ModelPack pack) async {
    final file = await fileFor(pack);
    final part = File('${file.path}.part');
    if (await part.exists()) await part.delete();
    if (await file.exists()) await file.delete();
  }

  Future<File> _download(
    ModelPack pack, {
    ModelPackProgressCallback? onProgress,
    required bool force,
  }) async {
    final file = await fileFor(pack);
    if (!force && await isInstalled(pack)) return file;
    final part = File('${file.path}.part');

    // Crash after a complete download but before rename: verify the
    // leftover .part locally instead of downloading it again.
    if (pack.sizeBytes > 0 &&
        await part.exists() &&
        await part.length() == pack.sizeBytes) {
      final hashOk =
          pack.sha256 == null ||
          await _sha256OfFile(part) == pack.sha256!.toLowerCase();
      if (hashOk) {
        if (await file.exists()) await file.delete();
        return part.rename(file.path);
      }
      await part.delete();
    }

    // At most two attempts: the second only after a 416 (stale .part
    // longer than the remote file) where we restart from zero.
    for (var attempt = 0; attempt < 2; attempt++) {
      var existing = await part.exists() ? await part.length() : 0;
      if (pack.sizeBytes > 0 && existing >= pack.sizeBytes) {
        // Complete-but-unverified or oversized leftover: start clean.
        // (A verified-complete file would already be renamed in place.)
        await part.delete();
        existing = 0;
      }

      final request = http.Request('GET', Uri.parse(pack.url));
      if (existing > 0) request.headers['Range'] = 'bytes=$existing-';
      final response = await _client.send(request);

      if (response.statusCode == 416 && existing > 0) {
        await response.stream.drain<void>();
        await part.delete();
        continue;
      }
      if (response.statusCode != 200 && response.statusCode != 206) {
        await response.stream.drain<void>();
        throw ModelPackException(
          'Download failed for ${pack.id}',
          statusCode: response.statusCode,
        );
      }

      // 206 = resume accepted; 200 with a .part = server ignored Range,
      // so truncate and write the full body from zero.
      final resumed = response.statusCode == 206 && existing > 0;
      var received = resumed ? existing : 0;
      final total = pack.sizeBytes > 0
          ? pack.sizeBytes
          : (response.contentLength == null
                ? 0
                : received + response.contentLength!);

      final sink = part.openWrite(
        mode: resumed ? FileMode.append : FileMode.write,
      );
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(
            ModelPackProgress(
              pack: pack,
              receivedBytes: received,
              totalBytes: total,
            ),
          );
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      final actualSize = await part.length();
      if (pack.sizeBytes > 0 && actualSize != pack.sizeBytes) {
        if (actualSize > pack.sizeBytes) await part.delete();
        // Short file: keep .part so the next call resumes it.
        throw ModelPackException(
          'Size mismatch for ${pack.id}: got $actualSize, '
          'expected ${pack.sizeBytes}',
        );
      }
      if (pack.sha256 != null) {
        final digest = await _sha256OfFile(part);
        if (digest != pack.sha256!.toLowerCase()) {
          await part.delete();
          throw ModelPackException(
            'SHA-256 mismatch for ${pack.id}: got $digest',
          );
        }
      }

      if (await file.exists()) await file.delete();
      return part.rename(file.path);
    }
    throw ModelPackException('Download failed for ${pack.id} after retry');
  }

  Future<String> _sha256OfFile(File file) async {
    final hasher = Sha256();
    await for (final chunk in file.openRead()) {
      hasher.add(chunk);
    }
    return hasher.digestHex();
  }
}

/// Minimal incremental SHA-256 (FIPS 180-4), pure Dart.
///
/// Exists because `package:crypto` is not a direct dependency of this app
/// and this service must not change pubspec. Used only for download
/// integrity, verified against published test vectors in unit tests.
/// If `crypto` becomes a direct dependency, swap this out for it.
class Sha256 {
  Sha256();

  static const List<int> _k = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, //
    0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
    0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
    0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
    0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
    0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  final Uint32List _h = Uint32List.fromList(const [
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ]);
  final Uint8List _pending = Uint8List(64);
  int _pendingLength = 0;
  int _totalLength = 0;

  void add(List<int> data) {
    _totalLength += data.length;
    var offset = 0;
    if (_pendingLength > 0) {
      final take = (64 - _pendingLength).clamp(0, data.length);
      _pending.setRange(_pendingLength, _pendingLength + take, data);
      _pendingLength += take;
      offset += take;
      if (_pendingLength == 64) {
        _processBlock(_h, _pending, 0);
        _pendingLength = 0;
      }
    }
    while (data.length - offset >= 64) {
      _processBlock(_h, data, offset);
      offset += 64;
    }
    if (offset < data.length) {
      _pending.setRange(0, data.length - offset, data, offset);
      _pendingLength = data.length - offset;
    }
  }

  /// Lowercase hex digest. Non-destructive: more [add] calls may follow.
  String digestHex() {
    final h = Uint32List.fromList(_h);
    final tail = BytesBuilder()
      ..add(Uint8List.sublistView(_pending, 0, _pendingLength))
      ..addByte(0x80);
    while (tail.length % 64 != 56) {
      tail.addByte(0);
    }
    final bitLength = _totalLength * 8;
    for (var i = 7; i >= 0; i--) {
      tail.addByte((bitLength >> (i * 8)) & 0xff);
    }
    final bytes = tail.toBytes();
    for (var offset = 0; offset < bytes.length; offset += 64) {
      _processBlock(h, bytes, offset);
    }
    return h.map((word) => word.toRadixString(16).padLeft(8, '0')).join();
  }

  static int _rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;

  static void _processBlock(Uint32List h, List<int> data, int offset) {
    final w = Uint32List(64);
    for (var i = 0; i < 16; i++) {
      final j = offset + i * 4;
      w[i] =
          (data[j] << 24) |
          (data[j + 1] << 16) |
          (data[j + 2] << 8) |
          data[j + 3];
    }
    for (var i = 16; i < 64; i++) {
      final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = h[0], b = h[1], c = h[2], d = h[3];
    var e = h[4], f = h[5], g = h[6], hh = h[7];
    for (var i = 0; i < 64; i++) {
      final sum1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final temp1 = (hh + sum1 + ch + _k[i] + w[i]) & 0xffffffff;
      final sum0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (sum0 + maj) & 0xffffffff;
      hh = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }
    h[0] = (h[0] + a) & 0xffffffff;
    h[1] = (h[1] + b) & 0xffffffff;
    h[2] = (h[2] + c) & 0xffffffff;
    h[3] = (h[3] + d) & 0xffffffff;
    h[4] = (h[4] + e) & 0xffffffff;
    h[5] = (h[5] + f) & 0xffffffff;
    h[6] = (h[6] + g) & 0xffffffff;
    h[7] = (h[7] + hh) & 0xffffffff;
  }
}
