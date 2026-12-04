import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/project.dart';
import '../services/remote_config.dart';
import '../services/user_templates.dart';
import 'page_designer_screen.dart';

/// Newspaper templates for Nigraan Newspaper Studio.
///
/// The presets follow the density of a traditional Urdu daily — masthead
/// block at the top-right, small index stories beside it, a very large
/// lead headline, tightly packed multi-column story blocks, photo boxes,
/// advertisement boxes and "baqia" (continued-on) tags — with Nigraan's
/// own names, headlines and colours.
///
/// Applying a template writes a real preset into the project: page size /
/// orientation (page width/height), column count + template name (masthead
/// element `extra`), masthead + banner text, and a dense starter element
/// layout on page 1, then opens the page designer on the result.
class TemplatesScreen extends StatefulWidget {
  const TemplatesScreen({super.key, this.project});

  final NewspaperProject? project;

  @override
  State<TemplatesScreen> createState() => _TemplatesScreenState();
}

class _Template {
  const _Template({
    required this.name,
    required this.description,
    required this.columns,
    required this.a3,
    this.preset,
    required this.landscape,
    required this.masthead,
    required this.banner,
    required this.headline,
    required this.accent,
    required this.variant,
    this.remoteElements = const [],
  });

  final String name;
  final String description;
  final int columns;

  /// Legacy size flag; [preset] wins when set.
  final bool a3;

  /// Newspaper/A-series preset for this template, if any.
  final PageSizePreset? preset;
  final bool landscape;
  final String masthead;
  final String banner;
  final String headline;
  final Color accent;

  /// 0 = classic front page, 1 = banner + wide lead,
  /// 2 = side rail (briefs/rates/ad), 3 = magazine / editorial-baqia,
  /// 4 = dense reference-style A3 front page,
  /// 5 = black masthead + black-bar lead + yellow highlights.
  final int variant;
  final List<Map<String, dynamic>> remoteElements;

  PageSizePreset get sizePreset => preset ?? (a3 ? PageSizes.a3 : PageSizes.a4);
  double get pageWidth => sizePreset.widthFor(landscape: landscape);
  double get pageHeight => sizePreset.heightFor(landscape: landscape);
  String get sizeLabel => sizePreset.label;
  String get dimensionLabel => sizePreset.dimensionLabel;

  /// Large-sheet typography (broadsheet/tabloid/berliner/A3).
  bool get isLarge => a3 || (preset != null && preset!.id != PageSizes.a4.id);
  String get orientationLabel => landscape ? 'Landscape' : 'Portrait';
  bool get isBaqia => name == 'Editorial';
}

const List<_Template> _templates = [
  _Template(
    name: 'Broadsheet Front Page',
    description:
        'Full broadsheet 381×578 mm front page: top-right masthead, '
        'huge lead headline, 8 dense columns, photos, ad box and '
        'continuation tags. All elements are editable.',
    columns: 8,
    a3: true,
    preset: PageSizes.broadsheet,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'عوام کی آواز',
    headline: 'عوامی مسائل کے حل کے لیے بڑے فیصلے کا اعلان',
    accent: Color(0xFF14532D),
    variant: 0,
  ),
  _Template(
    name: 'Tabloid Front Page',
    description:
        'Tabloid 279.4×431.8 mm page: section banner, wide lead '
        'photo/headline and 5 packed news columns.',
    columns: 5,
    a3: false,
    preset: PageSizes.tabloid,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'تازہ ترین خبر',
    headline: 'اہم پیش رفت، تمام تفصیلات سامنے آ گئیں',
    accent: Color(0xFFB71C1C),
    variant: 1,
  ),
  _Template(
    name: 'Berliner Front Page',
    description:
        'Berliner 315×470 mm page: briefs rail, 6 columns and '
        'several photo stories.',
    columns: 6,
    a3: true,
    preset: PageSizes.berliner,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'قومی ایڈیشن',
    headline: 'ملک بھر میں اہم فیصلوں پر عمل درآمد شروع',
    accent: Color(0xFF0D47A1),
    variant: 2,
  ),
  _Template(
    name: 'Front Page — Dense Urdu',
    description:
        'Reference-style A3 front page: top news strip, big top-right '
        'masthead, huge lead headline, left photo, dense columns, ad and '
        'prayer-times boxes, continuation tags. All elements are editable.',
    columns: 6,
    a3: true,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'عوام کی آواز',
    headline: 'عوامی مسائل کے حل کے لیے بڑے فیصلے کا اعلان',
    accent: Color(0xFF111111),
    variant: 4,
  ),
  _Template(
    name: 'Front Page — Black Masthead',
    description:
        'Black masthead top-right, huge black-bar lead headline, outline '
        'Nastaliq headline, dense columns, yellow highlight boxes and '
        'photos. Original Nigraan branding, all editable.',
    columns: 6,
    a3: true,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'عوام کی آواز',
    headline: 'عوام کے مسائل کا حل ہماری اولین ترجیح ہے',
    accent: Color(0xFF000000),
    variant: 5,
  ),
  _Template(
    name: 'Traditional Urdu',
    description:
        'Classic Urdu front page: top-right masthead, huge lead headline, '
        '6 dense columns, photos, ad box and continuation tags.',
    columns: 6,
    a3: true,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'عوام کی آواز',
    headline: 'شہر کی ترقی کے لیے بڑے منصوبے کا اعلان',
    accent: Color(0xFF14532D),
    variant: 0,
  ),
  _Template(
    name: 'Modern National',
    description:
        'National daily with section banner, wide lead photo and '
        '6 packed news columns.',
    columns: 6,
    a3: true,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'قومی ایڈیشن',
    headline: 'ملک بھر میں اہم فیصلوں پر عمل درآمد شروع',
    accent: Color(0xFF0D47A1),
    variant: 1,
  ),
  _Template(
    name: 'Breaking News',
    description:
        'Urgent red banner, oversized headline, dense updates, '
        'photo and continuation strip.',
    columns: 5,
    a3: true,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'تازہ ترین خبر',
    headline: 'اہم پیش رفت، تمام تفصیلات سامنے آ گئیں',
    accent: Color(0xFFB71C1C),
    variant: 1,
  ),
  _Template(
    name: 'International',
    description:
        'World news page with briefs rail, 6 columns and several '
        'photo stories.',
    columns: 6,
    a3: true,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'بین الاقوامی',
    headline: 'عالمی صورت حال پر اہم اجلاس طلب کر لیا گیا',
    accent: Color(0xFF37474F),
    variant: 2,
  ),
  _Template(
    name: 'Business',
    description:
        'Markets page: rates rail, ad box and 5 dense business columns.',
    columns: 5,
    a3: false,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'کاروبار',
    headline: 'بازار میں تیزی، سرمایہ کاروں کا اعتماد بحال',
    accent: Color(0xFF4E342E),
    variant: 2,
  ),
  _Template(
    name: 'Sports',
    description:
        'Match-day page: big photos, score boxes and 5 packed columns.',
    columns: 5,
    a3: false,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'کھیل',
    headline: 'قومی ٹیم کی شاندار کارکردگی، شائقین خوش',
    accent: Color(0xFFE65100),
    variant: 0,
  ),
  _Template(
    name: 'Sunday Magazine',
    description: 'Feature page with large photos, ad box and 4 story columns.',
    columns: 4,
    a3: false,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'اتوار میگزین',
    headline: 'ہفتے کی خاص کہانی اور دلچسپ فیچر',
    accent: Color(0xFF6A1B9A),
    variant: 3,
  ),
  _Template(
    name: 'Editorial',
    description:
        'Editorial and continuation page: 6 full text columns with numbered '
        'continued-story tags.',
    columns: 6,
    a3: true,
    landscape: false,
    masthead: 'روزنامہ نگراں',
    banner: 'اداریہ و بقیہ',
    headline: 'اداریہ: عوامی مسائل اور ہماری ذمہ داری',
    accent: Color(0xFF212121),
    variant: 3,
  ),
];

