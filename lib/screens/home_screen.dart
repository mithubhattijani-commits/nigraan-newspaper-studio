import 'package:flutter/material.dart';

import '../models/project.dart';
import '../services/project_storage.dart';
import '../services/remote_config.dart';
import '../services/update_service.dart';
import 'ai_generator_screen.dart';
import 'cutting_maker_screen.dart';
import 'headline_designer_screen.dart';
import 'page_designer_screen.dart';
import 'page_manager_screen.dart';
import 'pdf_export_screen.dart';
import 'photo_studio_screen.dart';
import 'pro_tools_screen.dart';
import 'settings_screen.dart';
import 'templates_screen.dart';
import 'urdu_composing_screen.dart';

/// Dashboard: module tiles + recent projects. All work is offline/manual;
/// edits to the current project are autosaved on return from a module.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<NewspaperProject> _recent = [];
  NewspaperProject? _current;
  bool _loading = true;
  RemoteConfig _remote = RemoteConfig.defaults;

  @override
  void initState() {
    super.initState();
    _reload();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final cached = await RemoteConfigService.loadCached();
      if (mounted) setState(() => _remote = cached);
      final fresh = await RemoteConfigService.refresh();
      if (mounted) setState(() => _remote = fresh);
      if (mounted) await UpdateService.showIfNeeded(context);
    });
  }

  Future<void> _reload() async {
    List<NewspaperProject> list;
    try {
      list = await ProjectStorage.instance.listProjects();
    } catch (_) {
      list = [];
    }
    if (!mounted) return;
    setState(() {
      _recent = list;
      _current ??= list.isEmpty ? null : list.first;
      // Keep current in sync with the freshly loaded copy.
      if (_current != null) {
        for (final p in list) {
          if (p.id == _current!.id) _current = p;
        }
      }
      _loading = false;
    });
  }

  Future<NewspaperProject> _ensureProject() async {
    if (_current != null) return _current!;
    NewspaperProject p;
    try {
      final branding = await ProjectStorage.instance.loadBranding();
      p = branding.applyTo(NewspaperProject.create());
      await ProjectStorage.instance.save(p);
    } catch (_) {
      p = NewspaperProject.create();
    }
    if (mounted) {
      setState(() => _current = p);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Naya project bana liya gaya hai taake kaam save ho.'),
        ),
      );
    }
    return p;
  }

  Future<void> _openModule(Widget Function(NewspaperProject p) build) async {
    try {
      final p = await _ensureProject();
      if (!mounted) return;
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => build(p)));
      // Module may have mutated the project in place: persist it.
      try {
        await ProjectStorage.instance.save(p);
      } catch (_) {}
      await _reload();
    } catch (_) {
      // Navigation/storage failure must not crash the dashboard.
    }
  }

  Future<void> _newNewspaper() async {
    final controller = TextEditingController(text: 'Roznama Nigraan');
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Newspaper'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Project title'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (title == null || !mounted) return;
    NewspaperProject p;
    try {
      final branding = await ProjectStorage.instance.loadBranding();
      p = branding.applyTo(
        NewspaperProject.create(
          title: title.isEmpty ? 'Roznama Nigraan' : title,
        ),
      );
      await ProjectStorage.instance.save(p);
    } catch (_) {
      p = NewspaperProject.create(
        title: title.isEmpty ? 'Roznama Nigraan' : title,
      );
    }
    if (!mounted) return;
    setState(() => _current = p);
    await _openModule((proj) => PageManagerScreen(project: proj));
  }

  Future<void> _openProjects() async {
    try {
      await _openProjectsInner();
    } catch (_) {}
  }

  Future<void> _openProjectsInner() async {
    final picked = await Navigator.of(context).push<NewspaperProject>(
      MaterialPageRoute(builder: (_) => const MyProjectsScreen()),
    );
    if (picked != null && mounted) {
      setState(() => _current = picked);
      await _openModule((p) => PageManagerScreen(project: p));
    } else {
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Asaan workflow (TOOLS-RESEARCH.md): template -> khabar paste ->
    // photo -> auto layout/design -> PDF. Sirf zaroori tools.
    final tiles = <(IconData, String, String, VoidCallback)>[
      (
        Icons.view_quilt,
        '1. Template Chunein',
        'Front page / ready layouts',
        () => _openModule((p) => TemplatesScreen(project: p)),
      ),
      (
        Icons.auto_awesome,
        '2. Khabar Paste',
        'Khabar paste, auto layout',
        () => _openModule((p) => AiGeneratorScreen(project: p)),
      ),
      (
        Icons.translate,
        'Urdu Composing',
        'Nastaliq / Naskh likhai',
        () => _openModule((p) => UrduComposingScreen(project: p)),
      ),
      (
        Icons.photo_library,
        '3. Photo Lagayein',
        'Crop, enhance, caption',
        () => _openModule((p) => PhotoStudioScreen(project: p)),
      ),
      (
        Icons.dashboard_customize,
        '4. Auto Layout / Design',
        'Columns, boxes, design badlein',
        () => _openModule((p) => PageDesignerScreen(project: p)),
      ),
      (
        Icons.title,
        'Headline Style',
        'Font, outline, shadow presets',
        () => _openModule((p) => HeadlineDesignerScreen(project: p)),
      ),
      (
        Icons.content_cut,
        'Newspaper Cutting',
        'Khabar ki cutting image share',
        () => _openModule((p) => CuttingMakerScreen(project: p)),
      ),
      (
        Icons.newspaper,
        'Masthead Maker',
        'Peshani / logo design',
        () => _openModule((p) => MastheadMakerScreen(project: p)),
      ),
      (
        Icons.handyman_outlined,
        'Pro Tools',
        'Photo Desk, AI models, Urdu tools, translate',
        () => _openModule((p) => ProToolsScreen(project: p)),
      ),
      (
        Icons.picture_as_pdf,
        '5. PDF Banayein',
        'A3/A4 PDF, share / print',
        () => _openModule((p) => PdfExportScreen(project: p)),
      ),
      (Icons.add_circle, 'New Newspaper', 'Naya akhbar banao', _newNewspaper),
      (Icons.folder_open, 'Open', 'Purana project kholo', _openProjects),
      (Icons.newspaper, 'My Projects', 'Sab projects', _openProjects),
      (
        Icons.settings,
        'Settings',
        'Branding / masthead',
        () async {
          try {
            await Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SettingsScreen(project: _current),
              ),
            );
          } catch (_) {}
          await _reload();
        },
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Nigraan Newspaper Studio'),
        actions: [
          IconButton(
            icon: const Icon(Icons.system_update),
            tooltip: 'Check for updates',
            onPressed: () => UpdateService.showIfNeeded(context, manual: true),
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Settings',
            onPressed: tiles.last.$4,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Directionality(
                          textDirection: TextDirection.rtl,
                          child: Text(
                            _remote.brand('newspaperName', 'روزنامہ نگراں'),
                            style: TextStyle(
                              fontSize: 36,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Directionality(
                          textDirection: TextDirection.rtl,
                          child: Text(
                            _remote.brand('tagline', 'عوام کی آواز'),
                            style: TextStyle(fontSize: 16),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _current == null
                              ? 'Abhi koi project nahi — New Newspaper se shuru karein.'
                              : 'Current: ${_current!.title} • '
                                    '${_current!.pages.length} page(s) • ${_current!.date}',
                        ),
                      ],
                    ),
                  ),
                ),
                if (_remote.announcement.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Card(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    child: ListTile(
                      leading: const Icon(Icons.campaign),
                      title: Text(_remote.announcement),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.92,
                  children: [
                    for (final t in tiles)
                      Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: t.$4,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  t.$1,
                                  size: 32,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  t.$2,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  t.$3,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Recent Projects',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    TextButton(
                      onPressed: _openProjects,
                      child: const Text('Sab dekho'),
                    ),
                  ],
                ),
                if (_recent.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('Koi project save nahi hai.'),
                  )
                else
                  for (final p in _recent.take(5))
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.newspaper),
                        title: Text(p.title),
                        subtitle: Text(
                          '${p.pages.length} page(s) • ${p.date} • updated '
                          '${p.updatedAt.day}-${p.updatedAt.month}-${p.updatedAt.year}',
                        ),
                        trailing: p.id == _current?.id
                            ? const Chip(label: Text('Current'))
                            : null,
                        onTap: () async {
                          setState(() => _current = p);
                          try {
                            await _openModule(
                              (proj) => PageManagerScreen(project: proj),
                            );
                          } catch (_) {}
                        },
                      ),
                    ),
              ],
            ),
    );
  }
}

