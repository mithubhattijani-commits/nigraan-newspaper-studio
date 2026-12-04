import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';

import '../models/branding_settings.dart';
import '../models/project.dart';
import '../services/project_storage.dart';

const _shareChannel = MethodChannel('com.nigraantv.newspaperstudio/share');

Future<void> _shareImage(String path, String text) =>
    _shareChannel.invokeMethod('shareImage', {'path': path, 'text': text});

/// Newspaper Cutting tool (Video 6/7): selected khabar/headline ko
/// masthead + date ke saath saaf cutting image bana kar share karein.
/// Templates: masthead+date / sirf khabar / social share. Font preview
/// ke saath Nastaliq/Naskh/Gulzar (Sindhi text ke liye Naskh fallback).
class CuttingMakerScreen extends StatefulWidget {
  const CuttingMakerScreen({super.key, required this.project});
  final NewspaperProject project;
  @override
  State<CuttingMakerScreen> createState() => _CuttingMakerScreenState();
}

class _CuttingMakerScreenState extends State<CuttingMakerScreen> {
  final _key = GlobalKey();
  final _headline = TextEditingController();
  final _body = TextEditingController();
  BrandingSettings _branding = BrandingSettings.defaults;
  int _template = 0; // 0 masthead+date, 1 sirf khabar, 2 social
  String _font = 'Noto Nastaliq Urdu';
  bool _showDate = true;
  bool _border = true;
  bool _busy = false;

  static const _fonts = ['Noto Nastaliq Urdu', 'Gulzar', 'Noto Naskh Arabic'];

