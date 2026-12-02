import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/project.dart';

// Bundled OFL fonts: Noto Nastaliq Urdu, Gulzar and Noto Naskh Arabic
// (declared in pubspec.yaml; licenses in assets/licenses/).
// NOTE (storage): services/project_storage.dart did not exist when this
// module was built, so saving is in-memory (mutates [project] and calls
// [onProjectChanged] if supplied). Wire onProjectChanged to
// ProjectStorage.save(...) at integration time.

enum _StylePreset { headline, subheading, body, caption }

enum _DirMode { rtl, ltr, auto }

class UrduComposingScreen extends StatefulWidget {
  const UrduComposingScreen({super.key, this.project, this.onProjectChanged});

  final NewspaperProject? project;

  /// Called after the project is mutated (add-to-page / save).
  final ValueChanged<NewspaperProject>? onProjectChanged;

  @override
  State<UrduComposingScreen> createState() => _UrduComposingScreenState();
}

class _UrduComposingScreenState extends State<UrduComposingScreen> {
  static const _fonts = ['Noto Nastaliq Urdu', 'Gulzar', 'Noto Naskh Arabic'];
  static const _colors = <Color>[
    Colors.black,
    Color(0xFFB71C1C),
    Color(0xFF0D47A1),
    Color(0xFF1B5E20),
    Color(0xFF4A148C),
  ];

  final _controller = TextEditingController();
  late final NewspaperProject _project;
  int _pageIndex = 0;
  _StylePreset _preset = _StylePreset.body;
  _DirMode _dirMode = _DirMode.rtl;
  String _font = _fonts.first;
  double _fontSize = 20;
  double _lineHeight = 1.9;
  TextAlign _align = TextAlign.right;
  Color _color = Colors.black;
  bool _bold = false;
  int _addedCount = 0;

  @override
  void initState() {
    super.initState();
    _project =
        widget.project ??
        NewspaperProject(id: 'draft-${DateTime.now().microsecondsSinceEpoch}');
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  TextDirection get _direction {
    switch (_dirMode) {
      case _DirMode.rtl:
        return TextDirection.rtl;
      case _DirMode.ltr:
        return TextDirection.ltr;
      case _DirMode.auto:
        // First strong character decides: Arabic block => RTL.
        for (final r in _controller.text.runes) {
          if (r >= 0x0600 && r <= 0x06FF) return TextDirection.rtl;
          if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) {
            return TextDirection.ltr;
          }
        }
        return TextDirection.rtl;
    }
  }

  TextStyle get _style => TextStyle(
    fontFamily: _font,
    fontFamilyFallback: _fonts.where((f) => f != _font).toList(),
    fontSize: _fontSize,
    height: _lineHeight,
    color: _color,
    fontWeight: _bold ? FontWeight.w700 : FontWeight.w400,
  );

  void _applyPreset(_StylePreset p) {
    setState(() {
      _preset = p;
      switch (p) {
        case _StylePreset.headline:
          _fontSize = 40;
          _lineHeight = 1.7;
          _bold = true;
          _align = TextAlign.center;
        case _StylePreset.subheading:
          _fontSize = 26;
          _lineHeight = 1.8;
          _bold = true;
          _align = TextAlign.right;
        case _StylePreset.body:
          _fontSize = 20;
          _lineHeight = 1.9;
          _bold = false;
          _align = TextAlign.justify;
        case _StylePreset.caption:
          _fontSize = 14;
          _lineHeight = 1.6;
          _bold = false;
          _align = TextAlign.center;
      }
    });
  }

  String get _alignName => switch (_align) {
    TextAlign.left => 'left',
    TextAlign.center => 'center',
    TextAlign.justify => 'justify',
    _ => 'right',
  };

