import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../models/project.dart';

/// Photo studio: pick a photo, preview non-destructive adjustments
/// (brightness / contrast / saturation / rotation / crop aspect), then add
/// it as an image element to a project page.
///
/// Adjustments are stored in [PageElement.extra] — the original file on the
/// phone is never modified.
class PhotoStudioScreen extends StatefulWidget {
  const PhotoStudioScreen({super.key, this.project});

  final NewspaperProject? project;

  @override
  State<PhotoStudioScreen> createState() => _PhotoStudioScreenState();
}

class _PhotoStudioScreenState extends State<PhotoStudioScreen> {
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _caption = TextEditingController();

  String? _imagePath;
  double _brightness = 0; // -1..1
  double _contrast = 1; // 0..2
  double _saturation = 1; // 0..2
  int _quarterTurns = 0;
  double? _aspect; // null = free/original
  int _pageIndex = 0;
  bool _busy = false;

  static const Map<String, double?> _aspects = {
    'Original': null,
    '1:1': 1,
    '4:3': 4 / 3,
    '3:2': 3 / 2,
    '16:9': 16 / 9,
    '3:4': 3 / 4,
  };

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  /// Copies the picked photo into app storage so the project keeps
  /// working after the gallery/camera temp file is cleaned up.
  Future<String> _copyToAppStorage(String sourcePath) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/photos');
    await dir.create(recursive: true);
    if (sourcePath.startsWith('${dir.path}/')) return sourcePath;
    final dot = sourcePath.lastIndexOf('.');
    final ext = dot >= 0 ? sourcePath.substring(dot).toLowerCase() : '.jpg';
    final dest =
        '${dir.path}/photo-${DateTime.now().microsecondsSinceEpoch}$ext';
    await File(sourcePath).copy(dest);
    return dest;
  }

  Future<void> _pick(ImageSource source) async {
    setState(() => _busy = true);
    try {
      final XFile? file = await _picker.pickImage(source: source);
      if (file != null) {
        final copiedPath = await _copyToAppStorage(file.path);
        if (!mounted) return;
        setState(() {
          _imagePath = copiedPath;
          _brightness = 0;
          _contrast = 1;
          _saturation = 1;
          _quarterTurns = 0;
          _aspect = null;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Photo pick nahi ho saki: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Combined brightness+contrast+saturation colour matrix (4x5).
  ColorFilter get _filter {
    final double s = _saturation;
    final double c = _contrast;
    final double offset = 127.5 * (1 - c) + _brightness * 255;
    // Saturation matrix rows (luminance weights 0.2126/0.7152/0.0722).
    final List<List<double>> sat = [
      [0.2126 + 0.7874 * s, 0.7152 - 0.7152 * s, 0.0722 - 0.0722 * s],
      [0.2126 - 0.2126 * s, 0.7152 + 0.2848 * s, 0.0722 - 0.0722 * s],
      [0.2126 - 0.2126 * s, 0.7152 - 0.7152 * s, 0.0722 + 0.9278 * s],
    ];
    final List<double> m = <double>[];
    for (final row in sat) {
      m.addAll([row[0] * c, row[1] * c, row[2] * c, 0, offset]);
    }
    m.addAll([0, 0, 0, 1, 0]);
    return ColorFilter.matrix(m);
  }

  void _reset() => setState(() {
    _brightness = 0;
    _contrast = 1;
    _saturation = 1;
    _quarterTurns = 0;
    _aspect = null;
  });

  Future<void> _addToPage() async {
    final project = widget.project;
    final pickedPath = _imagePath;
    if (project == null || pickedPath == null || _busy) return;
    setState(() => _busy = true);
    try {
      final path = await _copyToAppStorage(pickedPath);
      if (!mounted) return;
      if (project.pages.isEmpty) {
        project.pages.add(NewspaperPage(id: 'page-1'));
      }
      final page = project.pages[_pageIndex.clamp(0, project.pages.length - 1)];
      final double w = page.width * 0.6;
      final double h = _aspect != null ? w / _aspect! : w * 0.66;
      page.elements.add(
        PageElement(
          id: 'img-${DateTime.now().microsecondsSinceEpoch}',
          type: 'image',
          text: _caption.text.trim(), // caption
          x: 24,
          y: 24,
          width: w,
          height: h,
          extra: {
            'imagePath': path,
            'brightness': _brightness,
            'contrast': _contrast,
            'saturation': _saturation,
            'quarterTurns': _quarterTurns % 4,
            'aspectRatio': _aspect,
          },
        ),
      );
      project.touch();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Photo "${page.name}" par add ho gayi.')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Photo add nahi ho saki: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) {
    return Row(
      children: [
        SizedBox(width: 96, child: Text(label)),
        Expanded(
          child: Slider(
            value: value,
            min: min,
            max: max,
            onChanged: _imagePath == null ? null : onChanged,
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(value.toStringAsFixed(2), textAlign: TextAlign.end),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final project = widget.project;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Photo Studio')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (project == null)
            Card(
              color: theme.colorScheme.errorContainer,
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Koi project open nahi — photo edit preview ho sakta hai, '
                  'lekin page par add karne ke liye pehle project kholen.',
                ),
              ),
            ),
          const SizedBox(height: 8),
          // Preview
          Card(
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              height: 300,
              child: _imagePath == null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.photo_outlined,
                            size: 56,
                            color: theme.colorScheme.outline,
                          ),
                          const SizedBox(height: 8),
                          const Text('Gallery ya camera se photo chunen'),
                        ],
                      ),
                    )
                  : Center(
                      child: AspectRatio(
                        aspectRatio: _aspect ?? 4 / 3,
                        child: RotatedBox(
                          quarterTurns: _quarterTurns,
                          child: ColorFiltered(
                            colorFilter: _filter,
                            child: Image.file(
                              File(_imagePath!),
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const Center(
                                child: Text('Photo load nahi ho saki'),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _busy ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Gallery'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _busy ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Camera'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text('Adjustments', style: theme.textTheme.titleMedium),
          _slider(
            'Brightness',
            _brightness,
            -1,
            1,
            (v) => setState(() => _brightness = v),
          ),
          _slider(
            'Contrast',
            _contrast,
            0,
            2,
            (v) => setState(() => _contrast = v),
          ),
          _slider(
            'Saturation',
            _saturation,
            0,
            2,
            (v) => setState(() => _saturation = v),
          ),
          const SizedBox(height: 8),
          Text('Crop aspect (visual)', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: _aspects.entries
                .map(
                  (e) => ChoiceChip(
                    label: Text(e.key),
                    selected: _aspect == e.value,
                    onSelected: _imagePath == null
                        ? null
                        : (_) => setState(() => _aspect = e.value),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _imagePath == null
                    ? null
                    : () => setState(() => _quarterTurns++),
                icon: const Icon(Icons.rotate_right),
                label: const Text('Rotate 90°'),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: _imagePath == null ? null : _reset,
                icon: const Icon(Icons.restart_alt),
                label: const Text('Reset'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _caption,
            decoration: const InputDecoration(
              labelText: 'Caption (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          if (project != null && project.pages.length > 1) ...[
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              initialValue: _pageIndex.clamp(0, project.pages.length - 1),
              decoration: const InputDecoration(
                labelText: 'Page',
                border: OutlineInputBorder(),
              ),
              items: [
                for (int i = 0; i < project.pages.length; i++)
                  DropdownMenuItem(
                    value: i,
                    child: Text(project.pages[i].name),
                  ),
              ],
              onChanged: (v) => setState(() => _pageIndex = v ?? 0),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: (_imagePath == null || project == null || _busy)
                ? null
                : _addToPage,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Page par add karen'),
          ),
          const SizedBox(height: 12),
          Text(
            'Note: photo app storage mein copy ho jati hai; adjustments '
            'non-destructive hain aur PDF export mein apply hote hain.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ),
    );
  }
}