  @override
  void initState() {
    super.initState();
    // Prefill: pehli headline + pehla text element (selected khabar).
    for (final page in widget.project.pages) {
      for (final e in page.elements) {
        if (_headline.text.isEmpty &&
            e.type == 'headline' &&
            e.text.trim().isNotEmpty) {
          _headline.text = e.text.trim();
        } else if (_body.text.isEmpty &&
            e.type == 'text' &&
            e.text.trim().length > 40) {
          _body.text = e.text.trim();
        }
      }
    }
    ProjectStorage.instance
        .loadBranding()
        .then((b) {
          if (mounted) setState(() => _branding = b);
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    _headline.dispose();
    _body.dispose();
    super.dispose();
  }

  String get _date {
    if (_branding.date.isNotEmpty) return _branding.date;
    final d = DateTime.now();
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    try {
      final boundary =
          _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/nigraan-cutting-${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      await _shareImage(
        file.path,
        '${_branding.newspaperName} — ${_headline.text.trim()}',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not share cutting: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _cutting() {
    final social = _template == 2;
    return RepaintBoundary(
      key: _key,
      child: Container(
        width: social ? 360 : double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          border: _border ? Border.all(color: Colors.black, width: 2) : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_template != 1) ...[
              Directionality(
                textDirection: TextDirection.rtl,
                child: Text(
                  _branding.newspaperName,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: _font,
                    fontFamilyFallback: _fonts,
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    color: Colors.black,
                  ),
                ),
              ),
              Directionality(
                textDirection: TextDirection.rtl,
                child: Text(
                  _branding.tagline,
                  style: TextStyle(
                    fontFamily: _font,
                    fontFamilyFallback: _fonts,
                    fontSize: 15,
                    color: Colors.black87,
                  ),
                ),
              ),
              if (_showDate)
                Text(
                  [
                    _date,
                    _branding.edition,
                    _branding.website,
                  ].where((s) => s.isNotEmpty).join('  •  '),
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
              const Divider(thickness: 2, color: Colors.black),
            ],
            Directionality(
              textDirection: TextDirection.rtl,
              child: Text(
                _headline.text.trim().isEmpty
                    ? 'سرخی یہاں لکھیں'
                    : _headline.text.trim(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: _font,
                  fontFamilyFallback: _fonts,
                  fontSize: 28,
                  height: 1.7,
                  fontWeight: FontWeight.w700,
                  color: Colors.black,
                ),
              ),
            ),
            if (_body.text.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Directionality(
                textDirection: TextDirection.rtl,
                child: Text(
                  _body.text.trim(),
                  textAlign: TextAlign.justify,
                  style: TextStyle(
                    fontFamily: _font,
                    fontFamilyFallback: _fonts,
                    fontSize: 16,
                    height: 1.9,
                    color: Colors.black,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Newspaper Cutting')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final (i, label) in [
                (0, 'Masthead + Date'),
                (1, 'News Only'),
                (2, 'Social Share'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _template == i,
                  onSelected: (_) => setState(() => _template = i),
                ),
            ],
          ),
          const SizedBox(height: 12),
          // Font preview ke saath picker (Sindhi: Naskh fallback)
          Wrap(
            spacing: 8,
            children: [
              for (final f in _fonts)
                ChoiceChip(
                  label: Text(
                    'اردو سنڌي — $f',
                    style: TextStyle(fontFamily: f, fontFamilyFallback: _fonts),
                  ),
                  selected: _font == f,
                  onSelected: (_) => setState(() => _font = f),
                ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'For Sindhi text, choose Noto Naskh Arabic — Sindhi characters display correctly with this fallback.',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _headline,
            textDirection: TextDirection.rtl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Headline / سرخی'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _body,
            textDirection: TextDirection.rtl,
            maxLines: 5,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'News / خبر'),
          ),
          Row(
            children: [
              const Text('Show date'),
              Switch(
                value: _showDate,
                onChanged: (v) => setState(() => _showDate = v),
              ),
              const Text('Border'),
              Switch(
                value: _border,
                onChanged: (v) => setState(() => _border = v),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Center(child: _cutting()),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _share,
            icon: const Icon(Icons.share),
            label: Text(_busy ? 'Creating cutting…' : 'Share Cutting Image'),
          ),
        ],
      ),
    );
  }
}

/// Masthead Maker: newspaper logo/peshani designer — styles, font,
/// outline/shadow, globe/shape badge, logo image import,
/// tagline/date/edition/issue/price, save + apply to project page.
class MastheadMakerScreen extends StatefulWidget {
  const MastheadMakerScreen({super.key, required this.project});
  final NewspaperProject project;
  @override
  State<MastheadMakerScreen> createState() => _MastheadMakerScreenState();
}

class _MastheadMakerScreenState extends State<MastheadMakerScreen> {
  final _key = GlobalKey();
  final _name = TextEditingController(text: 'روزنامہ نگراں');
  final _tagline = TextEditingController(text: 'عوام کی آواز');
  final _edition = TextEditingController();
  final _date = TextEditingController();
  final _issue = TextEditingController();
  final _price = TextEditingController();
  final _website = TextEditingController(text: 'nigraantv.xyz');
  int _style = 0;
  String _font = 'Noto Nastaliq Urdu';
  double _fontSize = 44;
  double _outline = 0;
  double _shadow = 0;
  String _shape = 'globe'; // none | globe | star | circle | square
  String? _logoPath;
  bool _busy = false;

  static const _fonts = ['Noto Nastaliq Urdu', 'Gulzar', 'Noto Naskh Arabic'];
  static const _styles = [
    ('Classic', Colors.white, Colors.black),
    ('Black Bar', Colors.black, Colors.white),
    ('Green', Color(0xFF0B5136), Colors.white),
    ('Red', Color(0xFFB71C1C), Colors.white),
    ('Blue', Color(0xFF0D47A1), Colors.white),
    ('Gold on Black', Colors.black, Color(0xFFFFC107)),
    ('Outline', Colors.white, Colors.white),
    ('Shadow 3D', Colors.white, Colors.black),
  ];
  static const _shapes = [
    ('none', 'None'),
    ('globe', 'Globe'),
    ('star', 'Star'),
    ('circle', 'Circle'),
    ('square', 'Square'),
  ];

  @override
  void initState() {
    super.initState();
    final p = widget.project;
    _name.text = p.newspaperName;
    _tagline.text = p.tagline;
    _edition.text = p.edition;
    _date.text = p.date;
    _issue.text = p.issueNumber;
    _price.text = p.price;
    _website.text = p.website;
    // Saved design page ke masthead element se wapas load karein.
    for (final page in p.pages) {
      for (final e in page.elements) {
        if (e.type == 'masthead') {
          _font = _fonts.contains(e.fontFamily)
              ? e.fontFamily
              : 'Noto Nastaliq Urdu';
          _outline = (e.extra['strokeWidth'] as num?)?.toDouble() ?? 0;
          _shadow = (e.extra['shadowBlur'] as num?)?.toDouble() ?? 0;
          _shape = e.extra['mastheadShape']?.toString() ?? 'globe';
          _logoPath = e.extra['logoPath']?.toString();
          final idx = _styles.indexWhere(
            (s) => s.$1 == e.extra['mastheadStyle'],
          );
          if (idx >= 0) _style = idx;
          return;
        }
      }
    }
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _tagline,
      _edition,
      _date,
      _issue,
      _price,
      _website,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _pickStyle(int i) {
    setState(() {
      _style = i;
      // Outline / Shadow presets apni setting khud laga dete hain.
      if (_styles[i].$1 == 'Outline') {
        _outline = 2;
        _shadow = 0;
      } else if (_styles[i].$1 == 'Shadow 3D') {
        _outline = 0;
        _shadow = 6;
      }
    });
  }

  Future<void> _importLogo() async {
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/masthead');
      if (!await dir.exists()) await dir.create(recursive: true);
      final ext = file.path.contains('.') ? file.path.split('.').last : 'png';
      final dest = File(
        '${dir.path}/logo-${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      await File(file.path).copy(dest.path);
      if (mounted) setState(() => _logoPath = dest.path);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not import logo: $e')));
      }
    }
  }

  Future<void> _save() async {
    try {
      final (_, bg, fg) = _styles[_style];
      final b = (await ProjectStorage.instance.loadBranding()).copyWith(
        newspaperName: _name.text.trim(),
        tagline: _tagline.text.trim(),
        edition: _edition.text.trim(),
        date: _date.text.trim(),
        issueNumber: _issue.text.trim(),
        price: _price.text.trim(),
        website: _website.text.trim(),
      );
      await ProjectStorage.instance.saveBranding(b);
      b.applyTo(widget.project);
      // Page 1 ke masthead element par design apply karein (na ho to banayein).
      final page = widget.project.pages.first;
      PageElement? mast;
      for (final e in page.elements) {
        if (e.type == 'masthead') {
          mast = e;
          break;
        }
      }
      mast ??= PageElement(
        id: newId('masthead'),
        type: 'masthead',
        x: page.width * 0.6,
        y: 18,
        width: page.width * 0.36,
        height: page.height * 0.085,
      );
      if (!page.elements.contains(mast)) page.elements.add(mast);
      mast
        ..text = _name.text.trim()
        ..fontFamily = _font
        ..fontSize = _fontSize * 1.6
        ..fontWeight = 800
        ..colorValue = fg.toARGB32()
        ..backgroundColorValue = bg.toARGB32();
      mast.extra.addAll({
        'banner': _tagline.text.trim(),
        'mastheadStyle': _styles[_style].$1,
        'mastheadShape': _shape,
        'strokeWidth': _outline,
        'strokeColorValue': _styles[_style].$1 == 'Outline'
            ? 0xFF000000
            : fg.toARGB32(),
        'shadowBlur': _shadow,
        'shadowDx': _shadow == 0 ? 0 : 3,
        'shadowDy': _shadow == 0 ? 0 : 3,
        'shadowColorValue': 0xFF000000,
        if (_logoPath != null) 'logoPath': _logoPath,
      });
      if (_logoPath == null) mast.extra.remove('logoPath');
      widget.project.touch();
      await ProjectStorage.instance.save(widget.project);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Masthead saved and applied to the project.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not save: $e')));
      }
    }
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    try {
      final boundary =
          _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/nigraan-masthead-${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      await _shareImage(file.path, _name.text.trim());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not share: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _shapeBadge(Color fg) {
    if (_logoPath != null && File(_logoPath!).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          File(_logoPath!),
          width: 72,
          height: 72,
          fit: BoxFit.contain,
        ),
      );
    }
    switch (_shape) {
      case 'globe':
        return CustomPaint(
          size: const Size(72, 72),
          painter: _GlobePainter(fg),
        );
      case 'star':
        return Icon(Icons.star, size: 64, color: fg);
      case 'circle':
        return Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: fg, width: 3),
          ),
          child: Icon(Icons.public, size: 36, color: fg),
        );
      case 'square':
        return Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(border: Border.all(color: fg, width: 3)),
          child: Icon(Icons.newspaper, size: 36, color: fg),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final (_, bg, fg) = _styles[_style];
    final dateLine = [
      _date.text.trim(),
      _edition.text.trim(),
      if (_issue.text.trim().isNotEmpty) 'شمارہ ${_issue.text.trim()}',
      _price.text.trim(),
      _website.text.trim(),
    ].where((s) => s.isNotEmpty).join('  •  ');
    final nameStyle = TextStyle(
      fontFamily: _font,
      fontFamilyFallback: _fonts,
      fontSize: _fontSize,
      height: 1.6,
      fontWeight: FontWeight.w800,
      color: _styles[_style].$1 == 'Outline' ? Colors.white : fg,
      shadows: [
        if (_outline > 0) ...[
          Shadow(offset: Offset(_outline, 0), color: Colors.black),
          Shadow(offset: Offset(-_outline, 0), color: Colors.black),
          Shadow(offset: Offset(0, _outline), color: Colors.black),
          Shadow(offset: Offset(0, -_outline), color: Colors.black),
        ],
        if (_shadow > 0)
          Shadow(
            offset: const Offset(3, 3),
            blurRadius: _shadow,
            color: Colors.black54,
          ),
      ],
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Masthead Maker — پیشانی')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Style', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < _styles.length; i++)
                ChoiceChip(
                  label: Text(_styles[i].$1),
                  selected: _style == i,
                  onSelected: (_) => _pickStyle(i),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Text('Font', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final f in _fonts)
                ChoiceChip(
                  label: Text(
                    'روزنامہ — $f',
                    style: TextStyle(fontFamily: f, fontFamilyFallback: _fonts),
                  ),
                  selected: _font == f,
                  onSelected: (_) => setState(() => _font = f),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Globe / Shape',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final (value, label) in _shapes)
                ChoiceChip(
                  label: Text(label),
                  selected: _shape == value,
                  onSelected: (_) => setState(() => _shape = value),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _importLogo,
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('Import logo image'),
                ),
              ),
              if (_logoPath != null) ...[
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Remove logo',
                  onPressed: () => setState(() => _logoPath = null),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          _slider(
            'Name size',
            _fontSize,
            28,
            72,
            (v) => setState(() => _fontSize = v),
          ),
          _slider(
            'Outline',
            _outline,
            0,
            4,
            (v) => setState(() => _outline = v),
          ),
          _slider('Shadow', _shadow, 0, 12, (v) => setState(() => _shadow = v)),
          const SizedBox(height: 8),
          _field(_name, 'Newspaper name', rtl: true),
          _field(_tagline, 'Tagline', rtl: true),
          Row(
            children: [
              Expanded(child: _field(_edition, 'Edition')),
              const SizedBox(width: 12),
              Expanded(child: _field(_date, 'Date')),
            ],
          ),
          Row(
            children: [
              Expanded(child: _field(_issue, 'Issue number')),
              const SizedBox(width: 12),
              Expanded(child: _field(_price, 'Price')),
            ],
          ),
          _field(_website, 'Website'),
          const SizedBox(height: 8),
          RepaintBoundary(
            key: _key,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: bg,
                border: Border.all(color: Colors.black, width: 2),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _shapeBadge(
                        _styles[_style].$1 == 'Outline' ? Colors.black : fg,
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Directionality(
                          textDirection: TextDirection.rtl,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _name.text.trim().isEmpty
                                  ? 'روزنامہ نگراں'
                                  : _name.text.trim(),
                              maxLines: 1,
                              textAlign: TextAlign.center,
                              style: nameStyle,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Directionality(
                    textDirection: TextDirection.rtl,
                    child: Text(
                      _tagline.text.trim(),
                      style: TextStyle(
                        fontFamily: _font,
                        fontFamilyFallback: _fonts,
                        fontSize: 17,
                        color: _styles[_style].$1 == 'Outline'
                            ? Colors.black
                            : fg,
                      ),
                    ),
                  ),
                  Divider(
                    color: _styles[_style].$1 == 'Outline' ? Colors.black : fg,
                    thickness: 2,
                  ),
                  Text(
                    dateLine,
                    style: TextStyle(
                      fontSize: 12,
                      color: _styles[_style].$1 == 'Outline'
                          ? Colors.black
                          : fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save),
            label: const Text('Save Masthead + Apply to Project'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _share,
            icon: const Icon(Icons.share),
            label: const Text('Share Masthead Image'),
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
  ) => Row(
    children: [
      SizedBox(width: 90, child: Text(label)),
      Expanded(
        child: Slider(value: value, min: min, max: max, onChanged: onChanged),
      ),
      Text(value.toStringAsFixed(0)),
    ],
  );

  Widget _field(TextEditingController c, String label, {bool rtl = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          textDirection: rtl ? TextDirection.rtl : null,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: label),
        ),
      );
}

/// Globe badge: circle with latitude/longitude lines, newspaper style.
class _GlobePainter extends CustomPainter {
  _GlobePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4;
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 3;
    canvas.drawCircle(center, r, paint);
    canvas.drawLine(
      Offset(center.dx - r, center.dy),
      Offset(center.dx + r, center.dy),
      paint,
    );
    for (final f in [0.45, 0.8]) {
      canvas.drawOval(
        Rect.fromCenter(center: center, width: r * 2 * f, height: r * 2),
        paint,
      );
      canvas.drawOval(
        Rect.fromCenter(center: center, width: r * 2, height: r * 2 * f),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_GlobePainter old) => old.color != color;
}
