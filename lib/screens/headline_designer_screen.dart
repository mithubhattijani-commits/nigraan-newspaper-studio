import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/project.dart';
import '../services/text_style_presets.dart';
import '../services/remote_config.dart';
import '../services/layout_assistant_service.dart';

/// Headline / text style designer.
///
/// User khud reference-style design bana sakta hai: Nastaliq/Naskh ya
/// imported custom font, size, bold weight, text colour, background
/// bar/box (black/white/red/blue...), outline/stroke, shadow, letter
/// spacing, line height aur alignment. Style preset save karke baad
/// mein reuse bhi ho sakta hai (built-in + apne saved presets).
class HeadlineDesignerScreen extends StatefulWidget {
  const HeadlineDesignerScreen({
    super.key,
    this.project,
    this.onProjectChanged,
  });

  final NewspaperProject? project;
  final ValueChanged<NewspaperProject>? onProjectChanged;

  @override
  State<HeadlineDesignerScreen> createState() => _HeadlineDesignerScreenState();
}

class _HeadlineDesignerScreenState extends State<HeadlineDesignerScreen> {
  static const _builtinFonts = [
    'Noto Nastaliq Urdu',
    'Gulzar',
    'Noto Naskh Arabic',
  ];
  static const _swatches = <(String, int?)>[
    ('None', null),
    ('Black', 0xFF111111),
    ('White', 0xFFFFFFFF),
    ('Red', 0xFFB71C1C),
    ('Blue', 0xFF0D47A1),
    ('Green', 0xFF14532D),
    ('Gold', 0xFFF5C542),
    ('Cream', 0xFFFFF8E1),
  ];

  final _controller = TextEditingController();
  late final NewspaperProject _project;
  int _pageIndex = 0;
  int _addedCount = 0;
  bool _topBottomRules = true;

  NewspaperTextStyle _style = builtinTextStyles.first;
  List<NewspaperTextStyle> _customPresets = [];
  List<NewspaperTextStyle> _remotePresets = [];
  List<String> _customFonts = [];

  List<String> get _fonts => [..._builtinFonts, ..._customFonts];
  List<NewspaperTextStyle> get _allPresets => [
    ..._remotePresets,
    ...builtinTextStyles,
    ..._customPresets,
  ];

  @override
  void initState() {
    super.initState();
    _project =
        widget.project ??
        NewspaperProject(id: 'draft-${DateTime.now().microsecondsSinceEpoch}');
    _controller.addListener(() => setState(() {}));
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    try {
      await CustomFontService.loadAll();
      final presets = await StylePresetStore.loadCustom();
      final fonts = await CustomFontService.families();
      await RemoteConfigService.loadCached();
      final cfg = await RemoteConfigService.refresh();
      if (!mounted) return;
      setState(() {
        _customPresets = presets;
        _customFonts = fonts;
        _remotePresets = cfg.headlineStyles;
      });
    } catch (_) {
      // Saved presets/fonts are optional; built-ins still work.
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _update(NewspaperTextStyle s) => setState(() => _style = s);

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _importFont() async {
    try {
      await _importFontInner();
    } catch (e) {
      if (mounted) _snack('Font import fail: $e');
    }
  }

  Future<void> _importFontInner() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['ttf', 'otf'],
    );
    final path = result?.files.single.path;
    if (path == null || !mounted) return;
    final suggested = result!.files.single.name
        .replaceAll(RegExp(r'\.(ttf|otf)$', caseSensitive: false), '')
        .replaceAll(RegExp(r'[^A-Za-z0-9 ]'), ' ')
        .trim();
    final nameController = TextEditingController(
      text: suggested.isEmpty ? 'My Urdu Font' : suggested,
    );
    final family = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Font ka naam'),
        content: TextField(
          controller: nameController,
          autofocus: true,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'e.g. Jameel Noori Nastaliq',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, nameController.text.trim()),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    nameController.dispose();
    if (family == null || family.isEmpty || !mounted) return;
    try {
      await CustomFontService.importFont(path, family);
      await _loadSaved();
      _update(_style.copyWith(fontFamily: family));
      _snack('Font "$family" import ho gaya');
    } catch (e) {
      _snack('Font import fail: $e');
    }
  }