/// Original placeholder headlines rotated through the story modules.
const List<String> _storyHeadlines = [
  'شہری مسائل کے حل کے لیے عملی اقدامات کا مطالبہ',
  'تعلیمی اداروں میں نئی سہولتوں کا اعلان',
  'صحت کے شعبے میں بہتری کے لیے اہم اجلاس',
  'موسم کی صورت حال، بارش کا امکان ظاہر',
  'کھیلوں کے مقابلے میں نوجوان کھلاڑی نمایاں',
  'کاروباری برادری نے نئی پالیسی کا خیرمقدم کیا',
  'سڑکوں کی مرمت کا کام تیزی سے جاری',
  'ثقافتی پروگرام میں شہریوں کی بھرپور شرکت',
  'زرعی شعبے کے لیے خصوصی پیکیج تیار',
  'عوامی مقامات پر صفائی مہم کا آغاز',
  'نوجوانوں کے لیے روزگار کے نئے مواقع',
  'مقامی انتظامیہ نے کارکردگی رپورٹ جاری کر دی',
];

const String _bodySentence =
    'تفصیلات کے مطابق متعلقہ حکام نے صورت حال کا تفصیلی جائزہ لیا '
    'اور آئندہ اقدامات پر غور کیا۔ شہریوں نے مطالبہ کیا کہ مسائل کے '
    'حل کے لیے فوری اور عملی اقدامات کیے جائیں تاکہ عوام کو ریلیف '
    'مل سکے۔ ذرائع کا کہنا ہے کہ اس سلسلے میں مزید پیش رفت متوقع ہے۔ ';

class _TemplatesScreenState extends State<TemplatesScreen> {
  List<_Template> _all = _templates;
  List<UserTemplate> _mine = [];

  Future<void> _loadMine() async {
    final mine = await UserTemplateStorage.instance.listTemplates();
    if (mounted) setState(() => _mine = mine);
  }

  Future<void> _saveCurrentAsTemplate() async {
    final saved = await showSaveTemplateDialog(context, _project.pages.first);
    if (saved != null) await _loadMine();
  }