  void _addToPage() {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      _snack('Pehle text likhen / Write some text first');
      return;
    }
    final page = _project.pages[_pageIndex];
    final lines = '\n'.allMatches(text).length + 1;
    final estHeight = (lines * _fontSize * _lineHeight + 24).clamp(48.0, 900.0);
    page.elements.add(
      PageElement(
        id: 'el-${DateTime.now().microsecondsSinceEpoch}',
        type: _preset == _StylePreset.headline ? 'headline' : 'text',
        text: text,
        x: 24,
        // Cascade new boxes so they don't stack exactly on each other.
        y: 24.0 + (page.elements.length % 8) * 36,
        width: (page.width - 48).clamp(120.0, 2000.0),
        height: estHeight,
        fontSize: _fontSize,
        fontFamily: _font,
        colorValue: _color.toARGB32(),
        alignment: _alignName,
        lineHeight: _lineHeight,
        fontWeight: _bold ? 700 : 400,
        textDirection: _direction == TextDirection.rtl ? 'rtl' : 'ltr',
        extra: {'preset': _preset.name, 'source': 'urdu_composing'},
      ),
    );
    _project.touch();
    widget.onProjectChanged?.call(_project);
    setState(() => _addedCount++);
    _snack('Text box added to ${page.name} (${page.elements.length} elements)');
  }

  void _save() {
    _project.touch();
    if (widget.onProjectChanged != null) {
      widget.onProjectChanged!(_project);
      _snack('Saved');
    } else {
      // No ProjectStorage wired yet: honest in-memory note, not a fake save.
      _snack('In-memory only — ProjectStorage not wired yet');
    }
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  @override
  Widget build(BuildContext context) {
    final words = _controller.text.trim().isEmpty
        ? 0
        : _controller.text.trim().split(RegExp(r'\s+')).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Urdu Composing — اردو کمپوزنگ'),
        actions: [
          IconButton(
            tooltip: 'Copy text',
            icon: const Icon(Icons.copy),
            onPressed: _controller.text.isEmpty
                ? null
                : () async {
                    try {
                      await Clipboard.setData(
                        ClipboardData(text: _controller.text),
                      );
                      if (mounted) _snack('Copied');
                    } catch (_) {
                      if (mounted) _snack('Copy nahi ho saka');
                    }
                  },
          ),
          IconButton(
            tooltip: 'Save',
            icon: const Icon(Icons.save),
            onPressed: _save,
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_project),
            child: const Text('Done'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Style presets
          Wrap(
            spacing: 8,
            children: [
              for (final p in _StylePreset.values)
                ChoiceChip(
                  label: Text(switch (p) {
                    _StylePreset.headline => 'Headline سرخی',
                    _StylePreset.subheading => 'Subheading ذیلی سرخی',
                    _StylePreset.body => 'Body متن',
                    _StylePreset.caption => 'Caption کیپشن',
                  }),
                  selected: _preset == p,
                  onSelected: (_) => _applyPreset(p),
                ),
            ],
          ),
          const SizedBox(height: 12),
          // Editor (RTL Urdu Unicode; English words mix in naturally)
          Directionality(
            textDirection: _direction,
            child: TextField(
              controller: _controller,
              maxLines: 8,
              minLines: 4,
              textAlign: _align,
              style: _style,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'یہاں اردو / سنڌي لکھیں… (English bhi mix kar sakte hain)',
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '$words words • ${_controller.text.length} characters'
            '${_addedCount > 0 ? ' • $_addedCount box(es) added this session' : ''}',
          ),
          const SizedBox(height: 12),
          // Font + direction
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _font,
                  decoration: const InputDecoration(
                    labelText: 'Font',
                    border: OutlineInputBorder(),
                  ),
                  items: _fonts
                      .map((f) => DropdownMenuItem(value: f, child: Text(f)))
                      .toList(),
                  onChanged: (v) => setState(() => _font = v ?? _font),
                ),
              ),
              const SizedBox(width: 12),
              SegmentedButton<_DirMode>(
                segments: const [
                  ButtonSegment(value: _DirMode.rtl, label: Text('RTL')),
                  ButtonSegment(value: _DirMode.auto, label: Text('Auto')),
                  ButtonSegment(value: _DirMode.ltr, label: Text('LTR')),
                ],
                selected: {_dirMode},
                onSelectionChanged: (s) => setState(() => _dirMode = s.first),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Sindhi text: font mein Noto Naskh Arabic chunein, Sindhi haroof isi fallback se sahi dikhte hain.',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 12),
          // Alignment + bold
          Row(
            children: [
              SegmentedButton<TextAlign>(
                segments: const [
                  ButtonSegment(
                    value: TextAlign.right,
                    icon: Icon(Icons.format_align_right),
                  ),
                  ButtonSegment(
                    value: TextAlign.center,
                    icon: Icon(Icons.format_align_center),
                  ),
                  ButtonSegment(
                    value: TextAlign.left,
                    icon: Icon(Icons.format_align_left),
                  ),
                  ButtonSegment(
                    value: TextAlign.justify,
                    icon: Icon(Icons.format_align_justify),
                  ),
                ],
                selected: {_align},
                onSelectionChanged: (s) => setState(() => _align = s.first),
              ),
              const SizedBox(width: 12),
              FilterChip(
                label: const Text('Bold'),
                selected: _bold,
                onSelected: (v) => setState(() => _bold = v),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _slider(
            'Font size',
            _fontSize,
            10,
            72,
            (v) => setState(() => _fontSize = v),
            '${_fontSize.round()}',
          ),
          _slider(
            'Line spacing',
            _lineHeight,
            1.0,
            3.0,
            (v) => setState(() => _lineHeight = v),
            _lineHeight.toStringAsFixed(1),
          ),
          // Colour swatches
          Row(
            children: [
              const Text('Colour: '),
              for (final c in _colors)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: InkWell(
                    onTap: () => setState(() => _color = c),
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: c,
                      child: _color == c
                          ? const Icon(
                              Icons.check,
                              color: Colors.white,
                              size: 18,
                            )
                          : null,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          // Live preview exactly as it will sit on the page
          const Text('Preview', style: TextStyle(fontWeight: FontWeight.bold)),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: Colors.grey.shade400),
            ),
            child: Directionality(
              textDirection: _direction,
              child: Text(
                _controller.text.isEmpty
                    ? 'سرخی یہاں نظر آئے گی'
                    : _controller.text,
                textAlign: _align,
                style: _style,
              ),
            ),
          ),
          const SizedBox(height: 16),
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
                  label: const Text('Add text box to page'),
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: _controller.text.isEmpty
                    ? null
                    : () => setState(_controller.clear),
                icon: const Icon(Icons.clear),
                label: const Text('Clear'),
              ),
            ],
          ),
        ],
      ),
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
      SizedBox(width: 110, child: Text(label)),
      Expanded(
        child: Slider(value: value, min: min, max: max, onChanged: onChanged),
      ),
      SizedBox(width: 36, child: Text(valueLabel)),
    ],
  );
}
