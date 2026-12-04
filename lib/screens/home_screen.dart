import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/project.dart';
import '../services/project_storage.dart';
import '../services/remote_config.dart';
import '../services/unity_ads_service.dart';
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

/// Magic Box arrangement: red header with app name + globe language
/// toggle, announcement, current-project card, "Tools" heading and a
/// 2-column grid of large white rounded cards (red icon above, name
/// below), recent projects list, banner above fixed bottom tabs
/// (Home / Create / Projects / Export). Every Newspaper feature is
/// reachable; none was removed.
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
  int _tab = 0;
  int? _suggestedStep = 1;
  final Set<int> _doneSteps = {};

  static const _red = Color(0xFFEF0017);
  static const _blue = Color(0xFF3D5AFE);

  @override
  void initState() {
    super.initState();
    _reload();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      UnityAdsService.showAppOpenInterstitial();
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr('project_created'))));
    }
    return p;
  }

  Future<void> _openModule(Widget Function(NewspaperProject p) build) async {
    try {
      final p = await _ensureProject();
      if (!mounted) return;
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => build(p)));
      try {
        await ProjectStorage.instance.save(p);
      } catch (_) {}
      await _reload();
    } catch (_) {}
  }

  Future<void> _openStep(
    int step,
    Widget Function(NewspaperProject p) build,
  ) async {
    await _openModule(build);
    if (!mounted) return;
    setState(() {
      _doneSteps.add(step);
      _suggestedStep = step >= 3 ? null : step + 1;
    });
  }

  Future<void> _openSettings() async {
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => SettingsScreen(project: _current)),
      );
    } catch (_) {}
    await _reload();
  }

  Future<void> _newNewspaper() async {
    final controller = TextEditingController(text: 'Roznama Nigraan');
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('new_newspaper')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: ctx.tr('project_title')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(ctx.tr('create')),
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

  Future<void> _deleteProject(NewspaperProject p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('delete_project')),
        content: Text('"${p.title}" ${ctx.tr('delete_project_confirm')}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('delete')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ProjectStorage.instance.delete(p.id);
    } catch (_) {}
    if (_current?.id == p.id) _current = null;
    await _reload();
  }

  Future<void> _openProjects() async {
    try {
      final picked = await Navigator.of(context).push<NewspaperProject>(
        MaterialPageRoute(builder: (_) => const MyProjectsScreen()),
      );
      if (picked != null && mounted) {
        setState(() => _current = picked);
        await _openModule((p) => PageManagerScreen(project: p));
      } else {
        await _reload();
      }
    } catch (_) {}
  }

  List<(IconData, String, String, VoidCallback)> get _tools => [
    (
      Icons.auto_awesome,
      'write_news',
      'write_news_desc',
      () => _openStep(1, (p) => AiGeneratorScreen(project: p)),
    ),
    (
      Icons.translate,
      'urdu_composing',
      'urdu_composing_desc',
      () => _openStep(1, (p) => UrduComposingScreen(project: p)),
    ),
    (
      Icons.photo_library,
      'add_photo',
      'add_photo_desc',
      () => _openStep(2, (p) => PhotoStudioScreen(project: p)),
    ),
    (
      Icons.dashboard_customize,
      'page_designer',
      'page_designer_desc',
      () => _openStep(3, (p) => PageDesignerScreen(project: p)),
    ),
    (
      Icons.view_quilt,
      'templates',
      'templates_desc',
      () => _openModule((p) => TemplatesScreen(project: p)),
    ),
    (
      Icons.title,
      'headline_style',
      'headline_style_desc',
      () => _openModule((p) => HeadlineDesignerScreen(project: p)),
    ),
    (
      Icons.newspaper,
      'masthead_maker',
      'masthead_maker_desc',
      () => _openModule((p) => MastheadMakerScreen(project: p)),
    ),
    (
      Icons.picture_as_pdf,
      'pdf_export',
      'pdf_export_desc',
      () => _openStep(3, (p) => PdfExportScreen(project: p)),
    ),
    (
      Icons.content_cut,
      'newspaper_cutting',
      'newspaper_cutting_desc',
      () => _openModule((p) => CuttingMakerScreen(project: p)),
    ),
    (
      Icons.handyman_outlined,
      'pro_tools',
      'pro_tools_desc',
      () => _openModule((p) => ProToolsScreen(project: p)),
    ),
    (Icons.folder_open, 'my_projects', 'my_projects_desc', _openProjects),
    (Icons.settings, 'settings', 'settings_desc', _openSettings),
  ];

  Widget _toolsGrid(List<(IconData, String, String, VoidCallback)> tools) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 1.35,
      ),
      itemCount: tools.length,
      itemBuilder: (context, i) {
        final tool = tools[i];
        return Card(
          color: Colors.white,
          child: InkWell(
            onTap: tool.$4,
            borderRadius: BorderRadius.circular(14),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(tool.$1, size: 34, color: _red),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    context.tr(tool.$2),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    context.tr(tool.$3),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFF444444),
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _recentList({int limit = 5}) {
    if (_recent.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(context.tr('no_saved_projects')),
      );
    }
    return Column(
      children: [
        for (final p in _recent.take(limit)) ...[
          Card(
            child: ListTile(
              leading: const Icon(Icons.newspaper, color: _red),
              title: Text(
                p.title,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                '${p.pages.length} page(s) • ${p.date} • '
                '${p.updatedAt.day}-${p.updatedAt.month}-${p.updatedAt.year}',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (p.id == _current?.id)
                    Chip(
                      label: Text(context.tr('current')),
                      visualDensity: VisualDensity.compact,
                    ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    color: Theme.of(context).colorScheme.error,
                    tooltip: context.tr('delete_project'),
                    onPressed: () => _deleteProject(p),
                  ),
                ],
              ),
              onTap: () async {
                setState(() => _current = p);
                await _openModule((proj) => PageManagerScreen(project: proj));
              },
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _homeTab() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_remote.announcement.isNotEmpty)
            Container(
              color: _blue,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                _remote.announcement,
                style: const TextStyle(color: Colors.white),
                textAlign: TextAlign.center,
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _stepCard(
                  step: 1,
                  icon: Icons.auto_awesome,
                  titleKey: 'step1_title',
                  subtitleKey: 'step1_subtitle',
                  onTap: () =>
                      _openStep(1, (p) => AiGeneratorScreen(project: p)),
                  smallKey: 'step1_small',
                  onSmallTap: () =>
                      _openStep(1, (p) => UrduComposingScreen(project: p)),
                ),
                const SizedBox(height: 12),
                _stepCard(
                  step: 2,
                  icon: Icons.photo_library,
                  titleKey: 'step2_title',
                  subtitleKey: 'step2_subtitle',
                  onTap: () =>
                      _openStep(2, (p) => PhotoStudioScreen(project: p)),
                ),
                const SizedBox(height: 12),
                _stepCard(
                  step: 3,
                  icon: Icons.dashboard_customize,
                  titleKey: 'step3_title',
                  subtitleKey: 'step3_subtitle',
                  onTap: () =>
                      _openStep(3, (p) => PageDesignerScreen(project: p)),
                  smallKey: 'step3_small',
                  onSmallTap: () =>
                      _openStep(3, (p) => PdfExportScreen(project: p)),
                ),
                const SizedBox(height: 16),
                _toolsGrid(_tools),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      context.tr('recent_projects'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    TextButton(
                      onPressed: _openProjects,
                      child: Text(context.tr('see_all')),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _recentList(),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: () =>
                      UpdateService.showIfNeeded(context, manual: true),
                  child: Text(context.tr('check_updates')),
                ),
                const Text(
                  'Nigraan TV  •  Newspaper Studio',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepCard({
    required int step,
    required IconData icon,
    required String titleKey,
    required String subtitleKey,
    required VoidCallback onTap,
    String? smallKey,
    VoidCallback? onSmallTap,
  }) {
    final suggested = _suggestedStep == step;
    final done = _doneSteps.contains(step);
    return Card(
      color: suggested ? _red : Colors.white,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    done ? Icons.check_circle : icon,
                    size: 34,
                    color: suggested ? Colors.white : _red,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${context.tr('step')} $step'
                          '${suggested ? ' • ${context.tr('next_step')}' : ''}',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: suggested ? Colors.amber : _blue,
                          ),
                        ),
                        Text(
                          context.tr(titleKey),
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: suggested ? Colors.white : Colors.black,
                          ),
                        ),
                        Text(
                          context.tr(subtitleKey),
                          style: TextStyle(
                            color: suggested
                                ? Colors.white70
                                : const Color(0xFF444444),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right,
                    color: suggested ? Colors.white : Colors.grey,
                  ),
                ],
              ),
              if (smallKey != null && onSmallTap != null) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: onSmallTap,
                  child: Text(context.tr(smallKey)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _createTab() {
    final suggestion = switch (_suggestedStep) {
      1 => context.tr('suggestion_start'),
      2 => context.tr('suggestion2'),
      3 => context.tr('suggestion3'),
      _ => context.tr('suggestion_done'),
    };
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          context.tr('create_newspaper'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          context.tr('create_hint'),
          style: const TextStyle(color: Colors.grey),
        ),
        const SizedBox(height: 16),
        _stepCard(
          step: 1,
          icon: Icons.auto_awesome,
          titleKey: 'step1_title',
          subtitleKey: 'step1_subtitle',
          onTap: () => _openStep(1, (p) => AiGeneratorScreen(project: p)),
          smallKey: 'step1_small',
          onSmallTap: () =>
              _openStep(1, (p) => UrduComposingScreen(project: p)),
        ),
        const SizedBox(height: 12),
        _stepCard(
          step: 2,
          icon: Icons.photo_library,
          titleKey: 'step2_title',
          subtitleKey: 'step2_subtitle',
          onTap: () => _openStep(2, (p) => PhotoStudioScreen(project: p)),
        ),
        const SizedBox(height: 12),
        _stepCard(
          step: 3,
          icon: Icons.dashboard_customize,
          titleKey: 'step3_title',
          subtitleKey: 'step3_subtitle',
          onTap: () => _openStep(3, (p) => PageDesignerScreen(project: p)),
          smallKey: 'step3_small',
          onSmallTap: () => _openStep(3, (p) => PdfExportScreen(project: p)),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            const Icon(Icons.lightbulb_outline, color: Colors.amber),
            const SizedBox(width: 8),
            Expanded(child: Text(suggestion)),
          ],
        ),
      ],
    );
  }

  Widget _projectsTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          context.tr('projects'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          context.tr('projects_hint'),
          style: const TextStyle(color: Colors.grey),
        ),
        const SizedBox(height: 16),
        _toolsGrid([
          (
            Icons.add_circle,
            'new_newspaper',
            'new_newspaper_desc',
            _newNewspaper,
          ),
          (Icons.folder_open, 'my_projects', 'my_projects_desc', _openProjects),
          (
            Icons.library_books,
            'page_manager',
            'page_manager_desc',
            () => _openModule((p) => PageManagerScreen(project: p)),
          ),
          (Icons.settings, 'settings', 'settings_desc', _openSettings),
        ]),
        const SizedBox(height: 20),
        Text(
          context.tr('recent_projects'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        _recentList(limit: 20),
      ],
    );
  }

  Widget _exportTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          context.tr('export_title'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          context.tr('export_hint'),
          style: const TextStyle(color: Colors.grey),
        ),
        const SizedBox(height: 16),
        _toolsGrid([
          (
            Icons.picture_as_pdf,
            'pdf_export',
            'pdf_export_desc',
            () => _openStep(3, (p) => PdfExportScreen(project: p)),
          ),
          (
            Icons.content_cut,
            'newspaper_cutting',
            'newspaper_cutting_desc',
            () => _openModule((p) => CuttingMakerScreen(project: p)),
          ),
          (
            Icons.library_books,
            'page_manager',
            'page_manager_desc',
            () => _openModule((p) => PageManagerScreen(project: p)),
          ),
          (
            Icons.handyman_outlined,
            'pro_tools',
            'pro_tools_desc',
            () => _openModule((p) => ProToolsScreen(project: p)),
          ),
        ]),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('app_name')),
        actions: [
          IconButton(
            icon: const Icon(Icons.language),
            tooltip: 'English / اردو',
            onPressed: AppLanguage.toggle,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : IndexedStack(
              index: _tab,
              children: [
                _homeTab(),
                _createTab(),
                _projectsTab(),
                _exportTab(),
              ],
            ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const UnityBannerAdWidget(),
          BottomNavigationBar(
            currentIndex: _tab,
            onTap: (i) => setState(() => _tab = i),
            items: [
              BottomNavigationBarItem(
                icon: const Icon(Icons.home),
                label: context.tr('home'),
              ),
              BottomNavigationBarItem(
                icon: const Icon(Icons.add_circle),
                label: context.tr('create'),
              ),
              BottomNavigationBarItem(
                icon: const Icon(Icons.folder_open),
                label: context.tr('projects'),
              ),
              BottomNavigationBarItem(
                icon: const Icon(Icons.picture_as_pdf),
                label: context.tr('export'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Full project list: open / rename / duplicate / delete.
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
        title: Text(ctx.tr('rename')),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(ctx.tr('save')),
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
        title: Text(ctx.tr('delete_project')),
        content: Text('"${p.title}" ${ctx.tr('delete_project_confirm')}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('delete')),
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
      appBar: AppBar(title: Text(context.tr('my_projects'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _projects.isEmpty
          ? Center(child: Text(context.tr('no_saved_projects')))
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: _projects.length,
              itemBuilder: (_, i) {
                final p = _projects[i];
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.newspaper, color: _red),
                    title: Text(p.title),
                    subtitle: Text(
                      '${p.pages.length} page(s) • ${p.date} • ${p.newspaperName}',
                    ),
                    onTap: () => Navigator.pop(context, p),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.delete_outline),
                          color: Theme.of(context).colorScheme.error,
                          tooltip: context.tr('delete_project'),
                          onPressed: () => _delete(p),
                        ),
                        PopupMenuButton<String>(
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
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'rename',
                              child: Text(context.tr('rename')),
                            ),
                            PopupMenuItem(
                              value: 'duplicate',
                              child: Text(context.tr('duplicate')),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(context.tr('delete')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

const _red = Color(0xFFEF0017);