/// Full project list: open / rename / duplicate / delete (all real, local).
class MyProjectsScreen extends StatefulWidget {
  const MyProjectsScreen({super.key});

  @override
  State<MyProjectsScreen> createState() => _MyProjectsScreenState();
}

class _MyProjectsScreenState extends State<MyProjectsScreen> {
  List<NewspaperProject> _projects = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    List<NewspaperProject> list;
    try {
      list = await ProjectStorage.instance.listProjects();
    } catch (_) {
      list = [];
    }
    if (!mounted) return;
    setState(() {
      _projects = list;
      _loading = false;
    });
  }

  Future<void> _rename(NewspaperProject p) async {
    final controller = TextEditingController(text: p.title);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty || !mounted) return;
    p.title = title;
    try {
      await ProjectStorage.instance.save(p);
    } catch (_) {}
    await _reload();
  }

  Future<void> _delete(NewspaperProject p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete project?'),
        content: Text('"${p.title}" hamesha ke liye delete ho jayega.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ProjectStorage.instance.delete(p.id);
    } catch (_) {}
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My Projects')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _projects.isEmpty
          ? const Center(child: Text('Koi project save nahi hai.'))
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: _projects.length,
              itemBuilder: (_, i) {
                final p = _projects[i];
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.newspaper),
                    title: Text(p.title),
                    subtitle: Text(
                      '${p.pages.length} page(s) • ${p.date} • ${p.newspaperName}',
                    ),
                    onTap: () => Navigator.pop(context, p),
                    trailing: PopupMenuButton<String>(
                      onSelected: (v) async {
                        switch (v) {
                          case 'rename':
                            await _rename(p);
                          case 'duplicate':
                            try {
                              await ProjectStorage.instance.duplicate(p);
                            } catch (_) {}
                            await _reload();
                          case 'delete':
                            await _delete(p);
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'rename', child: Text('Rename')),
                        PopupMenuItem(
                          value: 'duplicate',
                          child: Text('Duplicate'),
                        ),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