  Future<void> _applyMine(UserTemplate t) async {
    final page = _project.pages.first;
    if (page.elements.length > 1) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Apply "${t.name}"?'),
          content: const Text(
            'The current Page 1 layout will be replaced by this template. '
            'Other pages will stay as they are.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Apply'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final fresh = t.freshPage();
    setState(() {
      page
        ..width = fresh.width
        ..height = fresh.height
        ..backgroundColorValue = fresh.backgroundColorValue
        ..elements = fresh.elements
        ..extra = Map.of(fresh.extra);
      _project.touch();
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('"${t.name}" template applied')));
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PageDesignerScreen(project: _project),
        ),
      );
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _renameMine(UserTemplate t) async {
    final controller = TextEditingController(text: t.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename template'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'New name'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    if (name == null) return;
    await UserTemplateStorage.instance.rename(t, name);
    await _loadMine();
  }

  Future<void> _deleteMine(UserTemplate t) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${t.name}"?'),
        content: const Text('This template will be permanently deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await UserTemplateStorage.instance.delete(t.id);
    await _loadMine();
  }

  Future<void> _loadRemote() async {
    await RemoteConfigService.loadCached();
    final cfg = await RemoteConfigService.refresh();
    if (!mounted || cfg.templates.isEmpty) return;
    final remote = cfg.templates
        .map(
          (t) => _Template(
            name: t.name,
            description: t.description.isEmpty
                ? 'Remote template (updates without a build)'
                : t.description,
            columns: t.columns,
            a3: t.a3,
            preset: PageSizes.byId(t.pageSize),
            landscape: t.landscape,
            masthead: t.masthead,
            banner: t.banner,
            headline: t.headline,
            accent: Color(t.accentValue),
            variant: t.variant,
            remoteElements: t.elements,
          ),
        )
        .toList();
    final names = remote.map((t) => t.name).toSet();
    setState(
      () => _all = [
        ...remote,
        ..._templates.where((t) => !names.contains(t.name)),
      ],
    );
  }

  late final NewspaperProject _project;
  int _idCounter = 0;
  int _headlineCursor = 0;

  String _newId(String prefix) =>
      '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_idCounter++}';

  @override
  void initState() {
    super.initState();
    _project =
        widget.project ??
        NewspaperProject(
          id: 'project-${DateTime.now().microsecondsSinceEpoch}',
          title: 'Roznama Nigraan',
        );
    if (_project.pages.isEmpty) {
      _project.pages.add(NewspaperPage(id: _newId('page')));
    }
    _loadRemote();
    _loadMine();
  }

  String? get _appliedTemplate {
    for (final e in _project.pages.first.elements) {
      if (e.type == 'masthead') {
        return e.extra['template']?.toString();
      }
    }
    return null;
  }

  String _nextHeadline() =>
      _storyHeadlines[_headlineCursor++ % _storyHeadlines.length];

  String _body(int repeats) => _bodySentence * repeats;

  /// Builds the dense front-page style layout for [t]. All coordinates are
  /// page units; columns run right-to-left like an Urdu daily.
  List<PageElement> _buildElements(_Template t) {
    if (t.variant == 4) return _buildFrontPageElements(t);
    if (t.variant == 5) return _buildBlackMastheadElements(t);
    _headlineCursor = 0;
    const margin = 24.0;
    const gutter = 10.0;
    final w = t.pageWidth;
    final h = t.pageHeight;
    final contentW = w - margin * 2;
    final accentValue = t.accent.toARGB32();
    final colW = (contentW - gutter * (t.columns - 1)) / t.columns;
    final bodyFont = t.isLarge ? 15.0 : 14.0;
    final elements = <PageElement>[];

    // X of a block spanning [span] columns starting at RTL column [col]
    // (col 0 is the rightmost column).
    double rtlX(int col, int span) =>
        margin + contentW - (col + span) * colW - (col + span - 1) * gutter;
    double spanW(int span) => span * colW + (span - 1) * gutter;

    PageElement headlineEl(
      double x,
      double y,
      double width,
      double height,
      String text,
      double fontSize, {
      bool blackStrip = false,
    }) => PageElement(
      id: _newId('headline'),
      type: 'headline',
      text: text,
      x: x,
      y: y,
      width: width,
      height: height,
      fontSize: fontSize,
      fontWeight: 800,
      alignment: 'center',
      colorValue: blackStrip ? 0xFFFFFFFF : 0xFF000000,
      backgroundColorValue: blackStrip ? 0xFF111111 : null,
      extra: {'kind': 'story-headline'},
    );

    PageElement textEl(
      double x,
      double y,
      double width,
      double height,
      int repeats, {
      int? background,
      String kind = 'story',
    }) => PageElement(
      id: _newId('text'),
      type: 'text',
      text: _body(repeats),
      x: x,
      y: y,
      width: width,
      height: height,
      fontSize: bodyFont,
      lineHeight: 1.55,
      alignment: 'justify',
      backgroundColorValue: background,
      extra: {'kind': kind},
    );

    PageElement imageEl(
      double x,
      double y,
      double width,
      double height,
      String caption,
    ) => PageElement(
      id: _newId('image'),
      type: 'image',
      text: caption,
      x: x,
      y: y,
      width: width,
      height: height,
      alignment: 'center',
      textDirection: 'ltr',
      extra: {'kind': 'photo'},
    );

    PageElement bannerEl(
      double x,
      double y,
      double width,
      double height,
      String text,
      int background, {
      double fontSize = 24,
      String kind = 'banner',
    }) => PageElement(
      id: _newId('banner'),
      type: 'banner',
      text: text,
      x: x,
      y: y,
      width: width,
      height: height,
      fontSize: fontSize,
      fontWeight: 800,
      alignment: 'center',
      colorValue: 0xFFFFFFFF,
      backgroundColorValue: background,
      extra: {'kind': kind},
    );

    PageElement lineEl(double y, {double thickness = 3}) => PageElement(
      id: _newId('line'),
      type: 'line',
      x: margin,
      y: y,
      width: contentW,
      height: thickness,
      colorValue: 0xFF111111,
    );

    // ---- top zone: masthead top-right + index stories beside it --------
    const topY = 18.0;
    final mastH = h * 0.085;
    final mastSpan = math.max(2, (t.columns * 0.36).round());
    elements.add(
      PageElement(
        id: _newId('masthead'),
        type: 'masthead',
        text: t.masthead,
        x: rtlX(0, mastSpan),
        y: topY,
        width: spanW(mastSpan),
        height: mastH,
        fontSize: t.isLarge ? 72 : 60,
        fontWeight: 800,
        alignment: 'center',
        colorValue: 0xFFFFFFFF,
        backgroundColorValue: accentValue,
        extra: {'columns': t.columns, 'template': t.name, 'banner': t.banner},
      ),
    );

    // Small index / top stories filling the rest of the top strip.
    final indexSpanTotal = t.columns - mastSpan;
    if (indexSpanTotal > 0) {
      final boxes = indexSpanTotal >= 4 ? 3 : 2;
      var col = mastSpan;
      for (var i = 0; i < boxes; i++) {
        final remaining = t.columns - col;
        final span = i == boxes - 1
            ? remaining
            : math.max(1, (indexSpanTotal / boxes).floor());
        final x = rtlX(col, span);
        final bw = spanW(span);
        elements.addAll([
          headlineEl(
            x,
            topY,
            bw,
            mastH * 0.42,
            _nextHeadline(),
            t.isLarge ? 23 : 20,
            blackStrip: i == 1,
          ),
          textEl(
            x,
            topY + mastH * 0.46,
            bw,
            mastH * 0.54,
            2,
            kind: 'index-story',
          ),
        ]);
        col += span;
      }
    }

    final ruleY = topY + mastH + 8;
    elements.add(lineEl(ruleY, thickness: 4));

    // ---- lead story zone ------------------------------------------------
    var leadY = ruleY + 10;
    if (t.variant == 1) {
      elements.add(
        bannerEl(
          margin,
          leadY,
          contentW,
          38,
          t.banner,
          accentValue,
          fontSize: 26,
          kind: 'section-banner',
        ),
      );
      leadY += 48;
    }
    final leadHeadH = h * 0.088;
    final leadSpan = t.variant == 2
        ? t.columns - 1
        : math.max(3, (t.columns * 0.68).round());
    elements.add(
      headlineEl(
        rtlX(0, leadSpan),
        leadY,
        spanW(leadSpan),
        leadHeadH,
        t.headline,
        t.isLarge ? 62 : 52,
      ),
    );
    // Summary / key-points box beside the lead headline (left side).
    if (leadSpan < t.columns) {
      final sideCol = leadSpan;
      final sideSpan = t.columns - leadSpan;
      elements.addAll([
        bannerEl(
          rtlX(sideCol, sideSpan),
          leadY,
          spanW(sideSpan),
          34,
          'اہم نکات',
          accentValue,
          fontSize: 22,
          kind: 'key-points',
        ),
        textEl(
          rtlX(sideCol, sideSpan),
          leadY + 40,
          spanW(sideSpan),
          leadHeadH - 40,
          3,
          background: 0xFFF1F3F6,
          kind: 'key-points',
        ),
      ]);
    }

    final deckY = leadY + leadHeadH + 6;
    elements.add(
      bannerEl(
        margin,
        deckY,
        contentW,
        32,
        'تفصیلات اور پس منظر اندرونی صفحات پر ملاحظہ فرمائیں',
        0xFF111111,
        fontSize: 20,
        kind: 'deck',
      ),
    );

    final leadBodyY = deckY + 42;
    final leadBodyH = h * 0.185;
    if (t.isBaqia) {
      // Baqia page: the lead zone is already full text columns.
      for (var c = 0; c < t.columns; c++) {
        elements.add(
          textEl(rtlX(c, 1), leadBodyY, colW, leadBodyH, 8, kind: 'baqia'),
        );
      }
    } else {
      final photoSpan = math.max(2, (t.columns * 0.42).round());
      elements.add(
        imageEl(
          rtlX(t.columns - photoSpan, photoSpan),
          leadBodyY,
          spanW(photoSpan),
          leadBodyH - 26,
          'اہم تصویر',
        ),
      );
      elements.add(
        textEl(
          rtlX(t.columns - photoSpan, photoSpan),
          leadBodyY + leadBodyH - 24,
          spanW(photoSpan),
          24,
          1,
          kind: 'caption',
        ),
      );
      // Dense lead text columns to the right of the photo.
      final textCols = t.columns - photoSpan;
      for (var c = 0; c < textCols; c++) {
        elements.add(
          textEl(rtlX(c, 1), leadBodyY, colW, leadBodyH, 7, kind: 'lead'),
        );
      }
    }
    elements.add(
      bannerEl(
        margin,
        leadBodyY + leadBodyH + 4,
        spanW(2),
        26,
        'بقیہ: صفحہ ۲',
        0xFF111111,
        fontSize: 18,
        kind: 'baqia-tag',
      ),
    );

    // ---- story module grid ----------------------------------------------
    final modulesY = leadBodyY + leadBodyH + 40;
    const bottomStripH = 36.0;
    final modulesBottom = h - 54 - bottomStripH - 10;
    final rows = t.isBaqia ? 5 : (t.isLarge ? 4 : 3);
    final rowH = (modulesBottom - modulesY) / rows;

    // Column-span patterns per row (RTL order), rotated for variety.
    List<int> patternFor(int row) {
      final patterns = switch (t.columns) {
        8 => const [
          [2, 2, 2, 2],
          [4, 4],
          [3, 2, 3],
          [2, 4, 2],
        ],
        7 => const [
          [2, 3, 2],
          [3, 4],
          [2, 2, 3],
        ],
        6 => const [
          [2, 2, 2],
          [3, 3],
          [2, 4],
          [1, 2, 3],
          [3, 1, 2],
        ],
        5 => const [
          [2, 3],
          [3, 2],
          [1, 2, 2],
          [2, 1, 2],
        ],
        4 => const [
          [2, 2],
          [1, 3],
          [3, 1],
          [2, 2],
        ],
        _ => const [
          [1, 1],
          [2],
        ],
      };
      return patterns[(row + t.variant) % patterns.length];
    }

    var moduleIndex = 0;
    for (var row = 0; row < rows; row++) {
      final y = modulesY + row * rowH;
      elements.add(lineEl(y, thickness: 2));
      var col = 0;
      for (final span in patternFor(row)) {
        final x = rtlX(col, span);
        final bw = spanW(span);
        final innerY = y + 8;
        final innerH = rowH - 16;
        moduleIndex++;

        final isAd =
            !t.isBaqia &&
            ((row == 1 && col == 0) ||
                (row == rows - 1 && span >= 2 && t.variant != 3));
        if (isAd) {
          elements.add(
            bannerEl(
              x,
              innerY,
              bw,
              innerH * 0.62,
              'اشتہار کی جگہ',
              accentValue,
              fontSize: 34,
              kind: 'ad',
            ),
          );
          elements.add(
            textEl(
              x,
              innerY + innerH * 0.66,
              bw,
              innerH * 0.34,
              2,
              background: 0xFFFFF8E1,
              kind: 'ad',
            ),
          );
          col += span;
          continue;
        }

        final headH = innerH * (span == 1 ? 0.30 : 0.24);
        elements.add(
          headlineEl(
            x,
            innerY,
            bw,
            headH,
            _nextHeadline(),
            span >= 3 ? 34 : (span == 2 ? 29 : 23),
            blackStrip: moduleIndex % 4 == 0,
          ),
        );
        var cursorY = innerY + headH + 4;
        final withPhoto =
            !t.isBaqia && span >= 2 && (moduleIndex % 2 == 1 || t.variant == 3);
        if (withPhoto) {
          final photoH = innerH * 0.40;
          elements.add(
            imageEl(x, cursorY, bw, photoH - 20, 'تصویر: نمائندہ نگراں'),
          );
          cursorY += photoH;
        }
        final baqiaTagH = 24.0;
        elements.add(
          textEl(
            x,
            cursorY,
            bw,
            innerY + innerH - baqiaTagH - cursorY,
            span >= 3 ? 9 : 7,
            kind: t.isBaqia ? 'baqia' : 'story',
          ),
        );
        elements.add(
          bannerEl(
            x,
            innerY + innerH - baqiaTagH,
            math.min(bw, spanW(1) + 30),
            baqiaTagH,
            'بقیہ نمبر ${moduleIndex + 1}',
            0xFF111111,
            fontSize: 16,
            kind: 'baqia-tag',
          ),
        );
        col += span;
      }
    }

    // ---- bottom strip ----------------------------------------------------
    elements.add(
      bannerEl(
        margin,
        h - 54 - bottomStripH,
        contentW,
        bottomStripH,
        'روزنامہ نگراں • ${t.banner}',
        accentValue,
        fontSize: 24,
        kind: 'footer-banner',
      ),
    );

    return elements;
  }

  /// Dense A3 front page modelled on the structure of a traditional Urdu
  /// daily (original Nigraan masthead, headlines and placeholder text):
  /// top news strip, top-right masthead, date/edition line, huge lead
  /// headline with subheads, left photo + caption, packed multi-column
  /// stories, black headline bars, ad box, prayer-times box, more
  /// photos/captions, bottom stories/banner and baqia tags.
  /// Every block is a normal editable [PageElement].
  List<PageElement> _buildFrontPageElements(_Template t) {
    _headlineCursor = 0;
    const margin = 18.0;
    const gutter = 10.0;
    final w = t.pageWidth; // A3 portrait: 1123 x 1587
    final h = t.pageHeight;
    final contentW = w - margin * 2;
    const columns = 6;
    final colW = (contentW - gutter * (columns - 1)) / columns;
    final els = <PageElement>[];

    double rtlX(int col, int span) =>
        margin + contentW - (col + span) * colW - (col + span - 1) * gutter;
    double spanW(int span) => span * colW + (span - 1) * gutter;

    PageElement head(
      double x,
      double y,
      double width,
      double height,
      String text,
      double fontSize, {
      int? bg,
      int fg = 0xFF000000,
      String kind = 'story-headline',
      Map<String, dynamic>? style,
    }) => PageElement(
      id: _newId('headline'),
      type: 'headline',
      text: text,
      x: x,
      y: y,
      width: width,
      height: height,
      fontSize: fontSize,
      fontWeight: 800,
      alignment: 'center',
      colorValue: fg,
      backgroundColorValue: bg,
      extra: {'kind': kind, ...?style},
    );

    PageElement txt(
      double x,
      double y,
      double width,
      double height, {
      String? text,
      int repeats = 7,
      int? bg,
      String kind = 'story',
      double fontSize = 15,
      String alignment = 'justify',
      int fontWeight = 400,
    }) => PageElement(
      id: _newId('text'),
      type: 'text',
      text: text ?? _body(repeats),
      x: x,
      y: y,
      width: width,
      height: height,
      fontSize: fontSize,
      lineHeight: 1.55,
      alignment: alignment,
      fontWeight: fontWeight,
      backgroundColorValue: bg,
      extra: {'kind': kind},
    );

    PageElement img(
      double x,
      double y,
      double width,
      double height,
      String caption,
    ) => PageElement(
      id: _newId('image'),
      type: 'image',
      text: caption,
      x: x,
      y: y,
      width: width,
      height: height,
      alignment: 'center',
      textDirection: 'ltr',
      extra: {'kind': 'photo'},
    );

    PageElement ban(
      double x,
      double y,
      double width,
      double height,
      String text,
      int bg, {
      double fontSize = 22,
      String kind = 'banner',
      int fg = 0xFFFFFFFF,
    }) => PageElement(
      id: _newId('banner'),
      type: 'banner',
      text: text,
      x: x,
      y: y,
      width: width,
      height: height,
      fontSize: fontSize,
      fontWeight: 800,
      alignment: 'center',
      colorValue: fg,
      backgroundColorValue: bg,
      extra: {'kind': kind},
    );

    PageElement rule(double y, {double thickness = 3}) => PageElement(
      id: _newId('line'),
      type: 'line',
      x: margin,
      y: y,
      width: contentW,
      height: thickness,
      colorValue: 0xFF111111,
    );

    // ---- masthead (top-right) + top news strip ---------------------------
    const topY = 12.0;
    const mastW = 312.0;
    const mastH = 172.0;
    final mastX = margin + contentW - mastW;
    els.add(
      PageElement(
        id: _newId('masthead'),
        type: 'masthead',
        text: t.masthead,
        x: mastX,
        y: topY,
        width: mastW,
        height: mastH,
        fontSize: 66,
        fontWeight: 800,
        alignment: 'center',
        colorValue: 0xFFFFFFFF,
        backgroundColorValue: 0xFF111111,
        extra: {
          'columns': columns,
          'template': t.name,
          'banner': t.banner,
          'kind': 'masthead',
          'strokeWidth': 1.2,
          'strokeColorValue': 0xFFF5C542,
          'shadowBlur': 3.0,
          'shadowDx': 2.0,
          'shadowDy': 2.0,
          'shadowColorValue': 0xFF000000,
        },
      ),
    );

    final stripW = mastX - margin - 10;
    const stripBoxes = 4;
    final boxW = (stripW - gutter * (stripBoxes - 1)) / stripBoxes;
    const stripColors = [0xFF14532D, 0xFFB71C1C, 0xFF0D47A1, 0xFF111111];
    for (var i = 0; i < stripBoxes; i++) {
      // RTL: first strip box sits next to the masthead.
      final x = margin + stripW - (i + 1) * boxW - i * gutter;
      els.addAll([
        head(
          x,
          topY,
          boxW,
          34,
          _nextHeadline(),
          19,
          bg: stripColors[i],
          fg: 0xFFFFFFFF,
          kind: 'top-strip',
        ),
        txt(x, topY + 38, boxW, 30, repeats: 2, kind: 'top-strip'),
      ]);
    }

    // Secondary headline + subhead under the strip, left of masthead.
    els.addAll([
      head(
        margin,
        topY + 74,
        stripW,
        62,
        'شہریوں کے لیے نئی سہولتوں کا اعلان، عمل درآمد جلد شروع ہوگا',
        40,
        kind: 'secondary-headline',
        style: {'shadowBlur': 1.5, 'shadowDx': 1.0, 'shadowDy': 1.0},
      ),
      ban(
        margin,
        topY + 140,
        stripW,
        32,
        'متعلقہ اداروں کو مقررہ وقت میں رپورٹ پیش کرنے کی ہدایت',
        0xFF111111,
        fontSize: 20,
        kind: 'subhead',
      ),
    ]);

    // ---- date / edition line ---------------------------------------------
    els.addAll([
      rule(topY + mastH + 6, thickness: 4),
      txt(
        margin,
        topY + mastH + 14,
        contentW,
        28,
        text:
            'تاریخ: ____   •   ایڈیشن: لاہور   •   شمارہ: ____   •   '
            'قیمت: ____   •   صفحات: ۸   •   nigraantv.xyz',
        bg: 0xFFF1F3F6,
        kind: 'date-line',
        fontSize: 18,
        alignment: 'center',
        fontWeight: 700,
      ),
      rule(topY + mastH + 46, thickness: 2),
    ]);

    // ---- lead zone: left photo, huge headline, subheads, columns ---------
    final leadY = topY + mastH + 56; // 240
    const photoW = 318.0;
    els.addAll([
      img(margin, leadY, photoW, 208, 'اہم تصویر یہاں لگائیں'),
      txt(
        margin,
        leadY + 212,
        photoW,
        30,
        text: 'تصویر: نمائندہ نگراں — تقریب کا منظر',
        kind: 'caption',
        fontSize: 16,
        alignment: 'center',
      ),
      head(
        margin,
        leadY + 246,
        photoW,
        54,
        _nextHeadline(),
        28,
        bg: 0xFF111111,
        fg: 0xFFFFFFFF,
      ),
      txt(margin, leadY + 304, photoW, 92, repeats: 6, kind: 'side-story'),
    ]);

    final leadX = margin + photoW + 14;
    final leadW = margin + contentW - leadX;
    els.addAll([
      head(
        leadX,
        leadY,
        leadW,
        138,
        t.headline,
        66,
        kind: 'lead-headline',
        style: {
          'strokeWidth': 1.0,
          'strokeColorValue': 0xFFB71C1C,
          'shadowBlur': 2.0,
          'shadowDx': 2.0,
          'shadowDy': 2.0,
          'shadowColorValue': 0xFF9E9E9E,
        },
      ),
      head(
        leadX,
        leadY + 142,
        leadW,
        52,
        'حکام کی یقین دہانی، عوام نے فیصلے کا خیرمقدم کیا',
        32,
        fg: 0xFFB71C1C,
        kind: 'lead-subhead',
      ),
      ban(
        leadX,
        leadY + 198,
        leadW,
        30,
        'تفصیلات، پس منظر اور ردعمل اندرونی صفحات پر',
        0xFF111111,
        fontSize: 19,
        kind: 'deck',
      ),
    ]);
    // Dense lead text columns (right of the photo).
    const leadCols = 4;
    final leadColW = (leadW - gutter * (leadCols - 1)) / leadCols;
    for (var c = 0; c < leadCols; c++) {
      final x = leadX + leadW - (c + 1) * leadColW - c * gutter;
      els.add(txt(x, leadY + 236, leadColW, 160, repeats: 8, kind: 'lead'));
    }
    els.add(
      ban(
        margin,
        leadY + 402,
        spanW(1) + 34,
        26,
        'بقیہ: صفحہ ۲',
        0xFF111111,
        fontSize: 17,
        kind: 'baqia-tag',
      ),
    );

    // ---- story module grid -------------------------------------------------
    var moduleNo = 0;
    void module(
      int col,
      int span,
      double y,
      double height, {
      bool photo = false,
      bool blackBar = false,
    }) {
      moduleNo++;
      final x = rtlX(col, span);
      final bw = spanW(span);
      final headH = span >= 2 ? 56.0 : 64.0;
      els.add(
        head(
          x,
          y,
          bw,
          headH,
          _nextHeadline(),
          span >= 3 ? 34 : (span == 2 ? 30 : 24),
          bg: blackBar ? 0xFF111111 : null,
          fg: blackBar ? 0xFFFFFFFF : 0xFF000000,
        ),
      );
      var cursorY = y + headH + 4;
      if (photo) {
        final photoH = height * 0.38;
        els.add(img(x, cursorY, bw, photoH - 24, 'تصویر: نمائندہ نگراں'));
        els.add(
          txt(
            x,
            cursorY + photoH - 22,
            bw,
            22,
            text: 'تصویر کے ساتھ مختصر تفصیل',
            kind: 'caption',
            fontSize: 14,
            alignment: 'center',
          ),
        );
        cursorY += photoH + 2;
      }
      els.add(txt(x, cursorY, bw, y + height - 28 - cursorY, repeats: 8));
      els.add(
        ban(
          x,
          y + height - 25,
          math.min(bw, spanW(1) + 26),
          25,
          'بقیہ نمبر ${moduleNo + 1}',
          0xFF111111,
          fontSize: 15,
          kind: 'baqia-tag',
        ),
      );
    }

    // Row 1: prayer box (right) + photo story + story + ad box (left).
    final row1Y = leadY + 438; // 678
    const row1H = 252.0;
    els.add(rule(row1Y - 8, thickness: 2));
    final prayerX = rtlX(0, 1);
    els.addAll([
      ban(
        prayerX,
        row1Y,
        colW,
        36,
        'اوقاتِ نماز',
        0xFF14532D,
        fontSize: 22,
        kind: 'prayer-times',
      ),
      txt(
        prayerX,
        row1Y + 40,
        colW,
        row1H - 40,
        text:
            'فجر: ۵:۳۰\nطلوع: ۶:۵۰\nظہر: ۱۲:۱۵\nعصر: ۳:۴۵\n'
            'مغرب: ۵:۵۵\nعشا: ۷:۲۰\n\nموسم: جزوی ابر آلود\n'
            'درجہ حرارت: ۲۴ درجے',
        bg: 0xFFF1F8E9,
        kind: 'prayer-times',
        fontSize: 18,
        alignment: 'center',
        fontWeight: 600,
      ),
    ]);
    module(1, 2, row1Y, row1H, photo: true);
    module(3, 1, row1Y, row1H, blackBar: true);
    final adX = rtlX(4, 2);
    els.addAll([
      ban(
        adX,
        row1Y,
        spanW(2),
        row1H * 0.58,
        'اشتہار کی جگہ',
        0xFF4E342E,
        fontSize: 40,
        kind: 'ad',
      ),
      txt(
        adX,
        row1Y + row1H * 0.62,
        spanW(2),
        row1H * 0.38,
        text: 'اشتہار کے لیے رابطہ کریں\nفون: ____   •   nigraantv.xyz',
        bg: 0xFFFFF8E1,
        kind: 'ad',
        fontSize: 20,
        alignment: 'center',
        fontWeight: 700,
      ),
    ]);

    // Row 2: three packed story modules, centre one with photo.
    final row2Y = row1Y + row1H + 14;
    const row2H = 248.0;
    els.add(rule(row2Y - 8, thickness: 2));
    module(0, 2, row2Y, row2H);
    module(2, 2, row2Y, row2H, photo: true, blackBar: true);
    module(4, 2, row2Y, row2H);

    // Row 3: wide story + brief + photo story.
    final row3Y = row2Y + row2H + 14;
    const row3H = 232.0;
    els.add(rule(row3Y - 8, thickness: 2));
    module(0, 3, row3Y, row3H, blackBar: true);
    module(3, 1, row3Y, row3H);
    module(4, 2, row3Y, row3H, photo: true);

    // ---- bottom stories + footer banner ------------------------------------
    final bottomY = row3Y + row3H + 12;
    els.add(rule(bottomY - 6, thickness: 3));
    for (var i = 0; i < 3; i++) {
      final x = rtlX(i * 2, 2);
      els.addAll([
        head(x, bottomY, spanW(2), 40, _nextHeadline(), 26),
        txt(x, bottomY + 44, spanW(2), 44, repeats: 3, kind: 'bottom-story'),
      ]);
    }
    els.add(
      ban(
        margin,
        h - 52,
        contentW,
        38,
        'روزنامہ نگراں • عوام کی آواز • Nigraan TV',
        0xFF111111,
        fontSize: 24,
        kind: 'footer-banner',
      ),
    );
    return els;
  }

  /// Black-masthead front page: black masthead top-right, outline
  /// headline beside it, huge black-bar lead headline, outline Nastaliq
  /// headline under it, dense columns, yellow highlight boxes and
  /// several photos. Original Nigraan branding/text throughout; every
  /// block is a normal editable [PageElement].
  List<PageElement> _buildBlackMastheadElements(_Template t) {
    _headlineCursor = 0;
    const margin = 16.0;
    const gutter = 10.0;
    final w = t.pageWidth; // A3 portrait 1123 x 1587
    final h = t.pageHeight;
    final contentW = w - margin * 2;
    const columns = 6;
    final colW = (contentW - gutter * (columns - 1)) / columns;
    final els = <PageElement>[];

    double rtlX(int col, int span) =>
        margin + contentW - (col + span) * colW - (col + span - 1) * gutter;
    double spanW(int span) => span * colW + (span - 1) * gutter;

    PageElement head(
      double x,
      double y,
      double width,
      double height,
      String text,
      double fontSize, {
      int? bg,
      int fg = 0xFF000000,
      String kind = 'story-headline',
      Map<String, dynamic>? style,
      String fontFamily = 'Noto Nastaliq Urdu',
    }) => PageElement(
      id: _newId('headline'),
      type: 'headline',
      text: text,
      x: x,
      y: y,
      width: width,
      height: height,
      fontSize: fontSize,
      fontFamily: fontFamily,
      fontWeight: 800,
      alignment: 'center',
      colorValue: fg,
      backgroundColorValue: bg,
      extra: {'kind': kind, ...?style},
    );

    PageElement txt(
      double x,
      double y,
      double width,
      double height, {
      String? text,
      int repeats = 7,
      int? bg,
      String kind = 'story',
      double fontSize = 15,
      String alignment = 'justify',
      int fontWeight = 400,
    }) => PageElement(
      id: _newId('text'),
      type: 'text',
      text: text ?? _body(repeats),
      x: x,
      y: y,
      width: width,
      height: height,
      fontSize: fontSize,
      lineHeight: 1.55,
      alignment: alignment,
      fontWeight: fontWeight,
      backgroundColorValue: bg,
      extra: {'kind': kind},
    );

    PageElement img(
      double x,
      double y,
      double width,
      double height,
      String caption,
    ) => PageElement(
      id: _newId('image'),
      type: 'image',
      text: caption,
      x: x,
      y: y,
      width: width,
      height: height,
      alignment: 'center',
      textDirection: 'ltr',
      extra: {'kind': 'photo'},
    );

    PageElement ban(
      double x,
      double y,
      double width,
      double height,
      String text,
      int bg, {
      double fontSize = 22,
      String kind = 'banner',
      int fg = 0xFFFFFFFF,
    }) => PageElement(
      id: _newId('banner'),
      type: 'banner',
      text: text,
      x: x,
      y: y,
      width: width,
      height: height,
      fontSize: fontSize,
      fontWeight: 800,
      alignment: 'center',
      colorValue: fg,
      backgroundColorValue: bg,
      extra: {'kind': kind},
    );

    PageElement rule(double y, {double thickness = 3}) => PageElement(
      id: _newId('line'),
      type: 'line',
      x: margin,
      y: y,
      width: contentW,
      height: thickness,
      colorValue: 0xFF000000,
    );

    const outlineStyle = {
      'strokeWidth': 1.6,
      'strokeColorValue': 0xFF000000,
      'shadowBlur': 3.0,
      'shadowDx': 3.0,
      'shadowDy': 3.0,
      'shadowColorValue': 0xFF757575,
    };

    // ---- top strip + black masthead (top-right) --------------------------
    const topY = 10.0;
    const mastW = 372.0;
    const mastH = 218.0;
    final mastX = margin + contentW - mastW;
    els.addAll([
      ban(
        mastX,
        topY,
        mastW,
        30,
        'روزنامہ نگراں • لاہور ایڈیشن',
        0xFF000000,
        fontSize: 19,
        kind: 'top-strip',
      ),
      PageElement(
        id: _newId('masthead'),
        type: 'masthead',
        text: t.masthead,
        x: mastX,
        y: topY + 32,
        width: mastW,
        height: mastH - 32,
        fontSize: 84,
        fontFamily: 'Gulzar',
        fontWeight: 800,
        alignment: 'center',
        colorValue: 0xFFFFFFFF,
        backgroundColorValue: 0xFF000000,
        extra: {
          'columns': columns,
          'template': t.name,
          'banner': t.banner,
          'kind': 'masthead',
          'shadowBlur': 2.0,
          'shadowDx': 2.0,
          'shadowDy': 2.0,
          'shadowColorValue': 0xFF424242,
        },
      ),
    ]);

    // Outline headline + black sub-bar + dense columns beside masthead.
    final leftW = mastX - margin - 12;
    els.addAll([
      head(
        margin,
        topY,
        leftW,
        92,
        'شہری سہولتوں میں بہتری کے لیے اہم اقدامات کا اعلان',
        52,
        fg: 0xFFFFFFFF,
        kind: 'outline-headline',
        style: outlineStyle,
      ),
      ban(
        margin,
        topY + 96,
        leftW,
        34,
        'متعلقہ اداروں کو فوری عمل درآمد کی ہدایت جاری',
        0xFF000000,
        fontSize: 21,
        kind: 'subhead',
      ),
      txt(margin, topY + 134, leftW * 0.62, 84, repeats: 5),
      img(
        margin + leftW * 0.64,
        topY + 134,
        leftW * 0.36,
        84,
        'تصویر یہاں لگائیں',
      ),
    ]);

    // Date line under masthead + yellow highlight box.
    final dateY = topY + mastH + 6;
    els.addAll([
      rule(dateY, thickness: 4),
      txt(
        margin,
        dateY + 8,
        contentW,
        28,
        text:
            'تاریخ: ____   •   ایڈیشن: لاہور   •   شمارہ: ____   •   '
            'قیمت: ____   •   صفحات: ۸   •   nigraantv.xyz',
        bg: 0xFFF1F3F6,
        kind: 'date-line',
        fontSize: 18,
        alignment: 'center',
        fontWeight: 700,
      ),
      rule(dateY + 42, thickness: 2),
    ]);

    final highlightY = dateY + 52;
    els.addAll([
      head(rtlX(0, 2), highlightY, spanW(2), 58, _nextHeadline(), 30),
      txt(rtlX(0, 2), highlightY + 62, spanW(2), 118, repeats: 7),
      head(
        rtlX(2, 2),
        highlightY,
        spanW(2),
        42,
        'خاص رپورٹ',
        28,
        bg: 0xFF000000,
        fg: 0xFFFFFFFF,
        kind: 'highlight-headline',
      ),
      txt(
        rtlX(2, 2),
        highlightY + 46,
        spanW(2),
        134,
        repeats: 8,
        bg: 0xFFFFF59D,
        kind: 'yellow-highlight',
      ),
      head(
        rtlX(4, 2),
        highlightY,
        spanW(2),
        58,
        _nextHeadline(),
        30,
        bg: 0xFF000000,
        fg: 0xFFFFFFFF,
      ),
      txt(rtlX(4, 2), highlightY + 62, spanW(2), 118, repeats: 7),
    ]);

    // ---- huge black-bar lead + outline Nastaliq headline -----------------
    final leadY = highlightY + 192;
    els.addAll([
      rule(leadY - 8, thickness: 3),
      head(
        margin,
        leadY,
        contentW,
        86,
        t.headline,
        56,
        bg: 0xFF000000,
        fg: 0xFFFFFFFF,
        kind: 'lead-black-bar',
      ),
      ban(
        margin,
        leadY + 92,
        150,
        38,
        'خصوصی رپورٹ',
        0xFF000000,
        fontSize: 22,
        kind: 'lead-tag',
      ),
      head(
        margin + 158,
        leadY + 90,
        contentW - 158,
        118,
        'عوامی خدمت کا جذبہ، شفاف نظام اور بروقت فیصلے ضروری ہیں',
        62,
        fg: 0xFFFFFFFF,
        kind: 'lead-outline-headline',
        style: outlineStyle,
      ),
      txt(margin, leadY + 214, contentW, 58, repeats: 4, kind: 'lead-intro'),
      rule(leadY + 278, thickness: 2),
    ]);

    // ---- dense columns, yellow boxes and photos --------------------------
    final gridY = leadY + 288;
    var moduleNo = 0;
    void module(
      int col,
      int span,
      double y,
      double height, {
      bool photo = false,
      bool blackBar = false,
      bool yellow = false,
    }) {
      moduleNo++;
      final x = rtlX(col, span);
      final bw = spanW(span);
      final headH = span >= 2 ? 54.0 : 62.0;
      els.add(
        head(
          x,
          y,
          bw,
          headH,
          _nextHeadline(),
          span >= 3 ? 34 : (span == 2 ? 30 : 24),
          bg: blackBar ? 0xFF000000 : null,
          fg: blackBar ? 0xFFFFFFFF : 0xFF000000,
        ),
      );
      var cursorY = y + headH + 4;
      if (photo) {
        final photoH = height * 0.36;
        els.add(img(x, cursorY, bw, photoH - 24, 'تصویر: نمائندہ نگراں'));
        els.add(
          txt(
            x,
            cursorY + photoH - 22,
            bw,
            22,
            text: 'تصویر کے ساتھ مختصر تفصیل',
            kind: 'caption',
            fontSize: 14,
            alignment: 'center',
          ),
        );
        cursorY += photoH + 2;
      }
      els.add(
        txt(
          x,
          cursorY,
          bw,
          y + height - 28 - cursorY,
          repeats: 8,
          bg: yellow ? 0xFFFFF59D : null,
          kind: yellow ? 'yellow-highlight' : 'story',
        ),
      );
      els.add(
        ban(
          x,
          y + height - 25,
          math.min(bw, spanW(1) + 26),
          25,
          'بقیہ نمبر ${moduleNo + 1}',
          0xFF000000,
          fontSize: 15,
          kind: 'baqia-tag',
        ),
      );
    }

    const rowH = 246.0;
    module(0, 2, gridY, rowH, photo: true);
    module(2, 2, gridY, rowH, yellow: true);
    module(4, 2, gridY, rowH, photo: true, blackBar: true);
    final row2Y = gridY + rowH + 14;
    els.add(rule(row2Y - 8, thickness: 2));
    module(0, 2, row2Y, rowH, blackBar: true);
    module(2, 1, row2Y, rowH, yellow: true);
    module(3, 1, row2Y, rowH);
    module(4, 2, row2Y, rowH, photo: true);

    // Bottom photo strip + footer.
    final bottomY = row2Y + rowH + 12;
    els.add(rule(bottomY - 6, thickness: 3));
    for (var i = 0; i < 3; i++) {
      final x = rtlX(i * 2, 2);
      els.addAll([
        img(x, bottomY, spanW(2), 92, 'تصویر: نمائندہ نگراں'),
        head(x, bottomY + 96, spanW(2), 36, _nextHeadline(), 24),
      ]);
    }
    els.add(
      ban(
        margin,
        h - 52,
        contentW,
        38,
        'روزنامہ نگراں • عوام کی آواز • Nigraan TV',
        0xFF000000,
        fontSize: 24,
        kind: 'footer-banner',
      ),
    );
    return els;
  }

  Future<void> _applyTemplate(_Template t) async {
    final page = _project.pages.first;
    final hasLayout = page.elements.length > 1;
    if (hasLayout) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Apply "${t.name}"?'),
          content: const Text(
            'The current Page 1 layout will be replaced by this template. '
            'Other pages will stay as they are.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Apply'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() {
      page.applyPageSize(t.sizePreset, landscape: t.landscape);
      page.elements = t.remoteElements.isEmpty
          ? _buildElements(t)
          : t.remoteElements.map((e) {
              final el = PageElement.fromJson(Map<String, dynamic>.from(e));
              return el.copyWith(extra: Map.of(el.extra));
            }).toList();
      _project.touch();
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('"${t.name}" template applied')));
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PageDesignerScreen(project: _project),
        ),
      );
    } catch (_) {}
    if (mounted) setState(() {}); // refresh "Applied" chip
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Templates'),
        actions: [
          IconButton(
            tooltip: 'Save current design as template',
            onPressed: _saveCurrentAsTemplate,
            icon: const Icon(Icons.bookmark_add_outlined),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'My Templates',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                FilledButton.icon(
                  onPressed: _saveCurrentAsTemplate,
                  icon: const Icon(Icons.bookmark_add_outlined),
                  label: const Text('Save current design'),
                ),
              ],
            ),
          ),
          if (_mine.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Text(
                'No saved templates yet. Create a design and tap '
                '"Save current design".',
              ),
            )
          else
            SizedBox(
              height: 215,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _mine.length,
                itemBuilder: (context, index) =>
                    _buildMyCard(context, _mine[index]),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              'Ready Templates',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final crossAxisCount = constraints.maxWidth >= 1000
                    ? 3
                    : constraints.maxWidth >= 640
                    ? 2
                    : 1;
                return GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                    mainAxisExtent: 400,
                  ),
                  itemCount: _all.length,
                  itemBuilder: (context, index) =>
                      _buildTemplateCard(context, _all[index]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMyCard(BuildContext context, UserTemplate t) {
    return SizedBox(
      width: 230,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.bookmark, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      t.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Template options',
                    onSelected: (v) {
                      if (v == 'rename') _renameMine(t);
                      if (v == 'delete') _deleteMine(t);
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'rename', child: Text('Rename')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${t.sizeLabel} • ${t.dimensionLabel} • '
                '${t.orientationLabel} • ${t.elementCount} elements',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _applyMine(t),
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: const Text('Apply template'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTemplateCard(BuildContext context, _Template t) {
    final applied = _appliedTemplate == t.name;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Center(child: _buildPreview(t))),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    t.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (applied)
                  Chip(
                    avatar: Icon(
                      Icons.check,
                      size: 16,
                      color: scheme.onPrimaryContainer,
                    ),
                    label: const Text('Applied'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              t.description,
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                Chip(
                  label: Text(t.sizeLabel),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(t.dimensionLabel),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text('${t.columns} columns'),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(t.orientationLabel),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => _applyTemplate(t),
                icon: const Icon(Icons.auto_awesome_outlined),
                label: Text(applied ? 'Apply again' : 'Apply template'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Miniature dense front-page preview: masthead top-right, index boxes,
  /// huge headline bars, packed columns, photo/ad boxes, baqia tags.
  Widget _buildPreview(_Template t) {
    Widget textLines(int count) => Column(
      children: [
        for (var i = 0; i < count; i++) ...[
          Container(height: 2.2, color: const Color(0xFFB9C0CC)),
          const SizedBox(height: 2.6),
        ],
      ],
    );

    return AspectRatio(
      aspectRatio: t.pageWidth / t.pageHeight,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: const Color(0xFFB9C0CC)),
          boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 6)],
        ),
        padding: const EdgeInsets.all(6),
        child: Column(
          children: [
            // Top strip: index stories left, masthead top-right.
            SizedBox(
              height: 34,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    Expanded(
                      child: Column(
                        children: [
                          Container(
                            height: 8,
                            color: i == 1
                                ? const Color(0xFF111111)
                                : const Color(0xFF444444),
                          ),
                          const SizedBox(height: 3),
                          textLines(4),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    flex: 2,
                    child: Container(
                      color: t.accent,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          t.masthead,
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Container(height: 2, color: Colors.black),
            const SizedBox(height: 4),
            // Huge lead headline bars.
            Container(height: 13, color: const Color(0xFF222222)),
            const SizedBox(height: 3),
            Container(
              height: 13,
              margin: const EdgeInsets.symmetric(horizontal: 18),
              color: const Color(0xFF222222),
            ),
            const SizedBox(height: 4),
            Container(height: 7, color: t.accent),
            const SizedBox(height: 5),
            // Dense columns with photo / ad / baqia blocks.
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < t.columns; i++) ...[
                    if (i > 0) const SizedBox(width: 3),
                    Expanded(
                      child: Column(
                        children: [
                          Container(
                            height: 9,
                            color: i.isEven
                                ? const Color(0xFF333333)
                                : const Color(0xFF111111),
                          ),
                          const SizedBox(height: 3),
                          if (i == 0 || i == t.columns - 2) ...[
                            Container(
                              height: 30,
                              color: const Color(0xFFD7DCE5),
                              child: const Icon(
                                Icons.image_outlined,
                                size: 14,
                                color: Color(0xFF5B6577),
                              ),
                            ),
                            const SizedBox(height: 3),
                          ],
                          if (i == 1) ...[
                            Container(
                              height: 22,
                              alignment: Alignment.center,
                              color: t.accent,
                              child: const Text(
                                'اشتہار',
                                style: TextStyle(
                                  fontSize: 7,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(height: 3),
                          ],
                          Expanded(
                            child: Container(
                              color: t.variant == 5 && i == 2
                                  ? const Color(0xFFFFF59D)
                                  : null,
                              child: textLines(16),
                            ),
                          ),
                          Container(
                            height: 6,
                            alignment: Alignment.center,
                            color: const Color(0xFF111111),
                            child: const Text(
                              'بقیہ',
                              style: TextStyle(
                                fontSize: 5,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 4),
            Container(
              height: 9,
              alignment: Alignment.center,
              color: t.accent,
              child: Text(
                t.banner,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 6,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
