/// Pro Tools: photo-editor style screen with five tools in the bottom row
/// (Photo Desk, AI Models, Urdu Tools, Translate, Preflight), a big
/// preview on top and a horizontal options strip under it.
///
/// Photo edits run through [photo_desk_service] in isolates (`compute`)
/// so big phone photos never freeze the UI. AI model packs are managed
/// by [ModelPackService] (download-once); inference goes through
/// `MlInferenceService` (lib/services/ml_inference_service.dart):
/// `removeBackgroundPng` / `upscalePng` / `ocrUrdu` (OcrResult).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/app_strings.dart';
import '../models/project.dart';
import '../services/designer_tools_service.dart';
import '../services/ml_inference_service.dart';
import '../services/model_pack_service.dart';
import '../services/photo_desk_service.dart';
import '../services/text_intelligence_service.dart';
import '../services/word_features_service.dart';
import '../theme/app_theme.dart';

// ---------------------------------------------------------------------------
// Isolate helpers (top-level so `compute` can use them)
// ---------------------------------------------------------------------------

Uint8List _encodeSmart(img.Image image) => image.numChannels == 4
    ? encodePhotoDeskPng(image)
    : encodePhotoDeskJpg(image);

img.Image _mustDecode(Uint8List bytes) {
  final decoded = decodePhotoDeskImage(bytes);
  if (decoded == null) {
    throw ArgumentError(
      'This file does not look like a photo (decode failed).',
    );
  }
  return decoded;
}

/// Picked photo: bake EXIF orientation + re-encode once, report size.
(Uint8List, int, int) _normalizePicked(Uint8List bytes) {
  final image = _mustDecode(bytes);
  return (_encodeSmart(image), image.width, image.height);
}

/// Slider adjustment from the base photo (brightness/contrast/saturation,
/// each -1..1), so dragging sliders never compounds edits.
(Uint8List, int, int) _adjustOp((Uint8List, double, double, double) args) {
  var image = _mustDecode(args.$1);
  image = adjustBrightnessContrastExposure(
    image,
    brightness: args.$2,
    contrast: args.$3,
  );
  if (args.$4 != 0) {
    image = adjustSaturationVibrance(image, saturation: args.$4);
  }
  return (_encodeSmart(image), image.width, image.height);
}

/// One-tap operations: 'autoLevels' | 'grayscale' | 'sharpen'.
(Uint8List, int, int) _simpleOp((Uint8List, String) args) {
  final src = _mustDecode(args.$1);
  final img.Image out = switch (args.$2) {
    'autoLevels' => () {
      final s = autoLevelsSuggestion(src);
      return applyLevels(
        src,
        blackPoint: s.blackPoint,
        whitePoint: s.whitePoint,
        gamma: s.gamma,
      );
    }(),
    'grayscale' => grayscalePreset(src, GrayMixPreset.luminance),
    'sharpen' => sharpenUnsharpMask(src, radius: 2, amount: 1.0),
    _ => throw ArgumentError('Unknown photo op: ${args.$2}'),
  };
  return (_encodeSmart(out), out.width, out.height);
}

/// Newspaper preset + print report (DPI message + total ink %).
(Uint8List, int, int, String, double) _newspaperOp(
  (Uint8List, double, double, bool) args,
) {
  final src = _mustDecode(args.$1);
  final result = applyNewspaperPresetWithReport(
    src,
    printWidthMm: args.$2,
    printHeightMm: args.$3,
    options: NewspaperPresetOptions(grayscale: args.$4),
  );
  return (
    _encodeSmart(result.image),
    result.image.width,
    result.image.height,
    result.dpi.message,
    result.ink.totalInkPercent,
  );
}

/// Dimensions of AI result bytes (bytes kept exactly as returned).
(Uint8List, int, int) _bytesInfo(Uint8List bytes) {
  final image = _mustDecode(bytes);
  return (bytes, image.width, image.height);
}

/// Pixel sizes of page photos for the preflight DPI check.
/// Input: element id -> file path. Unreadable files are skipped.
Map<String, (int, int)> _imageSizesOp(Map<String, String> paths) {
  final sizes = <String, (int, int)>{};
  for (final entry in paths.entries) {
    try {
      final file = File(entry.value);
      if (!file.existsSync()) continue;
      final decoded = img.decodeImage(file.readAsBytesSync());
      if (decoded != null) sizes[entry.key] = (decoded.width, decoded.height);
    } catch (_) {
      // Skip: preflight then simply skips the DPI check for this photo.
    }
  }
  return sizes;
}

// ---------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------

enum _Tool { photoDesk, aiModels, urduTools, translate, preflight }

class ProToolsScreen extends StatefulWidget {
  const ProToolsScreen({super.key, required this.project});

  final NewspaperProject project;

  @override
  State<ProToolsScreen> createState() => _ProToolsScreenState();
}

