import 'package:flutter/material.dart';

import '../models/branding_settings.dart';
import '../models/project.dart';
import '../services/project_storage.dart';

/// Branding / masthead settings. Persisted in SharedPreferences and applied
/// to new projects; "Apply to current project" also stamps the open project.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.project});

  final NewspaperProject? project;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _c = <String, TextEditingController>{};
  bool _loading = true;
  bool _saving = false;

  static const _fields = <(String, String, String, bool)>[
    // key, label, hint, rtl
    ('newspaperName', 'Akhbar ka naam (Urdu)', 'روزنامہ نگراں', true),
    ('newspaperNameEn', 'Newspaper name (English)', 'Roznama Nigraan', false),
    ('tagline', 'Tagline', 'عوام کی آواز', true),
    ('publisher', 'Publisher', 'Nigraan TV', false),
    ('editor', 'Editor', 'Editor ka naam', false),
    ('contact', 'Contact', 'Phone / WhatsApp', false),
    ('website', 'Website', 'nigraantv.xyz', false),
    ('edition', 'Edition', 'Masalan: Lahore / Karachi', false),
    ('date', 'Date (YYYY-MM-DD, khali = aaj)', '2026-12-03', false),
    ('issueNumber', 'Issue / Shumara number', 'Masalan: 123', false),
    ('price', 'Price / Qeemat', 'Masalan: Rs 30', false),
  ];

  @override
  void initState() {
    super.initState();
    for (final f in _fields) {
      _c[f.$1] = TextEditingController();
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final b = await ProjectStorage.instance.loadBranding();
      if (!mounted) return;
      b.toMap().forEach((k, v) => _c[k]?.text = v);
    } catch (_) {
      // Defaults remain in the fields.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  BrandingSettings _read() => BrandingSettings.fromMap({
    for (final e in _c.entries) e.key: e.value.text.trim(),
  });

  Future<void> _save({bool applyToProject = false}) async {
    setState(() => _saving = true);
    try {
      final b = _read();
      await ProjectStorage.instance.saveBranding(b);
      if (applyToProject && widget.project != null) {
        b.applyTo(widget.project!);
        await ProjectStorage.instance.save(widget.project!);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Save nahi ho saka: $e')));
      }
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          applyToProject && widget.project != null
              ? 'Branding save ho gayi aur current project par lag gayi.'
              : 'Branding save ho gayi. Naye projects par lage gi.',
        ),
      ),
    );
  }

  Future<void> _reset() async {
    BrandingSettings.defaults.toMap().forEach((k, v) => _c[k]?.text = v);
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final b = _loading ? BrandingSettings.defaults : _read();
    return Scaffold(
      appBar: AppBar(title: const Text('Settings / Branding')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Live masthead preview
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Directionality(
                          textDirection: TextDirection.rtl,
                          child: Text(
                            b.newspaperName,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Directionality(
                          textDirection: TextDirection.rtl,
                          child: Text(
                            b.tagline,
                            style: TextStyle(
                              fontSize: 16,
                              color: Theme.of(context).colorScheme.secondary,
                            ),
                          ),
                        ),
                        const Divider(thickness: 2),
                        Text(
                          [
                            b.publisher,
                            b.edition,
                            b.date,
                            b.issueNumber,
                            b.price,
                          ].where((s) => s.isNotEmpty).join('  •  '),
                          textAlign: TextAlign.center,
                        ),
                        if (b.website.isNotEmpty) Text(b.website),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                for (final f in _fields) ...[
                  TextField(
                    controller: _c[f.$1],
                    textDirection: f.$4 ? TextDirection.rtl : TextDirection.ltr,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: f.$2,
                      hintText: f.$3,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                FilledButton.icon(
                  onPressed: _saving ? null : () => _save(),
                  icon: const Icon(Icons.save),
                  label: const Text('Save Branding'),
                ),
                if (widget.project != null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _saving
                        ? null
                        : () => _save(applyToProject: true),
                    icon: const Icon(Icons.newspaper),
                    label: const Text('Save + Current Project Par Lagao'),
                  ),
                ],
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _saving ? null : _reset,
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Default (Roznama Nigraan) par wapas'),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Note: Yeh settings sirf is phone par save hoti hain '
                  '(offline). Koi account ya AI key app mein nahi hai.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
    );
  }
}