  Future<void> _savePreset() async {
    final nameController = TextEditingController(text: _style.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Style preset save karein'),
        content: TextField(
          controller: nameController,
          autofocus: true,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'Preset ka naam',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, nameController.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    nameController.dispose();
    if (name == null || name.isEmpty) return;
    final preset = _style.copyWith(name: name);
    setState(() {
      _customPresets = [..._customPresets.where((p) => p.name != name), preset];
      _style = preset;
    });
    try {
      await StylePresetStore.saveCustom(_customPresets);
    } catch (_) {}
    if (mounted) {
      _snack('Preset "$name" save ho gaya — ab reuse kar sakte hain');
    }
  }

  Future<void> _deletePreset(NewspaperTextStyle preset) async {
    setState(
      () => _customPresets = _customPresets
          .where((p) => p.name != preset.name)
          .toList(),
    );
    try {
      await StylePresetStore.saveCustom(_customPresets);
    } catch (_) {}
  }

  void _addToPage() {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      _snack('Pehle headline likhen / Write a headline first');
      return;
    }
    final page = _project.pages[_pageIndex];
    final lines = '\n'.allMatches(text).length + 1;
    final estHeight = (lines * _style.fontSize * _style.lineHeight + 32).clamp(
      64.0,
      900.0,
    );
    final element = PageElement(
      id: 'el-${DateTime.now().microsecondsSinceEpoch}',
      type: 'headline',
      text: text,
      x: 24,
      y: 24.0 + (page.elements.length % 8) * 36,
      width: (page.width - 48).clamp(120.0, 2000.0),
      height: estHeight,
      textDirection: 'rtl',
      extra: {'topBottomRules': _topBottomRules, 'source': 'headline_designer'},
    );
    _style.applyTo(element);
    page.elements.add(element);
    _project.touch();
    widget.onProjectChanged?.call(_project);
    setState(() => _addedCount++);
    _snack('Headline added to ${page.name} (${page.elements.length} elements)');
  }

  TextAlign get _align => switch (_style.alignment) {
    'left' => TextAlign.left,
    'right' => TextAlign.right,
    'justify' => TextAlign.justify,
    _ => TextAlign.center,
  };

  Widget _preview() {
    final text = _controller.text.trim().isEmpty
        ? 'بڑی خبر کی سرخی یہاں'
        : _controller.text;
    final rule = Container(height: 3, color: Color(_style.colorValue));
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: _style.backgroundColorValue == null
            ? Colors.white
            : Color(_style.backgroundColorValue!),
        border: Border.all(color: Colors.grey.shade400),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_topBottomRules) ...[rule, const SizedBox(height: 10)],
          _style.buildText(text, align: _align),
          if (_topBottomRules) ...[const SizedBox(height: 10), rule],
        ],
      ),
    );
  }

  Widget _swatchRow({
    required String label,
    required int? selected,
    required ValueChanged<int?> onPick,
    bool allowNone = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (name, value) in _swatches)
              if (allowNone || value != null)
                ChoiceChip(
                  avatar: value == null
                      ? const Icon(Icons.block, size: 16)
                      : CircleAvatar(radius: 8, backgroundColor: Color(value)),
                  label: Text(name),
                  selected: selected == value,
                  onSelected: (_) => onPick(value),
                ),
          ],
        ),
      ],
    );
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
    String valueLabel,
  ) => Row(
    children: [
      SizedBox(width: 130, child: Text(label)),
      Expanded(
        child: Slider(value: value, min: min, max: max, onChanged: onChanged),
      ),
      SizedBox(width: 44, child: Text(valueLabel)),
    ],
  );

  /// Layout-assistant hint: suggested size for the page width, lines at
  /// the current size, and typography warnings. Measure-only — the
  /// headline text is never changed.
  Widget _assistantHint() {
    final text = _controller.text.trim();
    if (text.isEmpty) return const SizedBox.shrink();
    final page = _project.pages[_pageIndex];
    final boxWidth = (page.width - 48).clamp(120.0, 2000.0);
    final sug = suggestHeadlineFontSize(
      text,
      boxWidth: boxWidth,
      fontFamily: _style.fontFamily,
    );
    final est = estimateTextFit(
      text,
      width: boxWidth,
      height: double.infinity,
      fontSize: _style.fontSize,
      lineHeight: _style.lineHeight,
      fontFamily: _style.fontFamily,
      fontWeight: _style.fontWeight,
    );
    final warnings = <String>[
      if (est.linesNeeded > 2)
        'Is size par ${est.linesNeeded} lines lagen gi — '
            '${sug.fontSize.round()}pt par 2 line mein aye gi.',
      if (_style.letterSpacing > 0.2 && hasUrduScript(text))
        'Letter spacing Urdu haroof ka jor tor deti hai — 0 rakhen.',
      if ((_style.fontFamily == 'Noto Nastaliq Urdu' ||
              _style.fontFamily == 'Gulzar') &&
          _style.lineHeight < 1.35)
        'Line spacing kam hai — Nastaliq lines kat sakti hain.',
      if (contrastRatio(
            _style.colorValue,
            _style.backgroundColorValue ?? 0xFFFFFFFF,
          ) <
          3)
        'Text/background contrast kam hai — parhna mushkil ho ga.',
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Assistant: is page width ke liye munasib size '
              '~${sug.fontSize.round()}pt hai '
              '(abhi ${_style.fontSize.round()}pt, '
              '${est.linesNeeded} line). Text nahi badla gaya.',
            ),
            for (final w in warnings)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_outlined, size: 18),
                    const SizedBox(width: 6),
                    Expanded(child: Text(w)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Headline Designer — سرخی'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(_project),
            child: const Text('Done'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Directionality(
            textDirection: TextDirection.rtl,
            child: TextField(
              controller: _controller,
              maxLines: 4,
              minLines: 2,
              textAlign: _align,
              style: TextStyle(
                fontFamily: _style.fontFamily,
                fontFamilyFallback: _builtinFonts,
                fontSize: 28,
                height: 1.7,
                fontWeight: FontWeight.w700,
              ),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'Headline (multi-line)',
                hintText: 'سرخی لکھیں…\nدوسری لائن بھی لکھ سکتے ہیں',
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Preview', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          _preview(),
          const SizedBox(height: 12),
          _assistantHint(),
          const SizedBox(height: 16),
          const Text(
            'Style presets (tap = apply, long-press custom = delete)',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in _allPresets)
                GestureDetector(
                  onLongPress: _customPresets.contains(preset)
                      ? () => _deletePreset(preset)
                      : null,
                  child: ChoiceChip(
                    label: Text(preset.name),
                    selected: _style.name == preset.name,
                    onSelected: (_) => _update(preset),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _fonts.contains(_style.fontFamily)
                      ? _style.fontFamily
                      : _builtinFonts.first,
                  decoration: const InputDecoration(
                    labelText: 'Font',
                    border: OutlineInputBorder(),
                  ),
                  items: _fonts
                      .map((f) => DropdownMenuItem(value: f, child: Text(f)))
                      .toList(),
                  onChanged: (v) => _update(
                    _style.copyWith(fontFamily: v ?? _style.fontFamily),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _importFont,
                icon: const Icon(Icons.upload_file),
                label: const Text('Import font'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('Alignment'),
              const SizedBox(width: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'right',
                    icon: Icon(Icons.format_align_right),
                  ),
                  ButtonSegment(
                    value: 'center',
                    icon: Icon(Icons.format_align_center),
                  ),
                  ButtonSegment(
                    value: 'left',
                    icon: Icon(Icons.format_align_left),
                  ),
                  ButtonSegment(
                    value: 'justify',
                    icon: Icon(Icons.format_align_justify),
                  ),
                ],
                selected: {_style.alignment},
                onSelectionChanged: (s) =>
                    _update(_style.copyWith(alignment: s.first)),
              ),
            ],
          ),
          _slider(
            'Size',
            _style.fontSize,
            14,
            120,
            (v) => _update(_style.copyWith(fontSize: v)),
            '${_style.fontSize.round()}',
          ),
          _slider(
            'Bold weight',
            _style.fontWeight.toDouble(),
            100,
            900,
            (v) =>
                _update(_style.copyWith(fontWeight: (v / 100).round() * 100)),
            '${_style.fontWeight}',
          ),
          _slider(
            'Line spacing',
            _style.lineHeight,
            1.0,
            2.6,
            (v) => _update(_style.copyWith(lineHeight: v)),
            _style.lineHeight.toStringAsFixed(1),
          ),
          _slider(
            'Letter spacing',
            _style.letterSpacing,
            -2,
            8,
            (v) => _update(_style.copyWith(letterSpacing: v)),
            _style.letterSpacing.toStringAsFixed(1),
          ),
          _slider(
            'Outline / stroke',
            _style.strokeWidth,
            0,
            4,
            (v) => _update(_style.copyWith(strokeWidth: v)),
            _style.strokeWidth.toStringAsFixed(1),
          ),
          _slider(
            'Shadow blur',
            _style.shadowBlur,
            0,
            12,
            (v) => _update(_style.copyWith(shadowBlur: v)),
            _style.shadowBlur.toStringAsFixed(0),
          ),
          _slider(
            'Shadow offset',
            _style.shadowDx,
            -8,
            8,
            (v) => _update(_style.copyWith(shadowDx: v, shadowDy: v)),
            _style.shadowDx.toStringAsFixed(0),
          ),
          const SizedBox(height: 8),
          _swatchRow(
            label: 'Text colour',
            selected: _style.colorValue,
            onPick: (v) =>
                _update(_style.copyWith(colorValue: v ?? 0xFF000000)),
          ),
          const SizedBox(height: 12),
          _swatchRow(
            label: 'Background bar / box',
            selected: _style.backgroundColorValue,
            allowNone: true,
            onPick: (v) => _update(
              v == null
                  ? _style.copyWith(clearBackground: true)
                  : _style.copyWith(backgroundColorValue: v),
            ),
          ),
          const SizedBox(height: 12),
          _swatchRow(
            label: 'Outline colour',
            selected: _style.strokeColorValue,
            onPick: (v) =>
                _update(_style.copyWith(strokeColorValue: v ?? 0xFF000000)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Top / bottom rule lines'),
            value: _topBottomRules,
            onChanged: (v) => setState(() => _topBottomRules = v),
          ),
          if (_project.pages.length > 1)
            DropdownButtonFormField<int>(
              initialValue: _pageIndex,
              decoration: const InputDecoration(
                labelText: 'Add to page',
                border: OutlineInputBorder(),
              ),
              items: [
                for (var i = 0; i < _project.pages.length; i++)
                  DropdownMenuItem(
                    value: i,
                    child: Text(_project.pages[i].name),
                  ),
              ],
              onChanged: (v) => setState(() => _pageIndex = v ?? 0),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _addToPage,
                  icon: const Icon(Icons.add_box),
                  label: const Text('Add headline to page'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _savePreset,
                icon: const Icon(Icons.bookmark_add_outlined),
                label: const Text('Save preset'),
              ),
            ],
          ),
          if (_addedCount > 0) ...[
            const SizedBox(height: 8),
            Text('$_addedCount headline(s) added this session'),
          ],
        ],
      ),
    );
  }
}