class _ProToolsScreenState extends State<ProToolsScreen> {
  final ImagePicker _picker = ImagePicker();
  final ModelPackService _packs = ModelPackService();
  final MlInferenceService _ml = MlInferenceService();
  final TextIntelligenceService _text = TextIntelligenceService();

  _Tool _tool = _Tool.photoDesk;

  // Photo state: [_baseBytes] is the last committed edit; sliders preview
  // on top of it into [_previewBytes].
  Uint8List? _baseBytes;
  Uint8List? _previewBytes;
  int _photoWidth = 0;
  int _photoHeight = 0;
  double _brightness = 0;
  double _contrast = 0;
  double _saturation = 0;
  double _printWidthMm = 100;
  bool _presetGrayscale = false;
  bool _photoBusy = false;
  int _pageIndex = 0;
  Timer? _sliderTimer;
  int _adjustGeneration = 0;

  // AI models state.
  final Map<String, bool> _installed = {};
  final Map<String, double?> _downloadProgress = {};
  bool _packsLoading = true;
  bool _aiBusy = false;
  bool _portrait = false;

  // Urdu tools state.
  final TextEditingController _urduText = TextEditingController();
  final TextEditingController _findText = TextEditingController();
  final TextEditingController _replaceText = TextEditingController();
  List<SpellIssue> _spellIssues = const [];
  bool _spellChecked = false;
  String? _summary;
  HeadlineSuggestions? _headlines;

  // Translate state.
  final TextEditingController _translateInput = TextEditingController();
  bool _urduToEnglish = true;
  String? _translated;
  bool _translateBusy = false;

  // Preflight state: page index -> issues (null = not run yet).
  Map<int, List<PreflightIssue>>? _preflight;
  bool _preflightBusy = false;

  @override
  void initState() {
    super.initState();
    _refreshPacks();
  }

