import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
        if (_headline.text.isEmpty && e.type == 'headline' && e.text.trim().isNotEmpty) {
          _headline.text = e.text.trim();
        } else if (_body.text.isEmpty && e.type == 'text' && e.text.trim().length > 40) {
          _body.text = e.text.trim();
        }
      }
    }
    ProjectStorage.instance.loadBranding().then((b) {
      if (mounted) setState(() => _branding = b);
    }).catchError((_) {});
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
          '${dir.path}/nigraan-cutting-${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      await _shareImage(file.path,
          '${_branding.newspaperName} — ${_headline.text.trim()}');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Cutting share nahi ho saki: $e')));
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
                child: Text(_branding.newspaperName,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontFamily: _font,
                        fontFamilyFallback: _fonts,
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                        color: Colors.black)),
              ),
              Directionality(
                textDirection: TextDirection.rtl,
                child: Text(_branding.tagline,
                    style: TextStyle(
                        fontFamily: _font,
                        fontFamilyFallback: _fonts,
                        fontSize: 15,
                        color: Colors.black87)),
              ),
              if (_showDate)
                Text(
                    [_date, _branding.edition, _branding.website]
                        .where((s) => s.isNotEmpty)
                        .join('  •  '),
                    style: const TextStyle(fontSize: 12, color: Colors.black54)),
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
                      color: Colors.black)),
            ),
            if (_body.text.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Directionality(
                textDirection: TextDirection.rtl,
                child: Text(_body.text.trim(),
                    textAlign: TextAlign.justify,
                    style: TextStyle(
                        fontFamily: _font,
                        fontFamilyFallback: _fonts,
                        fontSize: 16,
                        height: 1.9,
                        color: Colors.black)),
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
          Wrap(spacing: 8, children: [
            for (final (i, label) in [
              (0, 'Masthead + Date'),
              (1, 'Sirf Khabar'),
              (2, 'Social Share'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _template == i,
                onSelected: (_) => setState(() => _template = i),
              ),
          ]),
          const SizedBox(height: 12),
          // Font preview ke saath picker (Sindhi: Naskh fallback)
          Wrap(spacing: 8, children: [
            for (final f in _fonts)
              ChoiceChip(
                label: Text('اردو سنڌي — $f',
                    style: TextStyle(fontFamily: f, fontFamilyFallback: _fonts)),
                selected: _font == f,
                onSelected: (_) => setState(() => _font = f),
              ),
          ]),
          const SizedBox(height: 4),
          const Text(
              'Sindhi text ke liye Noto Naskh Arabic chunein — Sindhi haroof isi fallback se sahi dikhte hain.',
              style: TextStyle(fontSize: 12)),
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
            decoration: const InputDecoration(labelText: 'Khabar / خبر'),
          ),
          Row(children: [
            const Text('Date dikhayein'),
            Switch(
                value: _showDate,
                onChanged: (v) => setState(() => _showDate = v)),
            const Text('Border'),
            Switch(
                value: _border, onChanged: (v) => setState(() => _border = v)),
          ]),
          const SizedBox(height: 8),
          Center(child: _cutting()),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _share,
            icon: const Icon(Icons.share),
            label: Text(_busy ? 'Cutting ban rahi hai…' : 'Cutting Image Share Karein'),
          ),
        ],
      ),
    );
  }
}

/// Masthead Maker (Video 6): peshani designs — naam/tagline/date ke saath
/// ready styles, save karke branding + current project par lagayein,
/// image share bhi.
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
  int _style = 0;
  bool _busy = false;

  static const _styles = [
    ('Classic', Colors.white, Colors.black),
    ('Black Bar', Colors.black, Colors.white),
    ('Green', Color(0xFF0B5136), Colors.white),
    ('Red', Color(0xFFB71C1C), Colors.white),
  ];

  @override
  void dispose() {
    _name.dispose();
    _tagline.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    try {
      final b = (await ProjectStorage.instance.loadBranding())
          .copyWith(newspaperName: _name.text.trim(), tagline: _tagline.text.trim());
      await ProjectStorage.instance.saveBranding(b);
      b.applyTo(widget.project);
      await ProjectStorage.instance.save(widget.project);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Masthead save ho gaya aur project par lag gaya.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Save nahi ho saka: $e')));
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
          '${dir.path}/nigraan-masthead-${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      await _shareImage(file.path, _name.text.trim());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Share nahi ho saka: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (_, bg, fg) = _styles[_style];
    final d = DateTime.now();
    final date =
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return Scaffold(
      appBar: AppBar(title: const Text('Masthead Maker — پیشانی')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(spacing: 8, children: [
            for (var i = 0; i < _styles.length; i++)
              ChoiceChip(
                label: Text(_styles[i].$1),
                selected: _style == i,
                onSelected: (_) => setState(() => _style = i),
              ),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            textDirection: TextDirection.rtl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Akhbar ka naam'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _tagline,
            textDirection: TextDirection.rtl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Tagline'),
          ),
          const SizedBox(height: 16),
          RepaintBoundary(
            key: _key,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: bg, border: Border.all(color: Colors.black, width: 2)),
              child: Column(children: [
                Directionality(
                  textDirection: TextDirection.rtl,
                  child: Text(_name.text.trim(),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontFamily: 'Noto Nastaliq Urdu',
                          fontFamilyFallback: const [
                            'Gulzar',
                            'Noto Naskh Arabic'
                          ],
                          fontSize: 44,
                          fontWeight: FontWeight.w800,
                          color: fg)),
                ),
                Directionality(
                  textDirection: TextDirection.rtl,
                  child: Text(_tagline.text.trim(),
                      style: TextStyle(
                          fontFamily: 'Noto Nastaliq Urdu',
                          fontSize: 17,
                          color: fg)),
                ),
                Divider(color: fg, thickness: 2),
                Text('$date  •  nigraantv.xyz',
                    style: TextStyle(fontSize: 12, color: fg)),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save),
            label: const Text('Masthead Save + Project Par Lagayein'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _share,
            icon: const Icon(Icons.share),
            label: const Text('Masthead Image Share Karein'),
          ),
        ],
      ),
    );
  }
}
