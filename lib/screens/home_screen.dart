import 'package:flutter/material.dart';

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

/// Home asaan rakha hai: upar sirf 3 bare numbered steps samne hain
/// (1 Khabar, 2 Photo, 3 Page/PDF). Baqi saare purane options
/// 'Mazeed Tools' section mein peeche hain — koi option delete nahi.
/// Recent projects aur storage format bilkul waisa hi hai jaisa pehle tha;
/// module se wapas aane par project autosave ho jata hai.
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

  /// Guided flow ki simple state: konsa step agla suggest karna hai
  /// (1..3), ya null jab teeno step ho jayein.
  int? _suggestedStep = 1;
  final Set<int> _doneSteps = {};

  @override
  void initState() {
    super.initState();
    _reload();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // App-open interstitial (capped, fail-soft; placeholder IDs
      // par kuch nahi hota).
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

  /// Step kholo; wapas aane par woh step 'ho gaya' mark karo aur
  /// agla step highlight/suggest karo.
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

  Future<void> _deleteProject(NewspaperProject p) async {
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
    if (_current?.id == p.id) _current = null;
    await _reload();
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

  String get _suggestionText {
    switch (_suggestedStep) {
      case 1:
        return _doneSteps.isEmpty
            ? 'Shuru karein: Step 1 dabayein aur khabar likhein / paste karein.'
            : 'Agla step: 1. Khabar likhein / paste karein.';
      case 2:
        return 'Agla step: 2. Photo lagayein. '
            'Photo na ho to seedha Step 3 par jayein.';
      case 3:
        return 'Agla step: 3. Page banayein / PDF.';
      default:
        return 'Teeno step ho gaye. PDF dobara banana ho to Step 3 '
            'ya Mazeed Tools mein PDF Banayein dabayein.';
    }
  }

  // Jaani Studio style: dark green + gold, bare rounded cards,
  // saaf spacing, bare tap targets.
  static const _green = Color(0xFF0B5136);
  static const _greenDeep = Color(0xFF06301F);
  static const _gold = Color(0xFFC9A227);

  Widget _sectionHeader(String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 5,
              height: 24,
              decoration: BoxDecoration(
                color: _gold,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 15),
          child: Text(
            subtitle,
            style: TextStyle(
              fontSize: 14,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  /// Ek bara numbered step card. Suggested step dark green + gold
  /// highlight mein hai taake agla kaam foran nazar aye.
  /// [smallLabel] ho to card ke andar ek chhota doosra rasta bhi hai.
  Widget _stepCard({
    required int step,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    String? smallLabel,
    IconData? smallIcon,
    VoidCallback? onSmallTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final suggested = _suggestedStep == step;
    final done = _doneSteps.contains(step);
    final fg = suggested ? Colors.white : scheme.onSurface;
    final fgSoft = suggested
        ? Colors.white.withValues(alpha: 0.85)
        : scheme.onSurfaceVariant;
    return Material(
      color: suggested ? _green : scheme.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: suggested ? _gold : scheme.outlineVariant,
              width: suggested ? 2 : 1,
            ),
          ),
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      color: suggested ? _gold : _green.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Icon(
                      done ? Icons.check_circle : icon,
                      size: 30,
                      color: suggested ? _greenDeep : _green,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: suggested
                                    ? _gold
                                    : _green.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                done ? 'Step $step ✓' : 'Step $step',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: suggested ? _greenDeep : _green,
                                ),
                              ),
                            ),
                            if (suggested) ...[
                              const SizedBox(width: 8),
                              Text(
                                'Agla step',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: _gold,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: fg,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(fontSize: 14, color: fgSoft),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 28, color: fgSoft),
                ],
              ),
              if (smallLabel != null && onSmallTap != null) ...[
                const SizedBox(height: 14),
                FilledButton.tonalIcon(
                  onPressed: onSmallTap,
                  icon: Icon(smallIcon ?? Icons.arrow_forward, size: 20),
                  label: Text(
                    smallLabel,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: suggested
                        ? Colors.white.withValues(alpha: 0.16)
                        : _gold.withValues(alpha: 0.18),
                    foregroundColor: suggested ? Colors.white : _greenDeep,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Mazeed Tools ka ek group card: related options ek hi card mein
  /// bare tap-target rows ki surat mein (kam cards, saaf layout).
  Widget _toolGroup(
    String title,
    List<(IconData, String, String, VoidCallback)> items,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: _green,
              ),
            ),
          ),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 76,
                endIndent: 18,
                color: scheme.outlineVariant.withValues(alpha: 0.6),
              ),
            InkWell(
              borderRadius: BorderRadius.vertical(
                bottom: i == items.length - 1
                    ? const Radius.circular(22)
                    : Radius.zero,
              ),
              onTap: items[i].$4,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: _green.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(items[i].$1, size: 24, color: _green),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            items[i].$2,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            items[i].$3,
                            style: TextStyle(
                              fontSize: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Mazeed Tools: baqi saare purane options groups mein merge hain.
    // Koi option delete nahi — har route yahan se reachable hai.
    // ('Open' aur 'My Projects' ek hi screen thi, ek row mein merge.)
    final toolGroups =
        <(String, List<(IconData, String, String, VoidCallback)>)>[
          (
            'Design',
            [
              (
                Icons.view_quilt,
                'Templates',
                'Front page / ready layouts',
                () => _openModule((p) => TemplatesScreen(project: p)),
              ),
              (
                Icons.title,
                'Headline Style',
                'Font, outline, shadow presets',
                () => _openModule((p) => HeadlineDesignerScreen(project: p)),
              ),
              (
                Icons.newspaper,
                'Masthead Maker',
                'Peshani / logo design',
                () => _openModule((p) => MastheadMakerScreen(project: p)),
              ),
              (
                Icons.dashboard_customize,
                'Auto Layout / Design',
                'Columns, boxes, design badlein',
                () => _openModule((p) => PageDesignerScreen(project: p)),
              ),
            ],
          ),
          (
            'Share / Export',
            [
              (
                Icons.picture_as_pdf,
                'PDF Banayein',
                'A3/A4 PDF, share / print',
                () => _openModule((p) => PdfExportScreen(project: p)),
              ),
              (
                Icons.content_cut,
                'Newspaper Cutting',
                'Khabar ki cutting image share',
                () => _openModule((p) => CuttingMakerScreen(project: p)),
              ),
            ],
          ),
          (
            'Projects',
            [
              (
                Icons.add_circle,
                'New Newspaper',
                'Naya akhbar banao',
                _newNewspaper,
              ),
              (
                Icons.folder_open,
                'My Projects / Open',
                'Purana project kholo, sab projects',
                _openProjects,
              ),
              (
                Icons.library_books,
                'Page Manager',
                'Pages dekhein / badlein',
                () => _openModule((p) => PageManagerScreen(project: p)),
              ),
            ],
          ),
          (
            'Advanced',
            [
              (
                Icons.handyman_outlined,
                'Pro Tools',
                'Photo Desk, AI models, Urdu tools, translate',
                () => _openModule((p) => ProToolsScreen(project: p)),
              ),
              (
                Icons.settings,
                'Settings',
                'Branding / masthead',
                _openSettings,
              ),
            ],
          ),
        ];

    final scheme = Theme.of(context).colorScheme;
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
            onPressed: _openSettings,
          ),
        ],
      ),
      // Unity banner Home ke neeche; load na ho / IDs placeholder
      // hon to zero-height (koi khali jagah nahi).
      bottomNavigationBar: const UnityBannerAdWidget(),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
              children: [
                // Hero: dark green + gold, Jaani Studio jaisa.
                Container(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [_green, _greenDeep],
                    ),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: _gold, width: 1.5),
                  ),
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
                  child: Column(
                    children: [
                      Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(
                          _remote.brand('newspaperName', 'روزنامہ نگراں'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 38,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(
                          _remote.brand('tagline', 'عوام کی آواز'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: _gold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          _current == null
                              ? 'Abhi koi project nahi — Step 1 dabayein, '
                                    'project khud ban jayega.'
                              : 'Current: ${_current!.title} • '
                                    '${_current!.pages.length} page(s) • ${_current!.date}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_remote.announcement.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(
                      color: _gold.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: _gold.withValues(alpha: 0.55)),
                    ),
                    child: ListTile(
                      leading: const Icon(Icons.campaign, color: _green),
                      title: Text(_remote.announcement),
                    ),
                  ),
                ],
                const SizedBox(height: 28),
                _sectionHeader(
                  'Akhbar banayein — sirf 3 step',
                  'Ek ek karke step dabayein. Wapas aane par agla step '
                      'khud highlight ho jayega.',
                ),
                const SizedBox(height: 14),
                _stepCard(
                  step: 1,
                  icon: Icons.auto_awesome,
                  title: 'Khabar likhein / paste karein',
                  subtitle: 'Khabar paste karein, page khud ban jayega',
                  onTap: () =>
                      _openStep(1, (p) => AiGeneratorScreen(project: p)),
                  smallLabel: 'Urdu Composing se likhein',
                  smallIcon: Icons.translate,
                  onSmallTap: () =>
                      _openStep(1, (p) => UrduComposingScreen(project: p)),
                ),
                const SizedBox(height: 14),
                _stepCard(
                  step: 2,
                  icon: Icons.photo_library,
                  title: 'Photo lagayein',
                  subtitle: 'Optional hai — crop, enhance, caption',
                  onTap: () =>
                      _openStep(2, (p) => PhotoStudioScreen(project: p)),
                ),
                const SizedBox(height: 14),
                _stepCard(
                  step: 3,
                  icon: Icons.dashboard_customize,
                  title: 'Page banayein / PDF',
                  subtitle: 'Page design dekhein / badlein, phir PDF banayein',
                  onTap: () =>
                      _openStep(3, (p) => PageDesignerScreen(project: p)),
                  smallLabel: 'Seedha PDF banayein (A3/A4)',
                  smallIcon: Icons.picture_as_pdf,
                  onSmallTap: () =>
                      _openStep(3, (p) => PdfExportScreen(project: p)),
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.lightbulb_outline, size: 20, color: _gold),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _suggestionText,
                        style: TextStyle(
                          fontSize: 14,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                _sectionHeader('Mazeed Tools', 'Baqi saare tools yahan hain.'),
                const SizedBox(height: 14),
                for (final g in toolGroups) ...[
                  _toolGroup(g.$1, g.$2),
                  const SizedBox(height: 14),
                ],
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: _sectionHeader('Recent Projects', '')),
                    TextButton(
                      onPressed: _openProjects,
                      child: const Text('Sab dekho'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (_recent.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('Koi project save nahi hai.'),
                  )
                else
                  for (final p in _recent.take(5)) ...[
                    Container(
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: scheme.outlineVariant),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        leading: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: _green.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(Icons.newspaper, color: _green),
                        ),
                        title: Text(
                          p.title,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${p.pages.length} page(s) • ${p.date} • updated '
                          '${p.updatedAt.day}-${p.updatedAt.month}-${p.updatedAt.year}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (p.id == _current?.id)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: _gold,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: const Text(
                                  'Current',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: _greenDeep,
                                  ),
                                ),
                              ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline),
                              color: Theme.of(context).colorScheme.error,
                              tooltip: 'Delete project',
                              onPressed: () => _deleteProject(p),
                            ),
                          ],
                        ),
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
                    const SizedBox(height: 10),
                  ],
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
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.delete_outline),
                          color: Theme.of(context).colorScheme.error,
                          tooltip: 'Delete project',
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
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'rename',
                              child: Text('Rename'),
                            ),
                            PopupMenuItem(
                              value: 'duplicate',
                              child: Text('Duplicate'),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text('Delete'),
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