  @override
  void dispose() {
    _sliderTimer?.cancel();
    _urduText.dispose();
    _findText.dispose();
    _replaceText.dispose();
    _translateInput.dispose();
    _ml.close();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _error(String what, Object e) => _snack('$what failed: $e');

  // -------------------------------------------------------------------------
  // Photo Desk
  // -------------------------------------------------------------------------

  bool get _hasPhoto => _previewBytes != null;

  Future<void> _pickPhoto(ImageSource source) async {
    if (_photoBusy) return;
    setState(() => _photoBusy = true);
    try {
      final file = await _picker.pickImage(source: source);
      if (file == null) return;
      final raw = await file.readAsBytes();
      final (bytes, w, h) = await compute(_normalizePicked, raw);
      if (!mounted) return;
      setState(() {
        _baseBytes = bytes;
        _previewBytes = bytes;
        _photoWidth = w;
        _photoHeight = h;
        _brightness = 0;
        _contrast = 0;
        _saturation = 0;
      });
    } catch (e) {
      _error('Photo pick', e);
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  void _onSliderChanged() {
    _sliderTimer?.cancel();
    _sliderTimer = Timer(const Duration(milliseconds: 250), _applySliders);
  }

  Future<void> _applySliders() async {
    final base = _baseBytes;
    if (base == null) return;
    final generation = ++_adjustGeneration;
    try {
      final (bytes, w, h) = await compute(_adjustOp, (
        base,
        _brightness,
        _contrast,
        _saturation,
      ));
      if (!mounted || generation != _adjustGeneration) return;
      setState(() {
        _previewBytes = bytes;
        _photoWidth = w;
        _photoHeight = h;
      });
    } catch (e) {
      _error('Photo adjust', e);
    }
  }

  /// Commits [bytes] as the new base photo and resets the sliders.
  void _commitPhoto(Uint8List bytes, int w, int h) {
    setState(() {
      _baseBytes = bytes;
      _previewBytes = bytes;
      _photoWidth = w;
      _photoHeight = h;
      _brightness = 0;
      _contrast = 0;
      _saturation = 0;
    });
  }

  Future<void> _simplePhotoOp(String op, String label) async {
    final current = _previewBytes;
    if (current == null || _photoBusy) return;
    setState(() => _photoBusy = true);
    try {
      final (bytes, w, h) = await compute(_simpleOp, (current, op));
      if (!mounted) return;
      _commitPhoto(bytes, w, h);
      _snack('$label done.');
    } catch (e) {
      _error(label, e);
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  double get _printHeightMm => _photoWidth == 0
      ? _printWidthMm
      : _printWidthMm * _photoHeight / _photoWidth;

  Future<void> _newspaperPreset() async {
    final current = _previewBytes;
    if (current == null || _photoBusy) return;
    setState(() => _photoBusy = true);
    try {
      final (bytes, w, h, dpiMessage, inkTotal) = await compute(_newspaperOp, (
        current,
        _printWidthMm,
        _printHeightMm,
        _presetGrayscale,
      ));
      if (!mounted) return;
      _commitPhoto(bytes, w, h);
      _snack(
        'Newspaper preset applied. $dpiMessage '
        'Ink coverage about ${inkTotal.toStringAsFixed(0)}%.',
      );
    } catch (e) {
      _error('Newspaper preset', e);
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  void _resetSliders() {
    setState(() {
      _brightness = 0;
      _contrast = 0;
      _saturation = 0;
      _previewBytes = _baseBytes;
    });
  }

  /// Saves the current preview into app documents (photos/ folder) and
  /// returns the file path.
  Future<String> _savePhotoToAppDocs() async {
    final bytes = _previewBytes;
    if (bytes == null) throw StateError('Choose a photo first.');
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/photos');
    await dir.create(recursive: true);
    final ext = ImageExportHelper.isPng(bytes) ? 'png' : 'jpg';
    final name =
        '${ImageExportHelper.sanitizeFilename('pro tools photo', fallback: 'photo')}'
        '-${DateTime.now().microsecondsSinceEpoch}.$ext';
    final file = File('${dir.path}/$name');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<void> _savePhoto() async {
    if (!_hasPhoto || _photoBusy) return;
    setState(() => _photoBusy = true);
    try {
      final path = await _savePhotoToAppDocs();
      _snack('Photo saved: $path');
    } catch (e) {
      _error('Photo save', e);
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _addPhotoToPage() async {
    if (!_hasPhoto || _photoBusy) return;
    setState(() => _photoBusy = true);
    try {
      final path = await _savePhotoToAppDocs();
      final project = widget.project;
      if (project.pages.isEmpty) {
        project.pages.add(NewspaperPage(id: 'page-1'));
      }
      final page = project.pages[_pageIndex.clamp(0, project.pages.length - 1)];
      final width = page.width * 0.6;
      final height = _photoWidth == 0
          ? width * 0.66
          : (width * _photoHeight / _photoWidth).clamp(60.0, page.height - 48);
      final element = PageElement.imageBox(
        path,
        x: 24,
        y: 24,
        width: width,
        height: height.toDouble(),
      )..zIndex = page.elements.length;
      page.elements.add(element);
      project.touch();
      _snack('Photo added to "${page.name}".');
    } catch (e) {
      _error('Add photo to page', e);
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  // -------------------------------------------------------------------------
  // AI Models
  // -------------------------------------------------------------------------

  Future<void> _refreshPacks() async {
    try {
      final installed = <String, bool>{};
      for (final pack in _packs.packs) {
        installed[pack.id] = await _packs.isInstalled(pack);
      }
      if (!mounted) return;
      setState(() {
        _installed
          ..clear()
          ..addAll(installed);
        _packsLoading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _packsLoading = false);
      _error('AI models list', e);
    }
  }

  Future<File> _ensurePack(ModelPack pack) async {
    final file = await _packs.ensureDownloaded(
      pack,
      onProgress: (progress) {
        if (!mounted) return;
        setState(() => _downloadProgress[pack.id] = progress.fraction);
      },
    );
    if (mounted) {
      setState(() {
        _installed[pack.id] = true;
        _downloadProgress.remove(pack.id);
      });
    }
    return file;
  }

  Future<void> _downloadPack(ModelPack pack) async {
    if (_downloadProgress.containsKey(pack.id)) return;
    setState(() => _downloadProgress[pack.id] = null);
    try {
      await _ensurePack(pack);
      _snack('${pack.name} downloaded.');
    } catch (e) {
      if (mounted) setState(() => _downloadProgress.remove(pack.id));
      _error('${pack.name} download', e);
    }
  }

  Future<void> _deletePack(ModelPack pack) async {
    try {
      await _packs.delete(pack);
      if (!mounted) return;
      setState(() => _installed[pack.id] = false);
      _snack('${pack.name} deleted.');
    } catch (e) {
      _error('${pack.name} delete', e);
    }
  }

  Future<void> _aiPhotoOp(String kind) async {
    final current = _previewBytes;
    if (current == null) {
      _snack('Choose a photo in Photo Desk first, then run the AI tool.');
      return;
    }
    if (_aiBusy) return;
    setState(() => _aiBusy = true);
    try {
      final Uint8List result;
      final String label;
      switch (kind) {
        case 'bg':
          final pack = _packs.packById(_portrait ? 'modnet' : 'u2netp');
          final model = await _ensurePack(pack);
          result = await _ml.removeBackgroundPng(
            current,
            modelPath: model.path,
            mode: _portrait ? BgRemoveMode.modnet : BgRemoveMode.u2netp,
          );
          label = 'Background remove';
        case 'upscale':
          final model = await _ensurePack(_packs.packById('realesrgan-x4v3'));
          result = await _ml.upscalePng(current, modelPath: model.path);
          label = 'Upscale 4x';
        default:
          throw ArgumentError('Unknown AI op: $kind');
      }
      final (bytes, w, h) = await compute(_bytesInfo, result);
      if (!mounted) return;
      _commitPhoto(bytes, w, h);
      _snack('$label done ($w x $h px).');
    } catch (e) {
      _error('AI tool', e);
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  Future<void> _ocrPhoto() async {
    final current = _previewBytes;
    if (current == null) {
      _snack('Choose a photo in Photo Desk first, then run OCR.');
      return;
    }
    if (_aiBusy) return;
    setState(() => _aiBusy = true);
    try {
      final det = await _ensurePack(_packs.packById('ppocrv5-det'));
      final rec = await _ensurePack(_packs.packById('ppocrv5-arabic-rec'));
      final dict = await _ensurePack(_packs.packById('ppocrv5-arabic-dict'));
      final ocr = await _ml.ocrUrdu(
        current,
        detModelPath: det.path,
        recModelPath: rec.path,
        dictPath: dict.path,
      );
      if (!mounted) return;
      final text = ocr.fullText;
      if (text.trim().isEmpty) {
        _snack('No text found in the photo.');
        return;
      }
      setState(() {
        _urduText.text = text;
        _spellChecked = false;
        _spellIssues = const [];
        _summary = null;
        _headlines = null;
        _tool = _Tool.urduTools;
      });
      _snack('OCR text added to Urdu Tools.');
    } catch (e) {
      _error('Urdu OCR', e);
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  // -------------------------------------------------------------------------
  // Urdu Tools
  // -------------------------------------------------------------------------

  void _runSpellCheck() {
    final text = _urduText.text;
    if (text.trim().isEmpty) {
      _snack('Write some text first.');
      return;
    }
    try {
      setState(() {
        _spellIssues = _text.spellCheck(text);
        _spellChecked = true;
      });
      _snack(
        _spellIssues.isEmpty
            ? 'Spell check: no mistakes found.'
            : 'Spell check: ${_spellIssues.length} mistake(s) found.',
      );
    } catch (e) {
      _error('Spell check', e);
    }
  }

  void _applySuggestion(SpellIssue issue, SpellSuggestion suggestion) {
    final text = _urduText.text;
    if (issue.end > text.length ||
        text.substring(issue.start, issue.end) != issue.word) {
      _snack('Text has changed; run spell check again.');
      return;
    }
    _urduText.text = text.replaceRange(issue.start, issue.end, suggestion.word);
    _runSpellCheck();
  }

  void _runSummary() {
    final text = _urduText.text;
    if (text.trim().isEmpty) {
      _snack('Write some text first.');
      return;
    }
    try {
      final result = _text.summary(text, maxSentences: 3);
      setState(() => _summary = result.text);
      if (result.text.isEmpty) _snack('Could not create summary.');
    } catch (e) {
      _error('Summary', e);
    }
  }

  void _runHeadlines() {
    final text = _urduText.text;
    if (text.trim().isEmpty) {
      _snack('Write some text first.');
      return;
    }
    try {
      final result = _text.headlines(text);
      setState(() => _headlines = result);
      if (result.headlines.isEmpty) {
        _snack('No headline suggestions found.');
      }
    } catch (e) {
      _error('Headline suggestions', e);
    }
  }

  void _runReplace() {
    final query = _findText.text;
    if (query.isEmpty) {
      _snack('Enter the word to find.');
      return;
    }
    try {
      final result = _text.replace(_urduText.text, query, _replaceText.text);
      setState(() {
        _urduText.text = result.text;
        _spellChecked = false;
        _spellIssues = const [];
      });
      _snack('Replaced in ${result.count} place(s).');
    } catch (e) {
      _error('Find/Replace', e);
    }
  }

  void _addTextToPage(String text, {required bool headline}) {
    if (text.trim().isEmpty) return;
    try {
      final project = widget.project;
      if (project.pages.isEmpty) {
        project.pages.add(NewspaperPage(id: 'page-1'));
      }
      final page = project.pages[_pageIndex.clamp(0, project.pages.length - 1)];
      final element = headline
          ? PageElement.bannerBox(text.trim())
          : PageElement.textBox(text.trim());
      element.zIndex = page.elements.length;
      page.elements.add(element);
      project.touch();
      _snack('Added to "${page.name}".');
    } catch (e) {
      _error('Add text to page', e);
    }
  }

  // -------------------------------------------------------------------------
  // Translate (ML Kit on-device, Urdu <-> English)
  // -------------------------------------------------------------------------

  Future<void> _translate() async {
    final input = _translateInput.text.trim();
    if (input.isEmpty) {
      _snack('Write some text first.');
      return;
    }
    if (_translateBusy) return;
    setState(() => _translateBusy = true);
    final source = _urduToEnglish
        ? TranslateLanguage.urdu
        : TranslateLanguage.english;
    final target = _urduToEnglish
        ? TranslateLanguage.english
        : TranslateLanguage.urdu;
    final manager = OnDeviceTranslatorModelManager();
    final translator = OnDeviceTranslator(
      sourceLanguage: source,
      targetLanguage: target,
    );
    try {
      // Language models download once (internet chahiye pehli dafa),
      // phir translation bilkul offline hoti hai.
      for (final lang in [source, target]) {
        if (!await manager.isModelDownloaded(lang.bcpCode)) {
          _snack('Downloading ${lang.name} model...');
          await manager.downloadModel(lang.bcpCode, isWifiRequired: false);
        }
      }
      final result = await translator.translateText(input);
      if (!mounted) return;
      setState(() => _translated = result);
    } catch (e) {
      _error('Translate', e);
    } finally {
      await translator.close();
      if (mounted) setState(() => _translateBusy = false);
    }
  }

  // -------------------------------------------------------------------------
  // Preflight
  // -------------------------------------------------------------------------

  Future<void> _runPreflight() async {
    if (_preflightBusy) return;
    setState(() => _preflightBusy = true);
    try {
      final project = widget.project;
      final paths = <String, String>{};
      for (final page in project.pages) {
        for (final element in page.elements) {
          final path = element.imagePath;
          if (element.type == PageElementType.image &&
              path != null &&
              path.isNotEmpty) {
            paths[element.id] = path;
          }
        }
      }
      final sizes = paths.isEmpty
          ? const <String, (int, int)>{}
          : await compute(_imageSizesOp, paths);
      final results = <int, List<PreflightIssue>>{};
      for (var i = 0; i < project.pages.length; i++) {
        results[i] = preflightPage(project.pages[i], imagePixelSizes: sizes);
      }
      if (!mounted) return;
      setState(() => _preflight = results);
      final total = results.values.fold(0, (sum, l) => sum + l.length);
      _snack(
        total == 0
            ? 'Preflight: all good, no issues.'
            : 'Preflight: $total issue(s) found.',
      );
    } catch (e) {
      _error('Preflight check', e);
    } finally {
      if (mounted) setState(() => _preflightBusy = false);
    }
  }

  Future<void> _autoFix() async {
    if (_preflightBusy) return;
    final urdu = AppLanguage.isUrdu;
    final result = autoFixProject(widget.project);
    widget.project.touch();
    await _runPreflight();
    if (!mounted) return;
    final remaining =
        _preflight?.values.fold(0, (sum, l) => sum + l.length) ?? 0;
    _snack(
      urdu
          ? 'آٹو فکس: ${result.total} مسئلے ٹھیک ہو گئے'
                '${remaining > 0 ? '، $remaining باقی ہیں' : ''}۔ خبر حذف نہیں ہوئی۔'
          : 'Auto Fix: ${result.total} issue(s) fixed'
                '${remaining > 0 ? ', $remaining remaining' : ''}. '
                'No news was deleted.',
    );
  }

  // -------------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isPhotoTool = _tool == _Tool.photoDesk || _tool == _Tool.aiModels;
    return Scaffold(
      appBar: AppBar(title: const Text('Pro Tools')),
      body: Column(
        children: [
          // Big preview on top.
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            height: isPhotoTool ? 280 : 96,
            width: double.infinity,
            color: theme.colorScheme.surfaceContainerHighest,
            child: _buildPreview(theme),
          ),
          // Tool options strip.
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: _optionsStrip(),
            ),
          ),
          const Divider(height: 1),
          // Tool content.
          Expanded(child: _buildContent(theme)),
          // Main tools row at the bottom.
          _bottomToolsRow(theme),
        ],
      ),
    );
  }

  Widget _buildPreview(ThemeData theme) {
    final bytes = _previewBytes;
    if (bytes == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.photo_outlined,
              size: 44,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 6),
            const Text('Choose a photo from gallery or camera'),
          ],
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.memory(
          bytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) =>
              const Center(child: Text('Could not preview photo')),
        ),
        if (_photoBusy || _aiBusy)
          const ColoredBox(
            color: Colors.black38,
            child: Center(child: CircularProgressIndicator()),
          ),
        Positioned(
          left: 8,
          bottom: 8,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                '$_photoWidth x $_photoHeight px',
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _optionsStrip() {
    Widget chip(
      String label,
      IconData icon,
      VoidCallback? onPressed, {
      bool selected = false,
    }) {
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: selected
            ? FilledButton.icon(
                onPressed: onPressed,
                icon: Icon(icon, size: 18),
                label: Text(label),
              )
            : FilledButton.tonalIcon(
                onPressed: onPressed,
                icon: Icon(icon, size: 18),
                label: Text(label),
              ),
      );
    }

    final photoReady = _hasPhoto && !_photoBusy && !_aiBusy;
    return switch (_tool) {
      _Tool.photoDesk => [
        chip(
          'Gallery',
          Icons.photo_library_outlined,
          _photoBusy ? null : () => _pickPhoto(ImageSource.gallery),
        ),
        chip(
          'Camera',
          Icons.photo_camera_outlined,
          _photoBusy ? null : () => _pickPhoto(ImageSource.camera),
        ),
        chip(
          'Auto Levels',
          Icons.auto_fix_high,
          photoReady ? () => _simplePhotoOp('autoLevels', 'Auto Levels') : null,
        ),
        chip(
          'Grayscale',
          Icons.contrast,
          photoReady ? () => _simplePhotoOp('grayscale', 'Grayscale') : null,
        ),
        chip(
          'Sharpen',
          Icons.details,
          photoReady ? () => _simplePhotoOp('sharpen', 'Sharpen') : null,
        ),
        chip(
          'Newspaper Preset',
          Icons.newspaper,
          photoReady ? _newspaperPreset : null,
          selected: true,
        ),
        chip(
          'B/W Preset',
          Icons.filter_b_and_w,
          () => setState(() => _presetGrayscale = !_presetGrayscale),
          selected: _presetGrayscale,
        ),
        chip(
          'Reset Sliders',
          Icons.restart_alt,
          photoReady ? _resetSliders : null,
        ),
      ],
      _Tool.aiModels => [
        chip(
          'BG Remove',
          Icons.content_cut,
          _aiBusy ? null : () => _aiPhotoOp('bg'),
          selected: true,
        ),
        chip(
          'Portrait',
          Icons.person_outline,
          () => setState(() => _portrait = !_portrait),
          selected: _portrait,
        ),
        chip(
          'Upscale 4x',
          Icons.zoom_in,
          _aiBusy ? null : () => _aiPhotoOp('upscale'),
        ),
        chip('Urdu OCR', Icons.text_fields, _aiBusy ? null : _ocrPhoto),
        chip(
          'Choose Photo',
          Icons.photo_library_outlined,
          _photoBusy ? null : () => _pickPhoto(ImageSource.gallery),
        ),
      ],
      _Tool.urduTools => [
        chip('Spell Check', Icons.spellcheck, _runSpellCheck, selected: true),
        chip('Summary', Icons.summarize_outlined, _runSummary),
        chip('Headlines', Icons.title, _runHeadlines),
        chip('Find/Replace', Icons.find_replace, _runReplace),
      ],
      _Tool.translate => [
        chip(
          _urduToEnglish ? 'Urdu -> English' : 'English -> Urdu',
          Icons.swap_horiz,
          () => setState(() {
            _urduToEnglish = !_urduToEnglish;
            final previous = _translated;
            if (previous != null && previous.isNotEmpty) {
              _translateInput.text = previous;
              _translated = null;
            }
          }),
          selected: true,
        ),
        chip('Translate', Icons.translate, _translateBusy ? null : _translate),
      ],
      _Tool.preflight => [
        chip(
          AppLanguage.isUrdu ? 'چیک کریں' : 'Run Preflight',
          Icons.fact_check_outlined,
          _preflightBusy ? null : _runPreflight,
          selected: true,
        ),
        chip(
          AppLanguage.isUrdu ? 'آٹو فکس' : 'Auto Fix',
          Icons.auto_fix_high,
          _preflightBusy ? null : _autoFix,
        ),
      ],
    };
  }

  Widget _bottomToolsRow(ThemeData theme) {
    final tools = <(_Tool, IconData, String)>[
      (_Tool.photoDesk, Icons.tune, 'Photo Desk'),
      (_Tool.aiModels, Icons.smart_toy_outlined, 'AI Models'),
      (_Tool.urduTools, Icons.menu_book_outlined, 'Urdu Tools'),
      (_Tool.translate, Icons.translate, 'Translate'),
      (_Tool.preflight, Icons.fact_check_outlined, 'Preflight'),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            for (final (tool, icon, label) in tools)
              Expanded(
                child: InkWell(
                  onTap: () {
                    setState(() => _tool = tool);
                    if (tool == _Tool.preflight && _preflight == null) {
                      _runPreflight();
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          icon,
                          color: _tool == tool
                              ? AppTheme.seed
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: _tool == tool
                                ? FontWeight.bold
                                : FontWeight.normal,
                            color: _tool == tool
                                ? AppTheme.seed
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(ThemeData theme) {
    return switch (_tool) {
      _Tool.photoDesk => _photoDeskContent(theme),
      _Tool.aiModels => _aiModelsContent(theme),
      _Tool.urduTools => _urduToolsContent(theme),
      _Tool.translate => _translateContent(theme),
      _Tool.preflight => _preflightContent(theme),
    };
  }

  // --- Photo Desk content ---------------------------------------------------

  Widget _sliderRow(
    String label,
    double value,
    ValueChanged<double> onChanged, {
    double min = -1,
    double max = 1,
    String Function(double)? format,
  }) {
    return Row(
      children: [
        SizedBox(width: 92, child: Text(label)),
        Expanded(
          child: Slider(
            value: value,
            min: min,
            max: max,
            onChanged: _hasPhoto && !_photoBusy
                ? (v) {
                    onChanged(v);
                    _onSliderChanged();
                  }
                : null,
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(
            format?.call(value) ?? value.toStringAsFixed(2),
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }

  Widget _photoDeskContent(ThemeData theme) {
    final dpi = _hasPhoto
        ? effectiveDpi(
            pixelWidth: _photoWidth,
            pixelHeight: _photoHeight,
            printWidthMm: _printWidthMm,
            printHeightMm: _printHeightMm,
          )
        : null;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _sliderRow(
          'Brightness',
          _brightness,
          (v) => setState(() => _brightness = v),
        ),
        _sliderRow('Contrast', _contrast, (v) => setState(() => _contrast = v)),
        _sliderRow(
          'Saturation',
          _saturation,
          (v) => setState(() => _saturation = v),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Print size and DPI', style: theme.textTheme.titleSmall),
                Row(
                  children: [
                    const SizedBox(width: 92, child: Text('Width (mm)')),
                    Expanded(
                      child: Slider(
                        value: _printWidthMm,
                        min: 40,
                        max: 250,
                        divisions: 42,
                        onChanged: _hasPhoto
                            ? (v) => setState(() => _printWidthMm = v)
                            : null,
                      ),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text(
                        '${_printWidthMm.round()} mm',
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
                if (dpi == null)
                  const Text('DPI will appear here after you choose a photo.')
                else
                  Row(
                    children: [
                      Icon(
                        dpi.isPrintReady
                            ? Icons.check_circle
                            : Icons.warning_amber,
                        color: dpi.isPrintReady
                            ? AppTheme.seed
                            : AppTheme.accent,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(dpi.message)),
                    ],
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: _pageIndex.clamp(
                  0,
                  widget.project.pages.length - 1,
                ),
                decoration: const InputDecoration(labelText: 'Choose page'),
                items: [
                  for (var i = 0; i < widget.project.pages.length; i++)
                    DropdownMenuItem(
                      value: i,
                      child: Text(widget.project.pages[i].name),
                    ),
                ],
                onChanged: (v) => setState(() => _pageIndex = v ?? _pageIndex),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _hasPhoto && !_photoBusy ? _savePhoto : null,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Save'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: _hasPhoto && !_photoBusy ? _addPhotoToPage : null,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Add to Page'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // --- AI Models content ----------------------------------------------------

  Widget _aiModelsContent(ThemeData theme) {
    if (_packsLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'AI models download once, then run offline. BG Remove, '
          'Upscale and OCR run on the photo above'
          '.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        for (final pack in _packs.packs) _packCard(theme, pack),
      ],
    );
  }

  Widget _packCard(ThemeData theme, ModelPack pack) {
    final installed = _installed[pack.id] ?? false;
    final downloading = _downloadProgress.containsKey(pack.id);
    final fraction = _downloadProgress[pack.id];
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(pack.name, style: theme.textTheme.titleSmall),
                ),
                Text('${pack.sizeMb.toStringAsFixed(1)} MB'),
              ],
            ),
            if (pack.description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(pack.description, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 8),
            if (downloading) ...[
              LinearProgressIndicator(value: fraction),
              const SizedBox(height: 4),
              Text(
                fraction == null
                    ? 'Downloading...'
                    : 'Download ${(fraction * 100).round()}%',
              ),
            ] else
              Row(
                children: [
                  Icon(
                    installed
                        ? Icons.check_circle
                        : Icons.cloud_download_outlined,
                    size: 18,
                    color: installed
                        ? AppTheme.seed
                        : theme.colorScheme.outline,
                  ),
                  const SizedBox(width: 6),
                  Text(installed ? 'Installed' : 'Not downloaded'),
                  const Spacer(),
                  if (installed)
                    TextButton.icon(
                      onPressed: () => _deletePack(pack),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('Delete'),
                    )
                  else
                    FilledButton.tonalIcon(
                      onPressed: () => _downloadPack(pack),
                      icon: const Icon(Icons.download, size: 18),
                      label: const Text('Download'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  // --- Urdu Tools content ---------------------------------------------------

  Widget _urduToolsContent(ThemeData theme) {
    final counts = _text.counts(_urduText.text);
    final findCount = _findText.text.isEmpty
        ? 0
        : _text.find(_urduText.text, _findText.text).length;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _urduText,
          maxLines: 6,
          textDirection: TextDirection.rtl,
          decoration: const InputDecoration(
            labelText: 'Write or paste Urdu text here',
            alignLabelWithHint: true,
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        Text(
          'Words: ${counts.words}  |  Characters: ${counts.characters}  |  '
          'Sentences: ${counts.sentences}  |  Paragraphs: ${counts.paragraphs}  |  '
          'Reading time: ${counts.readingTimeMinutes.toStringAsFixed(1)} min',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _findText,
                decoration: const InputDecoration(labelText: 'Find'),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _replaceText,
                decoration: const InputDecoration(labelText: 'Replace'),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: _runReplace,
              child: Text('Replace ($findCount)'),
            ),
          ],
        ),
        if (_spellChecked) ...[
          const SizedBox(height: 16),
          Text(
            _spellIssues.isEmpty
                ? 'Spell check: no mistakes found.'
                : 'Spell check mistakes (${_spellIssues.length}):',
            style: theme.textTheme.titleSmall,
          ),
          for (final issue in _spellIssues)
            Card(
              margin: const EdgeInsets.only(top: 8),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      issue.word,
                      textDirection: TextDirection.rtl,
                      style: TextStyle(
                        color: AppTheme.accent,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    if (issue.suggestions.isEmpty)
                      const Text('No suggestions found.')
                    else
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final suggestion in issue.suggestions)
                            ActionChip(
                              label: Text(suggestion.word),
                              onPressed: () =>
                                  _applySuggestion(issue, suggestion),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
        ],
        if (_summary != null && _summary!.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Summary', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          SelectableText(_summary!, textDirection: TextDirection.rtl),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () => _addTextToPage(_summary!, headline: false),
            icon: const Icon(Icons.note_add_outlined),
            label: const Text('Add Summary to Page'),
          ),
        ],
        if (_headlines != null &&
            (_headlines!.headlines.isNotEmpty ||
                _headlines!.subheadlines.isNotEmpty)) ...[
          const SizedBox(height: 16),
          Text(
            'Headline suggestions (tap to add to page)',
            style: theme.textTheme.titleSmall,
          ),
          for (final headline in _headlines!.headlines)
            ListTile(
              dense: true,
              leading: const Icon(Icons.title),
              title: Text(headline, textDirection: TextDirection.rtl),
              onTap: () => _addTextToPage(headline, headline: true),
            ),
          for (final sub in _headlines!.subheadlines)
            ListTile(
              dense: true,
              leading: const Icon(Icons.subtitles_outlined),
              title: Text(sub, textDirection: TextDirection.rtl),
              onTap: () => _addTextToPage(sub, headline: false),
            ),
        ],
      ],
    );
  }

  // --- Translate content ----------------------------------------------------

  Widget _translateContent(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          _urduToEnglish ? 'Urdu -> English' : 'English -> Urdu',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        const Text(
          'The language model downloads the first time (internet needed); '
          'after that, translation works offline.',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _translateInput,
          maxLines: 5,
          textDirection: _urduToEnglish ? TextDirection.rtl : TextDirection.ltr,
          decoration: const InputDecoration(
            labelText: 'Write text',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _translateBusy ? null : _translate,
          icon: _translateBusy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.translate),
          label: const Text('Translate'),
        ),
        if (_translated != null) ...[
          const SizedBox(height: 16),
          Text('Translation', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SelectableText(
                _translated!,
                textDirection: _urduToEnglish
                    ? TextDirection.ltr
                    : TextDirection.rtl,
                style: theme.textTheme.bodyLarge,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: _translated!));
                  _snack('Translation copied.');
                },
                icon: const Icon(Icons.copy_outlined),
                label: const Text('Copy'),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: () => _addTextToPage(_translated!, headline: false),
                icon: const Icon(Icons.note_add_outlined),
                label: const Text('Add to Page'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  // --- Preflight content ----------------------------------------------------

  Widget _preflightContent(ThemeData theme) {
    if (_preflightBusy && _preflight == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final results = _preflight;
    if (results == null) {
      return const Center(
        child: Text('Tap the button above to run the preflight check.'),
      );
    }
    final total = results.values.fold(0, (sum, l) => sum + l.length);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Icon(
              total == 0 ? Icons.check_circle : Icons.warning_amber,
              color: total == 0 ? AppTheme.seed : AppTheme.accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                total == 0
                    ? 'All good — ready for print/export.'
                    : '$total issue(s) found; details below.',
                style: theme.textTheme.titleSmall,
              ),
            ),
            if (_preflightBusy)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        for (var i = 0; i < widget.project.pages.length; i++) ...[
          const SizedBox(height: 16),
          Text(
            '${widget.project.pages[i].name} — '
            '${results[i]?.length ?? 0} issue(s)',
            style: theme.textTheme.titleSmall,
          ),
          if ((results[i] ?? const []).isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('No issues on this page.'),
            ),
          for (final issue in results[i] ?? const <PreflightIssue>[])
            ListTile(
              dense: true,
              leading: Icon(
                switch (issue.severity) {
                  PreflightSeverity.error => Icons.error_outline,
                  PreflightSeverity.warning => Icons.warning_amber_outlined,
                  PreflightSeverity.info => Icons.info_outline,
                },
                color: switch (issue.severity) {
                  PreflightSeverity.error => AppTheme.accent,
                  PreflightSeverity.warning => AppTheme.gold,
                  PreflightSeverity.info => theme.colorScheme.outline,
                },
              ),
              title: Text(issue.displayTitle(AppLanguage.isUrdu)),
              subtitle: Text(
                '${issue.displayElement(AppLanguage.isUrdu)}\n'
                '${issue.displayMessage(AppLanguage.isUrdu)}',
              ),
              isThreeLine: true,
            ),
        ],
      ],
    );
  }
}
