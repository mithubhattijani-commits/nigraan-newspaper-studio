import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'pdf_export_screen.dart';

import '../l10n/app_strings.dart';
import '../models/project.dart';
import '../services/column_engine.dart' as ce;
import '../services/designer_tools_service.dart' as dt;
import '../services/khabar_paste_service.dart';
import '../services/layout_tools.dart';
import '../services/snap_tools.dart';
import '../services/text_style_presets.dart';
import '../services/user_templates.dart';
import '../services/word_features_service.dart' as wf;

/// Visual page designer for Nigraan Newspaper Studio.
///
/// Works directly on the shared [NewspaperProject] model: page size and
/// orientation live in [NewspaperPage.width]/[NewspaperPage.height]
/// (page units = mm at 96dpi, so A4 210x297mm = 794x1123) using the
/// model [PageSizes] presets — no size id is persisted, the preset is
/// detected from dimensions. The column count and template name live
/// in the masthead
/// element's `extra` bag, and the lock flag lives in each element's
/// `extra['locked']`. Text effects reuse the keys PDF export already
/// renders (stroke/shadow/border/bg) plus `italic`, `underline`,
/// `highlightMode`/`highlightColorValue` in the element `extra` bag.
class PageDesignerScreen extends StatefulWidget {
  const PageDesignerScreen({
    super.key,
    this.project,
    this.initialPageIndex = 0,
  });

  final NewspaperProject? project;
  final int initialPageIndex;

  @override
  State<PageDesignerScreen> createState() => _PageDesignerScreenState();
}

class _Snapshot {
  _Snapshot(
    this.pageIndex,
    this.width,
    this.height,
    this.elements,
    this.pageExtra,
  );
  final int pageIndex;
  final double width;
  final double height;
  final List<PageElement> elements;

  /// Page `extra` bag (page size id/mm) so undo restores size too.
  final Map<String, dynamic> pageExtra;
}

class _PageDesignerScreenState extends State<PageDesignerScreen> {
  late final NewspaperProject _project;
  int _pageIndex = 0;
  String? _selectedId;
  double _zoom = 1.0;
  bool _interacting = false;
  bool _resizing = false;
  bool _dragSnapshotTaken = false;
  int _idCounter = 0;
  List<String> _customFonts = const [];
  bool _fontPanelSnapshotTaken = false;
  bool _columnSizeSnapshotTaken = false;

  /// Tap-vs-drag: tool strip sirf tap (bina drag) par element type ke
  /// hisaab se badalti hai, taake drag hamesha current tool ka kaam
  /// kare (Layout mein box move, Photo mein crop pan/pinch).
  Offset? _tapDownPos;
  String? _tapDownId;
  bool _tapMoved = false;
  int? _handlePointerId;

  /// Corel/Word wiring state: multi-select (Layout tool), copy-style
  /// clipboard, opacity slider snapshot, PNG/JPG page capture.
  bool _multiSelect = false;
  final Set<String> _multiIds = {};
  Set<String> _dragIds = {};
  Map<String, dynamic>? _copiedStyle;
  bool _opacitySnapshotTaken = false;
  final GlobalKey _canvasKey = GlobalKey();
  bool _hideChromeForExport = false;
  bool _exportingImage = false;

  /// Bottom drill-in navigation — sirf EK line:
  /// level 0 = main tools, level 1 = us tool ke sub-tools,
  /// level 2 = sub-tool ke features. Tick/Cross/Android back =
  /// ek step wapas. 'add' | 'font' | 'photo' | 'shape' |
  /// 'layout' | 'page' | 'edit'.
  String _activeTool = 'add';
  String? _activeSubTool;
  int _toolLevel = 0;

  /// Upar-left hamburger (3 lines) se khulne wala parda-menu.
  bool _menuOpen = false;

  void _openTool(String id) {
    _menuOpen = false;
    _activeTool = id;
    _activeSubTool = null;
    _toolLevel = 1;
  }

  void _openSubTool(String id) {
    _activeSubTool = id;
    _toolLevel = 2;
  }

  /// Ek step wapas (Tick, Cross aur Android back teeno yehi).
  void _toolBack() {
    if (_toolLevel == 2) {
      _toolLevel = 1;
      _activeSubTool = null;
    } else if (_toolLevel == 1) {
      _toolLevel = 0;
      _activeSubTool = null;
    }
  }

  /// Element tap/add par usi ki tool ke sub-tools khul jayein.
  /// Photo par _activeTool 'photo' rehta hai, crop mode mehfooz.
  void _showToolForElement(PageElement e) {
    final tool = _toolForElement(e);
    if (tool != null) _openTool(tool);
  }

  /// In-box photo crop gesture state (drag = pan, two fingers = zoom).
  final Map<int, Offset> _cropPointers = {};
  double _cropPinchStartDist = 0;
  double _cropPinchStartZoom = 1;
  bool _cropSnapshotTaken = false;

  bool get _cropMode {
    final s = _selected;
    return _activeTool == 'photo' &&
        s != null &&
        s.type == 'image' &&
        !_isLocked(s) &&
        (s.imagePath?.isNotEmpty ?? false);
  }

  /// Element type -> uski apni bottom-strip tool.
  String? _toolForElement(PageElement e) => switch (e.type) {
    'text' || 'headline' || 'banner' || 'masthead' || 'table' => 'font',
    'image' => 'photo',
    'shape' || 'line' => 'shape',
    _ => null,
  };

  final List<_Snapshot> _undoStack = [];
  final List<_Snapshot> _redoStack = [];

  static const double _margin = 24;

  /// Jaani Studio jaisa saaf style: dark green + gold accents.
  static const _jaaniGreen = Color(0xFF0B5136);
  static const _jaaniGold = Color(0xFFC9A227);
  static const _jaaniTint = Color(0xFFE9F2EC);

  NewspaperPage get _page =>
      _project.pages[_pageIndex.clamp(0, _project.pages.length - 1)];

  PageElement? get _selected {
    for (final e in _page.elements) {
      if (e.id == _selectedId) return e;
    }
    return null;
  }

  /// Elements chosen in multi-select mode (page order, stale ids dropped).
  List<PageElement> get _multiElements =>
      _page.elements.where((e) => _multiIds.contains(e.id)).toList();

  bool _isChosen(PageElement e) =>
      e.id == _selectedId || _multiIds.contains(e.id);

  PageElement? get _masthead {
    for (final e in _page.elements) {
      if (e.type == 'masthead') return e;
    }
    return null;
  }

  bool get _isLandscape => _page.width > _page.height;

  /// Page size identity/labels come from the model [PageSizes]
  /// detection on page dimensions (single source of truth).
  String get _pageSizeId => _page.sizeId;
  String get _pageSizeLabel => '${_page.sizeLabel} ${_page.sizeDimensionLabel}';
  String get _pageSizeShortLabel => _page.sizeLabel;

  int get _columns => normalizeColumnCount(_masthead?.extra['columns']);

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
    _pageIndex = widget.initialPageIndex.clamp(0, _project.pages.length - 1);
    // Stale size keys from an older build: size lives only in
    // width/height now (model PageSizes), extra copy hata do.
    for (final page in _project.pages) {
      page.extra.remove('pageSizeId');
      page.extra.remove('pageWidthMm');
      page.extra.remove('pageHeightMm');
    }
    _ensureMasthead(_page, seedIfEmpty: true);
    CustomFontService.loadAll()
        .then((_) => CustomFontService.families())
        .then((families) {
          if (mounted) setState(() => _customFonts = families);
        })
        .catchError((_) {});
  }

  /// Masthead block at the top-right, like a traditional Urdu daily.
  PageElement _makeMasthead(
    NewspaperPage page, {
    int columns = ce.defaultColumnCount,
  }) {
    final contentW = page.width - _margin * 2;
    final mastW = contentW * 0.36;
    return PageElement(
      id: _newId('masthead'),
      type: 'masthead',
      text: 'روزنامہ نگراں',
      x: _margin + contentW - mastW,
      y: 18,
      width: mastW,
      height: page.height * 0.085,
      fontSize: 64,
      fontWeight: 800,
      alignment: 'center',
      colorValue: 0xFFFFFFFF,
      backgroundColorValue: 0xFF14532D,
      extra: {'columns': columns, 'banner': 'عوام کی آواز'},
    );
  }

  void _ensureMasthead(NewspaperPage page, {bool seedIfEmpty = false}) {
    final hasMasthead = page.elements.any((e) => e.type == 'masthead');
    if (!hasMasthead) {
      // Nayi masthead default 8 columns; sirf seed starter page par
      // 6, kyunke seed layout 6-grid par bana hai (use nahi toda).
      // Purani saved masthead/columns kabhi nahi badalte.
      final seeding = seedIfEmpty && page.elements.isEmpty;
      page.elements.insert(
        0,
        _makeMasthead(page, columns: seeding ? 6 : ce.defaultColumnCount),
      );
    }
    if (seedIfEmpty && page.elements.length <= 1) {
      // Dense Urdu-daily starter layout: index stories beside the
      // top-right masthead, huge lead headline, photo, packed text
      // columns, an ad box and baqia tags. All blocks stay editable.
      final w = page.width;
      final h = page.height;
      final contentW = w - _margin * 2;
      const gutter = 10.0;
      const columns = 6;
      final colW = (contentW - gutter * (columns - 1)) / columns;
      double rtlX(int col, int span) =>
          _margin + contentW - (col + span) * colW - (col + span - 1) * gutter;
      double spanW(int span) => span * colW + (span - 1) * gutter;
      const body =
          'تفصیلات کے مطابق متعلقہ حکام نے صورت حال کا تفصیلی جائزہ لیا '
          'اور آئندہ اقدامات پر غور کیا۔ شہریوں نے مطالبہ کیا کہ مسائل کے '
          'حل کے لیے فوری اور عملی اقدامات کیے جائیں تاکہ عوام کو ریلیف '
          'مل سکے۔ ذرائع کا کہنا ہے کہ اس سلسلے میں مزید پیش رفت متوقع ہے۔ ';
      PageElement head(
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
      PageElement txt(
        double x,
        double y,
        double width,
        double height, {
        int? background,
        String kind = 'story',
      }) => PageElement(
        id: _newId('text'),
        type: 'text',
        text: body * 7,
        x: x,
        y: y,
        width: width,
        height: height,
        fontSize: 15,
        lineHeight: 1.55,
        alignment: 'justify',
        backgroundColorValue: background,
        extra: {'kind': kind},
      );
      PageElement tag(
        double x,
        double y,
        double width,
        String text,
        int background, {
        String kind = 'baqia-tag',
        double fontSize = 18,
      }) => PageElement(
        id: _newId('banner'),
        type: 'banner',
        text: text,
        x: x,
        y: y,
        width: width,
        height: 28,
        fontSize: fontSize,
        fontWeight: 800,
        alignment: 'center',
        colorValue: 0xFFFFFFFF,
        backgroundColorValue: background,
        extra: {'kind': kind},
      );

      final mastH = h * 0.085;
      // Index stories in the top strip, left of the masthead.
      const indexHeadlines = [
        'شہری مسائل کے حل کا مطالبہ',
        'تعلیمی اداروں میں نئی سہولتیں',
        'موسم کی صورت حال، بارش کا امکان',
      ];
      var col = 2;
      for (var i = 0; i < indexHeadlines.length; i++) {
        final span = i == indexHeadlines.length - 1 ? columns - col : 1;
        page.elements.addAll([
          head(
            rtlX(col, span),
            18,
            spanW(span),
            mastH * 0.42,
            indexHeadlines[i],
            22,
            blackStrip: i == 1,
          ),
          txt(
            rtlX(col, span),
            18 + mastH * 0.46,
            spanW(span),
            mastH * 0.54,
            kind: 'index-story',
          ),
        ]);
        col += span;
      }

      final ruleY = 18 + mastH + 8;
      final leadY = ruleY + 10;
      final leadHeadH = h * 0.088;
      page.elements.addAll([
        PageElement(
          id: _newId('line'),
          type: 'line',
          x: _margin,
          y: ruleY,
          width: contentW,
          height: 4,
          colorValue: 0xFF111111,
        ),
        head(
          rtlX(0, 4),
          leadY,
          spanW(4),
          leadHeadH,
          'شہر کی ترقی کے لیے بڑے منصوبے کا اعلان',
          58,
        ),
        tag(
          rtlX(4, 2),
          leadY,
          spanW(2),
          'اہم نکات',
          0xFF14532D,
          kind: 'key-points',
          fontSize: 22,
        ),
        txt(
          rtlX(4, 2),
          leadY + 34,
          spanW(2),
          leadHeadH - 34,
          background: 0xFFF1F3F6,
          kind: 'key-points',
        ),
      ]);

      final deckY = leadY + leadHeadH + 6;
      final leadBodyY = deckY + 42;
      final leadBodyH = h * 0.185;
      page.elements.addAll([
        tag(
          _margin,
          deckY,
          contentW,
          'تفصیلات اور پس منظر اندرونی صفحات پر ملاحظہ فرمائیں',
          0xFF111111,
          kind: 'deck',
          fontSize: 20,
        ),
        PageElement(
          id: _newId('image'),
          type: 'image',
          text: 'اہم تصویر',
          x: rtlX(3, 3),
          y: leadBodyY,
          width: spanW(3),
          height: leadBodyH - 26,
          alignment: 'center',
          textDirection: 'ltr',
          extra: {'kind': 'photo'},
        ),
        txt(
          rtlX(3, 3),
          leadBodyY + leadBodyH - 24,
          spanW(3),
          24,
          kind: 'caption',
        ),
        for (var c = 0; c < 3; c++)
          txt(rtlX(c, 1), leadBodyY, colW, leadBodyH, kind: 'lead'),
        tag(
          _margin,
          leadBodyY + leadBodyH + 4,
          spanW(2),
          'بقیہ: صفحہ ۲',
          0xFF111111,
        ),
      ]);

      // Story modules filling the rest of the page.
      final modulesY = leadBodyY + leadBodyH + 40;
      final modulesBottom = h - 100;
      const rows = 3;
      final rowH = (modulesBottom - modulesY) / rows;
      const patterns = [
        [2, 2, 2],
        [3, 3],
        [2, 4],
      ];
      const moduleHeadlines = [
        'صحت کے شعبے میں بہتری کے لیے اہم اجلاس',
        'کھیلوں کے مقابلے میں نوجوان نمایاں',
        'کاروباری برادری نے پالیسی کا خیرمقدم کیا',
        'سڑکوں کی مرمت کا کام تیزی سے جاری',
        'ثقافتی پروگرام میں بھرپور شرکت',
        'زرعی شعبے کے لیے خصوصی پیکیج',
        'عوامی مقامات پر صفائی مہم کا آغاز',
      ];
      var moduleIndex = 0;
      for (var row = 0; row < rows; row++) {
        final y = modulesY + row * rowH;
        page.elements.add(
          PageElement(
            id: _newId('line'),
            type: 'line',
            x: _margin,
            y: y,
            width: contentW,
            height: 2,
            colorValue: 0xFF111111,
          ),
        );
        var c = 0;
        for (final span in patterns[row]) {
          final x = rtlX(c, span);
          final bw = spanW(span);
          final innerY = y + 8;
          final innerH = rowH - 16;
          moduleIndex++;
          if (row == 1 && c == 0) {
            page.elements.addAll([
              tag(
                x,
                innerY,
                bw,
                'اشتہار کی جگہ',
                0xFF14532D,
                kind: 'ad',
                fontSize: 34,
              ),
              txt(
                x,
                innerY + 36,
                bw,
                innerH - 36,
                background: 0xFFFFF8E1,
                kind: 'ad',
              ),
            ]);
            // Stretch the ad banner over most of the module.
            page.elements[page.elements.length - 2].height = innerH * 0.6;
            page.elements.last
              ..y = innerY + innerH * 0.64
              ..height = innerH * 0.36;
          } else {
            final headH = innerH * 0.24;
            page.elements.add(
              head(
                x,
                innerY,
                bw,
                headH,
                moduleHeadlines[(moduleIndex - 1) % moduleHeadlines.length],
                span >= 3 ? 32 : 28,
                blackStrip: moduleIndex % 4 == 0,
              ),
            );
            var cursorY = innerY + headH + 4;
            if (span >= 2 && moduleIndex.isOdd) {
              final photoH = innerH * 0.38;
              page.elements.add(
                PageElement(
                  id: _newId('image'),
                  type: 'image',
                  text: 'تصویر: نمائندہ نگراں',
                  x: x,
                  y: cursorY,
                  width: bw,
                  height: photoH - 18,
                  alignment: 'center',
                  textDirection: 'ltr',
                  extra: {'kind': 'photo'},
                ),
              );
              cursorY += photoH;
            }
            page.elements.addAll([
              txt(x, cursorY, bw, innerY + innerH - 26 - cursorY),
              tag(
                x,
                innerY + innerH - 24,
                colW + 30,
                'بقیہ نمبر ${moduleIndex + 1}',
                0xFF111111,
                fontSize: 16,
              ),
            ]);
            page.elements.last.height = 24;
          }
          c += span;
        }
      }
      page.elements.add(
        tag(
          _margin,
          h - 90,
          contentW,
          'روزنامہ نگراں • عوام کی آواز',
          0xFF14532D,
          kind: 'footer-banner',
          fontSize: 24,
        )..height = 36,
      );
    }
  }

  // ---- undo / redo -------------------------------------------------------

  _Snapshot _takeSnapshot() => _Snapshot(
    _pageIndex,
    _page.width,
    _page.height,
    _page.elements.map((e) => PageElement.fromJson(e.toJson())).toList(),
    Map<String, dynamic>.of(_page.extra),
  );

  void _pushUndo() {
    _undoStack.add(_takeSnapshot());
    if (_undoStack.length > 50) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _restore(_Snapshot snap) {
    _pageIndex = snap.pageIndex.clamp(0, _project.pages.length - 1);
    _page.width = snap.width;
    _page.height = snap.height;
    _page.elements = snap.elements;
    _page.extra = Map<String, dynamic>.of(snap.pageExtra);
    if (_selected != null && !_page.elements.contains(_selected)) {
      _selectedId = null;
    }
    _multiIds.removeWhere((id) => !_page.elements.any((e) => e.id == id));
    _project.touch();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    setState(() {
      _redoStack.add(_takeSnapshot());
      _restore(_undoStack.removeLast());
    });
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    setState(() {
      _undoStack.add(_takeSnapshot());
      _restore(_redoStack.removeLast());
    });
  }

  // ---- page setup --------------------------------------------------------

  /// Applies page units [newW]x[newH]: elements clamped inside the
  /// new page (never deleted), stale size extra keys cleared, undo
  /// restores the old size.
  void _applyPageUnits(double newW, double newH) {
    if ((newW - _page.width).abs() < 0.5 && (newH - _page.height).abs() < 0.5) {
      return;
    }
    setState(() {
      _pushUndo();
      _page.width = newW;
      _page.height = newH;
      _page.extra.remove('pageSizeId');
      _page.extra.remove('pageWidthMm');
      _page.extra.remove('pageHeightMm');
      for (final e in _page.elements) {
        e.width = math.min(e.width, math.max(40, newW - 16));
        e.height = math.min(e.height, math.max(24, newH - 16));
        e.x = e.x.clamp(0, math.max(0, newW - e.width));
        e.y = e.y.clamp(0, math.max(0, newH - e.height));
      }
      _project.touch();
    });
  }

  void _setPagePreset(PageSizePreset preset) {
    // Keep the current orientation when switching preset.
    _applyPageUnits(
      preset.widthFor(landscape: _isLandscape),
      preset.heightFor(landscape: _isLandscape),
    );
    // Broadsheet size = 8 columns (preset chip jaisa hi).
    if (preset.id == 'broadsheet') _setColumns(ce.defaultColumnCount);
  }

  void _setOrientation({required bool landscape}) {
    if (landscape == _isLandscape) return;
    _applyPageUnits(_page.height, _page.width);
  }

  /// Custom page size dialog (mm input, clamped 50-1000 per side by
  /// [PageSizes.custom], portrait/landscape as typed).
  Future<void> _customPageSizeDialog() async {
    final wCtrl = TextEditingController(
      text: PageSizes.formatMm(_page.widthMm),
    );
    final hCtrl = TextEditingController(
      text: PageSizes.formatMm(_page.heightMm),
    );
    final result = await showDialog<PageSizePreset>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Custom page size (mm)'),
        content: Row(
          children: [
            Expanded(
              child: TextField(
                controller: wCtrl,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Width mm (50-1000)',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: hCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Height mm (50-1000)',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final w = double.tryParse(wCtrl.text.trim());
              final h = double.tryParse(hCtrl.text.trim());
              if (w == null || h == null || w <= 0 || h <= 0) {
                Navigator.pop(context);
                return;
              }
              Navigator.pop(context, PageSizes.custom(widthMm: w, heightMm: h));
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    wCtrl.dispose();
    hCtrl.dispose();
    if (result == null || !mounted) return;
    _applyPageUnits(result.width, result.height);
    _snack('Page size: Custom ${result.dimensionLabel}');
  }

  /// Size slider ka max: kam az kam 96, lekin bara headline size
  /// (auto-fit/hierarchy) slider chhoone par jump na kare.
  double _sizeSliderMax(PageElement e) =>
      math.max(96.0, (e.fontSize * 2).ceilToDouble() / 2);

  /// Body/column text elements (dense newspaper columns), captions out.
  List<PageElement> get _bodyTextElements => _page.elements
      .where(
        (e) =>
            e.type == 'text' && !_isLocked(e) && e.extra['kind'] != 'caption',
      )
      .toList();

  double get _columnTextSize {
    final bodies = _bodyTextElements;
    if (bodies.isEmpty) return 12;
    return bodies.first.fontSize.clamp(6.0, 18.0);
  }

  /// Dense column text size: one 6–18 control for every body/column
  /// text box on the page (linked columns included).
  void _setColumnTextSize(double size, {bool snapshot = true}) {
    final v = size.clamp(6.0, 18.0);
    setState(() {
      if (snapshot) _pushUndo();
      for (final e in _bodyTextElements) {
        e.fontSize = v;
      }
      _project.touch();
    });
  }

  void _setColumns(int columns) {
    if (columns == _columns) return;
    setState(() {
      _pushUndo();
      _ensureMasthead(_page);
      _masthead!.extra['columns'] = columns;
      _project.touch();
    });
  }

  void _goToPage(int index) {
    final next = index.clamp(0, _project.pages.length - 1);
    if (next == _pageIndex) return;
    setState(() {
      _pageIndex = next;
      _selectedId = null;
      _multiIds.clear();
      _ensureMasthead(_page);
    });
  }

  // ---- element operations ------------------------------------------------

  void _addElement(String type) {
    final page = _page;
    final cascade = (page.elements.length % 6) * 28.0;
    final contentW = page.width - _margin * 2;
    late final PageElement element;
    switch (type) {
      case 'image':
        element = PageElement(
          id: _newId('image'),
          type: 'image',
          text: 'Photo',
          x: _margin + cascade,
          y: 300 + cascade,
          width: contentW * 0.45,
          height: 260,
          alignment: 'center',
          textDirection: 'ltr',
        );
      case 'line':
        element = PageElement(
          id: _newId('line'),
          type: 'line',
          x: _margin,
          y: 420 + cascade,
          width: contentW,
          height: 4,
        );
      case 'banner':
        element = PageElement(
          id: _newId('banner'),
          type: 'banner',
          text: 'BREAKING NEWS',
          x: _margin,
          y: 460 + cascade,
          width: contentW,
          height: 56,
          fontSize: 30,
          fontWeight: 800,
          alignment: 'center',
          textDirection: 'ltr',
          colorValue: 0xFFFFFFFF,
          backgroundColorValue: 0xFFB71C1C,
        );
      default: // text
        element = PageElement(
          id: _newId('text'),
          type: 'text',
          text: 'Write new text here…',
          x: _margin + cascade,
          y: 320 + cascade,
          width: contentW * 0.5,
          height: 140,
          fontSize: 22,
        );
    }
    _snapAndClamp(element);
    setState(() {
      _pushUndo();
      page.elements.add(element);
      _selectedId = element.id;
      _showToolForElement(element);
      _project.touch();
    });
  }

  // ---- photo import (gallery / camera, direct in designer) -----------

  Future<String> _copyPhotoToAppStorage(String sourcePath) async {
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

  /// Gallery/Camera sheet. With [replace] the selected image box gets
  /// the new photo; otherwise a new image box is added to the page.
  Future<void> _pickPhoto({bool replace = false}) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Photo from gallery'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Photo from camera'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    try {
      final file = await ImagePicker().pickImage(source: source);
      if (file == null || !mounted) return;
      final path = await _copyPhotoToAppStorage(file.path);
      if (!mounted) return;
      final page = _page;
      final target = replace ? _selected : null;
      setState(() {
        _pushUndo();
        if (target != null && target.type == 'image') {
          target.imagePath = path;
          target.resetImageCrop();
          if (target.text == 'Photo') target.text = '';
          _selectedId = target.id;
        } else {
          final contentW = page.width - _margin * 2;
          final cascade = (page.elements.length % 6) * 28.0;
          final element = PageElement(
            id: _newId('image'),
            type: 'image',
            x: _margin + cascade,
            y: 300 + cascade,
            width: contentW * 0.45,
            height: 260,
            alignment: 'center',
            textDirection: 'ltr',
            imagePath: path,
          );
          _snapAndClamp(element);
          page.elements.add(element);
          _selectedId = element.id;
        }
        // Photo aate hi crop options khul jayein (pan/zoom/box size).
        _openTool('photo');
        _project.touch();
      });
    } catch (e) {
      _snack('Could not pick photo: $e');
    }
  }

  /// Magnetic snap to column lines/margins + safe-border clamp.
  void _snapAndClamp(PageElement e) {
    final guides = columnGuides(
      pageWidth: _page.width,
      margin: _margin,
      columns: _columns,
    );
    e.x = snapBoxX(x: e.x, width: e.width, guides: guides);
    final p = clampInsideSafeBorder(
      x: e.x,
      y: e.y,
      width: e.width,
      height: e.height,
      pageWidth: _page.width,
      pageHeight: _page.height,
      margin: _margin,
    );
    e.x = p.x;
    e.y = p.y;
  }

  bool _isLocked(PageElement e) => e.extra['locked'] == true;

  void _toggleLock() {
    final e = _selected;
    if (e == null) return;
    setState(() {
      _pushUndo();
      e.extra['locked'] = !_isLocked(e);
      _project.touch();
    });
  }

  void _duplicateSelected() {
    final e = _selected;
    if (e == null) return;
    final copy = PageElement.fromJson(e.toJson());
    // PageElement.id is final, so rebuild with a fresh id via JSON.
    final json = copy.toJson()..['id'] = _newId(e.type);
    final dup = PageElement.fromJson(json);
    dup.extra['locked'] = false;
    dup.extra.remove('linkGroup');
    dup.extra.remove('linkOrder');
    dup.extra.remove('wrap');
    dup.extra.remove('wrapPartnerId');
    dup.x = e.x + 28;
    dup.y = e.y + 28;
    _snapAndClamp(dup);
    setState(() {
      _pushUndo();
      _page.elements.add(dup);
      _selectedId = dup.id;
      _project.touch();
    });
  }

  void _deleteSelected() {
    final e = _selected;
    if (e == null || _isLocked(e)) return;
    setState(() {
      _pushUndo();
      _page.elements.remove(e);
      _selectedId = null;
      _project.touch();
    });
  }

  // ---- Corel/Word tools (designer_tools + word_features) ----------------

  void _addShape(dt.ShapeDef def) {
    final cascade = (_page.elements.length % 6) * 28.0;
    final element = dt.makeShapeElement(
      def,
      x: _margin + cascade,
      y: 360 + cascade,
    );
    element.zIndex = _page.elements.isEmpty
        ? 0
        : _page.elements.map((e) => e.zIndex).reduce(math.max) + 1;
    _snapAndClamp(element);
    setState(() {
      _pushUndo();
      _page.elements.add(element);
      _selectedId = element.id;
      _openTool('shape');
      _project.touch();
    });
  }

  /// Align: multi-selection apne box se, akela element page se.
  void _align(dt.AlignMode mode) {
    final multi = _multiElements;
    final targets = multi.length >= 2 ? multi : [?_selected];
    if (targets.isEmpty) return;
    if (targets.length == 1 && _isLocked(targets.first)) return;
    setState(() {
      _pushUndo();
      dt.alignElements(
        targets,
        mode,
        relativeTo: targets.length >= 2
            ? null
            : dt.PageRect(0, 0, _page.width, _page.height),
      );
      _project.touch();
    });
  }

  void _distribute(dt.DistributeAxis axis) {
    final multi = _multiElements;
    if (multi.length < 3) return;
    setState(() {
      _pushUndo();
      dt.distributeElements(multi, axis);
      _project.touch();
    });
  }

  void _groupSelected() {
    final multi = _multiElements;
    if (multi.length < 2) return;
    setState(() {
      _pushUndo();
      dt.groupElements(multi);
      _project.touch();
    });
    _snack('${multi.length} items grouped');
  }

  void _ungroupSelected() {
    final e = _selected;
    if (e == null) return;
    final gid = dt.groupIdOf(e);
    final targets = gid != null
        ? dt.groupMembers(_page.elements, gid)
        : _multiElements;
    if (targets.isEmpty || targets.every((el) => dt.groupIdOf(el) == null)) {
      return;
    }
    setState(() {
      _pushUndo();
      dt.ungroupElements(targets);
      _project.touch();
    });
    _snack('Ungrouped');
  }

  void _layerOp(dt.LayerOp op) {
    final e = _selected;
    if (e == null) return;
    final sorted = dt.sortedByLayer(_page.elements);
    final i = sorted.indexWhere((el) => el.id == e.id);
    final atExtreme = switch (op) {
      dt.LayerOp.bringForward || dt.LayerOp.toFront => i >= sorted.length - 1,
      dt.LayerOp.sendBackward || dt.LayerOp.toBack => i <= 0,
    };
    if (i < 0 || atExtreme) return;
    setState(() {
      _pushUndo();
      dt.reorderLayer(_page.elements, e.id, op);
      _project.touch();
    });
  }

  /// Hide/show: multi-selection chhup jati hai; akela element selected
  /// rehta hai taake isi button se wapas show ho sake. Chhupi cheez
  /// canvas/PDF mein nahi aati (visibleInLayerOrder).
  void _toggleHidden() {
    final multi = _multiElements;
    if (multi.length >= 2) {
      setState(() {
        _pushUndo();
        for (final e in multi) {
          dt.setHidden(e, true);
        }
        _multiIds.clear();
        _selectedId = null;
        _project.touch();
      });
      _snack('${multi.length} items hidden — use Show all to bring them back');
      return;
    }
    final e = _selected;
    if (e == null) return;
    setState(() {
      _pushUndo();
      dt.setHidden(e, !dt.isHidden(e));
      _project.touch();
    });
  }

  void _showAllHidden() {
    final hidden = _page.elements.where(dt.isHidden).toList();
    if (hidden.isEmpty) return;
    setState(() {
      _pushUndo();
      for (final e in hidden) {
        dt.setHidden(e, false);
      }
      _project.touch();
    });
    _snack('${hidden.length} hidden items restored');
  }

  void _applyGradientPreset(dt.GradientDef? preset) {
    final e = _selected;
    if (e == null || _isLocked(e)) return;
    setState(() {
      _pushUndo();
      dt.applyGradient(e, preset);
      _project.touch();
    });
  }

  void _copyStyle() {
    final e = _selected;
    if (e == null) return;
    setState(() => _copiedStyle = dt.extractStyle(e));
    _snack('Style copied — select another item and use Paste style');
  }

  void _pasteStyle() {
    final e = _selected;
    final style = _copiedStyle;
    if (e == null || style == null || _isLocked(e)) return;
    setState(() {
      _pushUndo();
      dt.applyStyle(e, style);
      _project.touch();
    });
  }

  /// Exact X/Y/W/H — number ya unit (120, 25mm, 2.5cm, 72pt).
  void _applyNumeric(String field, String input) {
    final e = _selected;
    if (e == null || _isLocked(e)) return;
    final v = dt.parseDimension(input);
    if (v == null) {
      _snack('Could not understand the number — write e.g. 120 or 25mm');
      return;
    }
    late dt.PlacementResult result;
    setState(() {
      _pushUndo();
      result = dt.applyNumericPlacement(
        e,
        x: field == 'x' ? v : null,
        y: field == 'y' ? v : null,
        width: field == 'w' ? v : null,
        height: field == 'h' ? v : null,
        pageWidth: _page.width,
        pageHeight: _page.height,
        margin: _margin,
      );
      _project.touch();
    });
    if (result.wasCorrected) _snack(result.corrections.join(', '));
  }

  /// Master page: peshani + tagline + date/edition line + footer page
  /// number. Date/footer text Word wale HeaderFooterGenerator se banta
  /// hai; purana masthead badal jata hai (columns mehfooz rehte hain).
  void _applyMasterPage() {
    final columns = _columns;
    setState(() {
      _pushUndo();
      _page.pageNumber = _pageIndex + 1;
      _page.elements.removeWhere(
        (e) => e.type == 'masthead' && e.extra['master'] != true,
      );
      final masters = dt.applyMaster(
        _page,
        newspaperName: _project.newspaperName,
        tagline: _project.tagline,
        dateText: wf.HeaderFooterGenerator.dateEditionText(_project),
        margin: _margin,
      );
      for (final m in masters) {
        if (m.extra['kind'] == 'peshani') m.extra['columns'] = columns;
        if (m.extra['kind'] == 'page-number') {
          m.text = wf.HeaderFooterGenerator.footerFor(
            _project,
            _pageIndex + 1,
            _project.pages.length,
          );
        }
      }
      _selectedId = null;
      _multiIds.clear();
      _project.touch();
    });
    _snack('Master page applied (masthead, date, page number)');
  }

  /// Print se pehle check: overflow, low-res photo, margin se bahar…
  Future<void> _showPreflight() async {
    final sizes = <String, (int, int)>{};
    for (final e in _page.elements) {
      if (e.type != 'image') continue;
      final path = e.imagePath;
      if (path == null || path.isEmpty) continue;
      try {
        final bytes = await File(path).readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        sizes[e.id] = (frame.image.width, frame.image.height);
        frame.image.dispose();
        codec.dispose();
      } catch (_) {
        // Photo parhi na jaye to DPI check chhor do, baqi check chale.
      }
    }
    if (!mounted) return;
    final issues = dt.preflightPage(_page, imagePixelSizes: sizes);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          AppLanguage.isUrdu ? 'چھپائی سے پہلے چیک' : 'Preflight check',
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: issues.isEmpty
              ? Text(
                  AppLanguage.isUrdu
                      ? 'کوئی مسئلہ نہیں — صفحہ چھپائی کے لیے تیار ہے۔'
                      : 'No issues — the page is ready to print.',
                )
              : ListView(
                  shrinkWrap: true,
                  children: [
                    Text(
                      AppLanguage.isUrdu
                          ? '${issues.length} مسئلے ملے:'
                          : '${issues.length} issue(s) found:',
                    ),
                    for (final issue in issues)
                      ListTile(
                        dense: true,
                        leading: Icon(
                          switch (issue.severity) {
                            dt.PreflightSeverity.error => Icons.error,
                            dt.PreflightSeverity.warning => Icons.warning_amber,
                            dt.PreflightSeverity.info => Icons.info_outline,
                          },
                          color: switch (issue.severity) {
                            dt.PreflightSeverity.error => Colors.red,
                            dt.PreflightSeverity.warning => Colors.orange,
                            dt.PreflightSeverity.info => Colors.blueGrey,
                          },
                        ),
                        title: Text(issue.displayTitle(AppLanguage.isUrdu)),
                        subtitle: Text(
                          '${issue.displayElement(AppLanguage.isUrdu)}\n'
                          '${issue.displayMessage(AppLanguage.isUrdu)}',
                        ),
                        isThreeLine: true,
                        onTap: () {
                          setState(() {
                            _selectedId = issue.elementId;
                            _openTool('layout');
                          });
                          Navigator.pop(context);
                        },
                      ),
                  ],
                ),
        ),
        actions: [
          if (issues.isNotEmpty)
            FilledButton.icon(
              onPressed: () {
                _pushUndo();
                final result = dt.autoFixPage(_page);
                _project.touch();
                Navigator.pop(context);
                setState(() {});
                _snack(
                  AppLanguage.isUrdu
                      ? 'آٹو فکس: ${result.total} مسئلے ٹھیک ہو گئے۔ خبر حذف نہیں ہوئی۔'
                      : 'Auto Fix: ${result.total} issue(s) fixed. '
                            'No news was deleted.',
                );
              },
              icon: const Icon(Icons.auto_fix_high),
              label: Text(AppLanguage.isUrdu ? 'آٹو فکس' : 'Auto Fix'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(AppLanguage.isUrdu ? 'بند کریں' : 'Close'),
          ),
        ],
      ),
    );
  }

  /// Page ki PNG/JPG tasveer: canvas RepaintBoundary se capture kar ke
  /// app ke exports folder mein save (guides/selection nahi aate).
  Future<void> _exportPageImage(wf.ExportImageFormat format) async {
    if (_exportingImage) return;
    setState(() {
      _exportingImage = true;
      _hideChromeForExport = true;
    });
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundaryContext = _canvasKey.currentContext;
      if (boundaryContext == null || !boundaryContext.mounted) {
        throw StateError('Canvas not found');
      }
      final boundary =
          boundaryContext.findRenderObject()! as RenderRepaintBoundary;
      final pixelRatio = (_page.width * 2 / boundary.size.width).clamp(
        1.0,
        4.0,
      );
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      final width = image.width;
      final height = image.height;
      image.dispose();
      if (byteData == null) throw StateError('Could not create image');
      final bytes = wf.ImageExportHelper.encodeRgba(
        width,
        height,
        byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
        format,
      );
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/exports');
      await dir.create(recursive: true);
      final name = wf.ImageExportHelper.pageFilename(
        newspaperTitle: _project.title,
        pageNumber: _pageIndex + 1,
        format: format,
        date: DateTime.now(),
      );
      final file = File('${dir.path}/$name');
      await file.writeAsBytes(bytes);
      _snack('${format.extension.toUpperCase()} saved: ${file.path}');
    } catch (err) {
      _snack('Image export failed: $err');
    } finally {
      if (mounted) {
        setState(() {
          _exportingImage = false;
          _hideChromeForExport = false;
        });
      }
    }
  }

  Future<void> _editSelectedText() async {
    final e = _selected;
    if (e == null || e.type == 'line' || _isLocked(e)) return;
    // Linked columns: editing any column edits the source story,
    // then every column/baqia reflows automatically.
    final target = e.extra['linkGroup'] == null
        ? e
        : linkedGroup(_project, e).first;
    final controller = TextEditingController(text: target.text);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(switch (e.type) {
          'masthead' => 'Masthead name',
          'banner' => 'Banner text',
          'image' => 'Photo caption',
          'headline' => 'Headline',
          'table' => 'Table (each line: cell | cell)',
          _ => 'Text',
        }),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: (e.type == 'text' || e.type == 'table') ? 8 : 2,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'Write text',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || result == target.text || !mounted) return;
    setState(() {
      _pushUndo();
      target.text = result;
      _project.touch();
    });
  }

  /// Applies a saved/built-in text style preset to the selected
  /// headline/text/banner/masthead element, so the user can build
  /// reference-style designs themselves and reuse their own presets.
  Future<void> _applyStylePreset() async {
    final e = _selected;
    if (e == null || e.type == 'line' || e.type == 'image' || _isLocked(e)) {
      return;
    }
    List<NewspaperTextStyle> custom;
    try {
      custom = await StylePresetStore.loadCustom();
    } catch (_) {
      custom = [];
    }
    if (!mounted) return;
    final preset = await showModalBottomSheet<NewspaperTextStyle>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Apply style preset',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in [...builtinTextStyles, ...custom])
                    ActionChip(
                      label: Text(p.name),
                      onPressed: () => Navigator.pop(context, p),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (preset == null || !mounted) return;
    setState(() {
      _pushUndo();
      // Keep the element's own size for body text; headlines take the
      // preset size so the design matches the chosen style.
      preset.applyTo(e, keepFontSize: e.type == 'text');
      _project.touch();
    });
  }

  // ---- one-tap layout tools (video tools) ------------------------------

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Text Wrap / Runaround: photo khabar ke andar, text gird flow.
  void _toggleWrap() {
    final e = _selected;
    if (e == null || _isLocked(e)) return;
    final partner = wrapPartner(_page, e);
    setState(() {
      _pushUndo();
      if (partner != null) {
        for (final el in [e, partner]) {
          el.extra.remove('wrap');
          el.extra.remove('wrapPartnerId');
        }
        _project.touch();
        return;
      }
      final wantImage = e.type != 'image';
      PageElement? best;
      var bestScore = double.infinity;
      for (final el in _page.elements) {
        if (el.id == e.id) continue;
        if (wantImage ? el.type != 'image' : el.type != 'text') continue;
        final dx = (el.x + el.width / 2) - (e.x + e.width / 2);
        final dy = (el.y + el.height / 2) - (e.y + e.height / 2);
        final score = dx * dx + dy * dy;
        if (score < bestScore) {
          bestScore = score;
          best = el;
        }
      }
      if (best == null) {
        _snack('Place both a photo and news text on the page first');
        return;
      }
      final photo = e.type == 'image' ? e : best;
      final textEl = e.type == 'image' ? best : e;
      for (final el in [photo, textEl]) {
        el.extra['wrap'] = true;
        el.extra['wrapOffset'] = 12.0;
      }
      photo.extra['wrapPartnerId'] = textEl.id;
      textEl.extra['wrapPartnerId'] = photo.id;
      // Photo text ke oopar rahe.
      photo.zIndex =
          _page.elements.map((el) => el.zIndex).fold(0, math.max) + 1;
      _project.touch();
    });
    if (wrapPartner(_page, e) != null) {
      _snack('Wrap ON: move the photo and text will flow around it');
    }
  }

  void _setWrapOffset(double v) {
    final e = _selected;
    if (e == null) return;
    final partner = wrapPartner(_page, e);
    setState(() {
      e.extra['wrapOffset'] = v;
      partner?.extra['wrapOffset'] = v;
      _project.touch();
    });
  }

  /// One-click column format (column_engine): khabar 2/3/4/5/6/8
  /// balanced ya fill columns mein khud baantti hai, zyada ho to
  /// baqia same columns mein next pages par tag ke saath jati hai.
  /// Pehle se linked khabar dobara format ho sakti hai.
  void _makeLinkedColumns({
    bool pushUndo = true,
    int? columns,
    ColumnFlowMode mode = ColumnFlowMode.balanced,
  }) {
    final e = _selected;
    if (e == null || e.type != 'text' || _isLocked(e)) return;
    final cols =
        columns ??
        (e.extra['columns'] as num?)?.toInt() ??
        autoColumnCount(width: e.width, fontSize: e.fontSize);
    ColumnFormatResult? result;
    setState(() {
      if (pushUndo) _pushUndo();
      result = applyColumnFormat(
        _project,
        e,
        columns: cols,
        mode: mode,
        margin: _margin,
        idFactory: _newId,
        insetOf: insetOf,
        ensurePage: _ensureMasthead,
      );
      if (result != null) _selectedId = result!.boxes.first.id;
    });
    final r = result;
    if (r == null) return;
    if (r.hasOverflow) {
      _snack('${r.columns} columns created; some text still remains');
    } else if (r.continuationPages.isNotEmpty) {
      _snack(
        '${r.columns} columns created; continuation moved to page '
        '${r.continuationPages.first + 1}',
      );
    } else {
      _snack(
        'News split into ${r.columns} '
        '${mode == ColumnFlowMode.balanced ? 'balanced ' : ''}'
        'columns',
      );
    }
  }

  /// Column count + balanced/fill chunein; aik tap par format lag
  /// jata hai aur sheet band ho jati hai.
  Future<void> _showColumnFormatSheet() async {
    final e = _selected;
    if (e == null || e.type != 'text' || _isLocked(e)) return;
    var mode = e.extra['columnFlow'] == 'fill'
        ? ColumnFlowMode.fill
        : ColumnFlowMode.balanced;
    final current = normalizeColumnCount(
      e.extra['columns'] ??
          autoColumnCount(width: e.width, fontSize: e.fontSize),
    );
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Column format — one click',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Choose columns and the news splits automatically; '
                  'any overflow goes to the next page as continuation.',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in ce.columnCountsFrontFirst)
                      ChoiceChip(
                        label: Text('$c columns'),
                        selected: c == current,
                        onSelected: (_) {
                          Navigator.pop(context);
                          _makeLinkedColumns(columns: c, mode: mode);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Balanced'),
                      selected: mode == ColumnFlowMode.balanced,
                      onSelected: (_) =>
                          setSheetState(() => mode = ColumnFlowMode.balanced),
                    ),
                    ChoiceChip(
                      label: const Text('Fill'),
                      selected: mode == ColumnFlowMode.fill,
                      onSelected: (_) =>
                          setSheetState(() => mode = ColumnFlowMode.fill),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Headline auto-fit: box ke hisaab se font size khud set.
  void _autoFitHeadline({bool pushUndo = true}) {
    final e = _selected;
    if (e == null || _isLocked(e)) return;
    if (e.type != 'headline' && e.type != 'banner' && e.type != 'masthead') {
      return;
    }
    final painter = TextPainter(
      text: TextSpan(
        text: e.text,
        style: TextStyle(
          fontFamily: e.fontFamily,
          fontFamilyFallback: const [
            'Noto Nastaliq Urdu',
            'Gulzar',
            'Noto Naskh Arabic',
          ],
          fontSize: e.fontSize,
          fontWeight:
              FontWeight.values[((e.fontWeight ~/ 100) - 1).clamp(0, 8)],
          height: e.lineHeight,
        ),
      ),
      textDirection: e.isRtl ? TextDirection.rtl : TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: double.infinity);
    if (painter.width <= 0 || painter.height <= 0) return;
    final scale = math.min(
      (e.width - 12) / painter.width,
      (e.height - 8) / painter.height,
    );
    setState(() {
      if (pushUndo) _pushUndo();
      e.fontSize = (e.fontSize * scale).clamp(10, 160);
      e.extra['autoFit'] = true;
      _project.touch();
    });
    _snack('Headline fitted to the box');
  }

  /// One-tap heading styles (CorelDRAW-style): Outline, Contour,
  /// Shadow, 3D Block, Black Bar — auto-fit ke saath.
  Future<void> _headingStyleSheet() async {
    final e = _selected;
    if (e == null || _isLocked(e)) return;
    if (e.type != 'headline' && e.type != 'banner' && e.type != 'masthead') {
      return;
    }
    final style = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Heading style (one-tap)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (value, label) in const [
                    ('normal', 'Normal black'),
                    ('outline', 'Outline'),
                    ('contour', 'Contour'),
                    ('shadow', 'Shadow'),
                    ('block3d', '3D Block'),
                    ('blackBar', 'Black Bar'),
                  ])
                    ActionChip(
                      label: Text(label),
                      onPressed: () => Navigator.pop(context, value),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (style == null || !mounted) return;
    setState(() {
      _pushUndo();
      final fs = e.fontSize;
      void setFx({
        double stroke = 0,
        int strokeColor = 0xFF000000,
        double blur = 0,
        double dx = 0,
        double dy = 0,
        int shadowColor = 0xFF000000,
      }) {
        e.extra['strokeWidth'] = stroke;
        e.extra['strokeColorValue'] = strokeColor;
        e.extra['shadowBlur'] = blur;
        e.extra['shadowDx'] = dx;
        e.extra['shadowDy'] = dy;
        e.extra['shadowColorValue'] = shadowColor;
      }

      switch (style) {
        case 'outline':
          e
            ..colorValue = 0xFFFFFFFF
            ..backgroundColorValue = null;
          setFx(stroke: fs * 0.035);
        case 'contour':
          e
            ..colorValue = 0xFFFFFFFF
            ..backgroundColorValue = null;
          setFx(
            stroke: fs * 0.07,
            blur: 1,
            dx: fs * 0.05,
            dy: fs * 0.05,
            shadowColor: 0xFF757575,
          );
        case 'shadow':
          e
            ..colorValue = 0xFF000000
            ..backgroundColorValue = null;
          setFx(
            blur: fs * 0.06,
            dx: fs * 0.045,
            dy: fs * 0.045,
            shadowColor: 0xFF9E9E9E,
          );
        case 'block3d':
          e
            ..colorValue = 0xFF000000
            ..backgroundColorValue = null;
          setFx(
            stroke: fs * 0.018,
            dx: fs * 0.09,
            dy: fs * 0.09,
            shadowColor: 0xFF616161,
          );
        case 'blackBar':
          e
            ..colorValue = 0xFFFFFFFF
            ..backgroundColorValue = 0xFF111111;
          setFx();
        default:
          e
            ..colorValue = 0xFF000000
            ..backgroundColorValue = null;
          setFx();
      }
      e.extra['headingStyle'] = style;
      e.extra['autoFit'] = true;
      _project.touch();
    });
    _autoFitHeadline(pushUndo: false);
    _snack('Heading style applied + auto-fit');
  }

  void _cycleShape() {
    final e = _selected;
    if (e == null || e.type != 'image' || _isLocked(e)) return;
    setState(() {
      _pushUndo();
      e.extra['shape'] = nextShape(shapeOf(e));
      _project.touch();
    });
    _snack(switch (shapeOf(e)) {
      'rounded' => 'Photo shape: rounded corners',
      'oval' => 'Photo shape: oval',
      _ => 'Photo shape: rectangle',
    });
  }

  void _cycleBorder() {
    final e = _selected;
    if (e == null || e.type == 'line' || _isLocked(e)) return;
    setState(() {
      _pushUndo();
      final next =
          (((e.extra['borderPreset'] as num?)?.toInt() ?? 0) + 1) %
          borderPresets.length;
      e.extra['borderPreset'] = next;
      _project.touch();
    });
    _snack('Border: ${borderPresetOf(e).name}');
  }

  void _cycleInset() {
    final e = _selected;
    if (e == null || e.type == 'line' || e.type == 'image' || _isLocked(e)) {
      return;
    }
    setState(() {
      _pushUndo();
      final cur = insetOf(e);
      e.extra['inset'] = cur < 8 ? 10.0 : (cur < 14 ? 18.0 : 4.0);
      _project.touch();
    });
  }

  void _rotateSelected(double degrees) {
    final e = _selected;
    if (e == null || _isLocked(e)) return;
    setState(() {
      _pushUndo();
      e.rotation = (e.rotation + degrees) % 360;
      _project.touch();
    });
  }

  Future<void> _addTable() async {
    final name = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Add table (one-tap)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final n in tableTemplates.keys)
                    ActionChip(
                      label: Text(n),
                      onPressed: () => Navigator.pop(context, n),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (name == null || !mounted) return;
    final page = _page;
    final contentW = page.width - _margin * 2;
    final rows = parseTableRows(tableTemplates[name]!).length;
    final element = PageElement(
      id: _newId('table'),
      type: 'table',
      text: tableTemplates[name]!,
      x: _margin + contentW * 0.45,
      y: 360,
      width: contentW * 0.55,
      height: math.max(120, rows * 44).toDouble(),
      fontSize: 20,
      alignment: 'center',
      extra: {'kind': 'table', 'tableTemplate': name},
    );
    element.x = element.x.clamp(0, math.max(0, page.width - element.width));
    element.y = element.y.clamp(0, math.max(0, page.height - element.height));
    setState(() {
      _pushUndo();
      page.elements.add(element);
      _selectedId = element.id;
      _showToolForElement(element);
      _project.touch();
    });
  }

  /// One-tap page setup presets: size + columns aik saath.
  void _applyPagePreset(PageSizePreset preset, int columns) {
    _applyPageUnits(preset.width, preset.height);
    _setColumns(columns);
    _snack('${preset.label} • $columns columns set');
  }

  /// Khabar Paste auto-design: clipboard/pasted story ->
  /// headline + sub-headline + summary + body columns, in the
  /// chosen style (featured/standard/small/breaking/highlight x
  /// single/double/multi columns x photo box/no-image).
  /// Parsing/layout lives in khabar_paste_service.dart; content is
  /// preserved word-for-word, nothing is invented or duplicated.
  Future<void> _pasteNews() async {
    String? clip;
    try {
      clip = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      clip = null;
    }
    if (!mounted) return;
    final controller = TextEditingController(text: clip ?? '');
    var options = suggestKhabarOptions(parseKhabar(clip ?? ''));
    final chosen = await showDialog<(String, KhabarPasteOptions)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          Widget chips<T>(
            String title,
            List<(T, String)> items,
            T value,
            void Function(T) onPick,
          ) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (v, label) in items)
                    ChoiceChip(
                      label: Text(label),
                      selected: value == v,
                      onSelected: (_) => setDialogState(() => onPick(v)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
          );
          return AlertDialog(
            title: const Text('News Paste — auto design'),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: controller,
                      autofocus: (clip ?? '').trim().isEmpty,
                      maxLines: 8,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText:
                            'First line headline, second sub-headline, '
                            'then summary paragraph, rest of the news…\n'
                            'Or use labels: سرخی: / ذیلی سرخی: / خلاصہ:',
                      ),
                    ),
                    const SizedBox(height: 12),
                    chips<KhabarProminence>(
                      'Rank / style',
                      const [
                        (KhabarProminence.featured, 'Featured'),
                        (KhabarProminence.standard, 'Standard'),
                        (KhabarProminence.small, 'Small'),
                        (KhabarProminence.breaking, 'Breaking'),
                        (KhabarProminence.highlight, 'Highlight'),
                      ],
                      options.prominence,
                      (v) => options = options.copyWith(prominence: v),
                    ),
                    chips<int>(
                      'Columns',
                      const [(1, 'Single'), (2, 'Double'), (3, 'Multi')],
                      options.columnCount,
                      (v) => options = options.copyWith(columns: v),
                    ),
                    chips<bool>(
                      'Photo',
                      const [(false, 'No photo'), (true, 'Photo box')],
                      options.withImage,
                      (v) => options = options.copyWith(withImage: v),
                    ),
                    const Text(
                      'Text is placed exactly as pasted — '
                      'no word changes, and the summary is not duplicated.',
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.pop(context, (controller.text, options)),
                child: const Text('Apply'),
              ),
            ],
          );
        },
      ),
    );
    // Dialog exit animation abhi TextField use karti hai; foran
    // dispose karne se "used after disposed" error aata hai.
    Future.delayed(const Duration(milliseconds: 400), controller.dispose);
    if (!mounted || chosen == null) return;
    final (raw, style) = chosen;
    final parsed = parseKhabar(raw);
    if (parsed.isEmpty) {
      _snack('Clipboard is empty — copy the news first');
      return;
    }
    final page = _page;
    final mast = _masthead;
    final topY = (mast == null
        ? page.height * 0.14
        : mast.y + mast.height + 14);
    final result = buildKhabarElements(
      parsed: parsed,
      options: style,
      pageWidth: page.width,
      pageHeight: page.height,
      margin: _margin,
      topY: topY,
      idFactory: _newId,
    );
    _pushUndo();
    setState(() {
      page.elements.addAll(result.elements);
      _selectedId =
          result.elements.where((e) => e.type == 'headline').firstOrNull?.id ??
          result.elements.firstOrNull?.id;
      _project.touch();
    });
    // Baqia: body columns se zyada text next page(s) par linked
    // continuation mein jata hai (manual Columns/Baqia jaisa hi),
    // taake koi lafz page se bahar clip na ho.
    var baqiaPage = _pageIndex;
    if (result.overflowChars > 0 && result.bodyElements.isNotEmpty) {
      final boxes = [...result.bodyElements];
      final group =
          result.linkGroup ??
          boxes.first.extra['khabarGroup']?.toString() ??
          _newId('khabar');
      // Single column bhi baqia ke liye link ho jata hai.
      for (var c = 0; c < boxes.length; c++) {
        boxes[c].extra['linkGroup'] = group;
        boxes[c].extra['linkOrder'] = c;
      }
      var order = boxes.length;
      var overflow = splitByCapacities(
        parsed.body,
        boxes.map(elementCapacity).toList(),
      ).overflow;
      var guard = 0;
      while (overflow.isNotEmpty && guard < 3) {
        guard++;
        baqiaPage++;
        while (_project.pages.length <= baqiaPage) {
          final np = _project.addPage();
          _ensureMasthead(np);
        }
        final target = _project.pages[baqiaPage];
        final colW = boxes.first.width;
        final contTop = target.height * 0.12;
        final tag = PageElement(
          id: _newId('banner'),
          type: 'banner',
          text: 'بقیہ از صفحہ ${_pageIndex + 1}',
          x: target.width - _margin - colW,
          y: contTop,
          width: colW,
          height: 30,
          fontSize: 19,
          fontWeight: 800,
          alignment: 'center',
          colorValue: 0xFFFFFFFF,
          backgroundColorValue: 0xFF111111,
          extra: {'kind': 'baqia-tag'},
        );
        final cont =
            PageElement.fromJson(boxes.first.toJson()..['id'] = _newId('text'))
              ..x = target.width - _margin - colW
              ..y = contTop + 36
              ..width = colW
              ..height = target.height * 0.6
              ..text = '';
        cont.extra['linkGroup'] = group;
        cont.extra['linkOrder'] = order++;
        target.elements.addAll([tag, cont]);
        boxes.add(cont);
        overflow = splitByCapacities(
          parsed.body,
          boxes.map(elementCapacity).toList(),
        ).overflow;
      }
      if (baqiaPage > _pageIndex) {
        page.elements.add(
          PageElement(
            id: _newId('banner'),
            type: 'banner',
            text: 'بقیہ: صفحہ ${baqiaPage + 1}',
            x: boxes.first.x,
            y: math.min(result.bottomY + 4, page.height - 34),
            width: boxes.first.width,
            height: 28,
            fontSize: 18,
            fontWeight: 800,
            alignment: 'center',
            colorValue: 0xFFFFFFFF,
            backgroundColorValue: 0xFF111111,
            extra: {'kind': 'baqia-tag'},
          ),
        );
        _project.touch();
      }
    }
    final parts = [
      if (parsed.headline.isNotEmpty) 'headline',
      if (parsed.subHeadline.isNotEmpty) 'sub-headline',
      if (parsed.summary.isNotEmpty) 'summary',
      if (parsed.body.isNotEmpty) '${style.columnCount}-column news',
      if (style.withImage) 'photo box',
    ].join(' + ');
    _snack(
      'News applied (${style.prominence.label}): $parts'
      '${baqiaPage > _pageIndex ? ' — continuation on page ${baqiaPage + 1}' : ''}'
      '${parsed.warnings.contains('missingHeadline') ? ' — no headline found, add one yourself' : ''}',
    );
  }

  // ---- headline hierarchy (darja) presets + auto layout ----------------

  /// Darja preset: Super Lead sab se bara/full-width, Lead us se
  /// chhota, Heading column-fit, Sub-head sab se chhota, Black-bar
  /// kaali patti safed text. Selected headline par lage, warna nayi
  /// headline ban jaye — one-tap.
  void _applyHierarchy(String darja) {
    final page = _page;
    final contentW = page.width - _margin * 2;
    final colW = (contentW - 10 * (_columns - 1)) / _columns;
    final spec = switch (darja) {
      'superLead' => (
        font: page.width * 0.085,
        width: contentW,
        height: page.height * 0.085,
        black: false,
        label: 'Super Lead',
      ),
      'lead' => (
        font: page.width * 0.062,
        width: colW * 4 + 30,
        height: page.height * 0.07,
        black: false,
        label: 'Lead',
      ),
      'blackBar' => (
        font: page.width * 0.045,
        width: contentW,
        height: page.height * 0.05,
        black: true,
        label: 'Black-bar headline',
      ),
      'subHead' => (
        font: page.width * 0.028,
        width: colW * 2 + 10,
        height: page.height * 0.04,
        black: false,
        label: 'Sub-head',
      ),
      _ => (
        font: page.width * 0.04,
        width: colW * 2 + 10,
        height: page.height * 0.055,
        black: false,
        label: 'Heading',
      ),
    };
    setState(() {
      _pushUndo();
      var e = _selected;
      if (e == null ||
          _isLocked(e) ||
          (e.type != 'headline' && e.type != 'text' && e.type != 'banner')) {
        e = PageElement(
          id: _newId('headline'),
          type: 'headline',
          text: 'یہاں سرخی لکھیں',
          y: page.height * 0.16,
        );
        page.elements.add(e);
        _selectedId = e.id;
      }
      e
        ..type = 'headline'
        ..width = math.min(spec.width, contentW)
        ..height = spec.height
        ..x = _margin + contentW - math.min(spec.width, contentW)
        ..fontSize = spec.font
        ..fontWeight = 800
        ..alignment = 'center'
        ..colorValue = spec.black ? 0xFFFFFFFF : 0xFF000000
        ..backgroundColorValue = spec.black ? 0xFF111111 : null;
      e.y = e.y.clamp(0, math.max(0, page.height - e.height));
      e.extra['hierarchy'] = darja;
      e.extra['autoFit'] = true;
      _project.touch();
    });
    _snack('${spec.label} applied — double-tap to write the headline');
  }

  /// Kicker (oopar chhoti label line) + deck (neeche sub-head line)
  /// selected headline ke saath ready-made.
  void _addKickerDeck() {
    final page = _page;
    setState(() {
      _pushUndo();
      var head = _selected;
      if (head == null || head.type != 'headline' || _isLocked(head)) {
        head = PageElement(
          id: _newId('headline'),
          type: 'headline',
          text: 'یہاں سرخی لکھیں',
          x: _margin,
          y: page.height * 0.2,
          width: page.width - _margin * 2,
          height: page.height * 0.07,
          fontSize: page.width * 0.055,
          fontWeight: 800,
          alignment: 'center',
          extra: {'hierarchy': 'lead', 'autoFit': true},
        );
        page.elements.add(head);
        _selectedId = head.id;
      }
      final kickerH = math.max(26.0, page.height * 0.028);
      final deckH = math.max(30.0, page.height * 0.034);
      final kicker = PageElement(
        id: _newId('banner'),
        type: 'banner',
        text: 'خاص رپورٹ',
        x: head.x + head.width * 0.35,
        y: math.max(0, head.y - kickerH - 4),
        width: head.width * 0.65,
        height: kickerH,
        fontSize: page.width * 0.024,
        fontWeight: 800,
        alignment: 'center',
        colorValue: 0xFF000000,
        backgroundColorValue: 0xFFF9A825,
        extra: {'kind': 'kicker'},
      );
      final deck = PageElement(
        id: _newId('banner'),
        type: 'banner',
        text: 'ذیلی سرخی یہاں لکھیں — تفصیلات اندرونی صفحے پر',
        x: head.x,
        y: math.min(head.y + head.height + 4, page.height - deckH),
        width: head.width,
        height: deckH,
        fontSize: page.width * 0.026,
        fontWeight: 700,
        alignment: 'center',
        colorValue: 0xFFFFFFFF,
        backgroundColorValue: 0xFF111111,
        extra: {'kind': 'deck'},
      );
      page.elements.addAll([kicker, deck]);
      _project.touch();
    });
    _snack('Kicker + deck applied');
  }

  Future<void> _hierarchySheet() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Choose news rank (one-tap)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 4),
              const Text(
                'Applies to the selected headline, otherwise creates a new one.',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (value, label) in const [
                    ('superLead', 'Super Lead — largest'),
                    ('lead', 'Lead — second largest'),
                    ('heading', 'Heading'),
                    ('subHead', 'Sub-head'),
                    ('blackBar', 'Black-bar headline'),
                    ('kickerDeck', 'Kicker + Deck'),
                    ('autoLayout', 'Front-page Auto Layout'),
                  ])
                    ActionChip(
                      label: Text(label),
                      onPressed: () => Navigator.pop(context, value),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'kickerDeck':
        _addKickerDeck();
      case 'autoLayout':
        _autoLayoutFrontPage();
      default:
        _applyHierarchy(choice);
    }
  }

  /// Front-page auto layout darje ke hisaab se: Super Lead oopar
  /// full-width, Lead us ke neeche photo ke saath, baqi headings
  /// columns mein apni khabar ke saath. Sirf jagah/size badalta hai,
  /// koi element delete nahi hota; Undo se wapas.
  void _autoLayoutFrontPage() {
    final page = _page;
    final headlines = page.elements
        .where((e) => e.type == 'headline' && !_isLocked(e))
        .toList();
    if (headlines.isEmpty) {
      _snack('Add a headline first, then set its rank (Super Lead/Lead)');
      return;
    }
    int rank(PageElement e) => switch (e.extra['hierarchy']?.toString()) {
      'superLead' => 0,
      'lead' => 1,
      'blackBar' => 2,
      'heading' => 3,
      'subHead' => 4,
      _ => 3,
    };
    headlines.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : b.fontSize.compareTo(a.fontSize);
    });
    final bodies = page.elements
        .where(
          (e) =>
              e.type == 'text' &&
              !_isLocked(e) &&
              e.extra['kind'] != 'caption' &&
              e.extra['linkGroup'] == null,
        )
        .toList();
    final photos = page.elements
        .where((e) => e.type == 'image' && !_isLocked(e))
        .toList();
    final mast = _masthead;
    final contentW = page.width - _margin * 2;
    final unit = page.height / 1123; // A4 baseline scale
    var y = (mast == null ? 110.0 : mast.y + mast.height) + 12;
    final used = <String>{if (mast != null) mast.id};
    var bodyIndex = 0;
    PageElement? nextBody() =>
        bodyIndex < bodies.length ? bodies[bodyIndex++] : null;

    setState(() {
      _pushUndo();
      // Super Lead: full width, sab se bara.
      final superLead = headlines.first;
      superLead
        ..x = _margin
        ..y = y
        ..width = contentW
        ..height = 95 * unit
        ..fontSize = page.width * 0.085
        ..extra['hierarchy'] = 'superLead'
        ..extra['autoFit'] = true;
      used.add(superLead.id);
      y += superLead.height + 8;
      final superBody = nextBody();
      if (superBody != null) {
        superBody
          ..x = _margin
          ..y = y
          ..width = contentW
          ..height = 105 * unit;
        used.add(superBody.id);
        y += superBody.height + 12;
      }
      // Lead: right side bari headline + body, left photo.
      if (headlines.length > 1) {
        final lead = headlines[1];
        final leadW = contentW * 0.64;
        final rowY = y;
        lead
          ..x = _margin + contentW - leadW
          ..y = rowY
          ..width = leadW
          ..height = 78 * unit
          ..fontSize = page.width * 0.062
          ..extra['hierarchy'] = 'lead'
          ..extra['autoFit'] = true;
        used.add(lead.id);
        final leadBody = nextBody();
        if (leadBody != null) {
          leadBody
            ..x = lead.x
            ..y = rowY + lead.height + 6
            ..width = leadW
            ..height = 120 * unit;
          used.add(leadBody.id);
        }
        if (photos.isNotEmpty) {
          final photo = photos.first;
          photo
            ..x = _margin
            ..y = rowY
            ..width = contentW - leadW - 12
            ..height = 205 * unit;
          used.add(photo.id);
        }
        y = rowY + 218 * unit;
      }
      // Baqi headings: 3 column modules, har heading ke neeche khabar.
      final rest = headlines.skip(2).toList();
      const cols = 3;
      const gutter = 10.0;
      final colW = (contentW - gutter * (cols - 1)) / cols;
      for (var i = 0; i < rest.length; i++) {
        final col = i % cols;
        final row = i ~/ cols;
        final x = _margin + contentW - (col + 1) * colW - col * gutter;
        final moduleY = y + row * 215 * unit;
        final head = rest[i];
        head
          ..x = x
          ..y = moduleY
          ..width = colW
          ..height = 58 * unit
          ..fontSize = page.width * 0.04
          ..extra['autoFit'] = true;
        used.add(head.id);
        final body = nextBody();
        if (body != null) {
          body
            ..x = x
            ..y = moduleY + head.height + 6
            ..width = colW
            ..height = 140 * unit;
          used.add(body.id);
        }
      }
      if (rest.isNotEmpty) {
        y += ((rest.length + cols - 1) ~/ cols) * 215 * unit + 8;
      }
      // Baqi sab (photo/table/banner/line) neeche saf mein, delete nahi.
      var leftoverX = _margin;
      for (final e in page.elements) {
        if (used.contains(e.id) || _isLocked(e)) continue;
        if (e.extra['kind'] == 'footer-banner') continue;
        e.width = math.min(e.width, contentW * 0.48);
        e.height = math.min(e.height, 150 * unit);
        if (leftoverX + e.width > _margin + contentW) {
          leftoverX = _margin;
          y += 158 * unit;
        }
        e
          ..x = leftoverX
          ..y = math.min(y, math.max(0, page.height - e.height - 40));
        leftoverX += e.width + 10;
      }
      _selectedId = superLead.id;
      _project.touch();
    });
    _snack('Auto layout done — Super Lead on top, Lead below, rest in columns');
  }

  // ---- build -------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _selected;
    // Android back drill-in mein ek step wapas le jata hai;
    // main tools (level 0) par normal pop.
    return PopScope(
      canPop: _toolLevel == 0 && !_menuOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          setState(() {
            if (_menuOpen) {
              _menuOpen = false;
            } else {
              _toolBack();
            }
          });
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Menu',
            onPressed: () => setState(() => _menuOpen = !_menuOpen),
            icon: const Icon(Icons.menu),
          ),
          title: const Text('Page Designer'),
          actions: [
            IconButton(
              tooltip: 'Save template',
              onPressed: () => showSaveTemplateDialog(context, _page),
              icon: const Icon(Icons.bookmark_add_outlined),
            ),
            IconButton(
              tooltip: 'PDF one-tap',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PdfExportScreen(project: _project),
                ),
              ),
              icon: const Icon(Icons.picture_as_pdf_outlined),
            ),
            IconButton(
              tooltip: 'Undo',
              onPressed: _undoStack.isEmpty ? null : _undo,
              icon: const Icon(Icons.undo),
            ),
            // Delete hamesha nazar aaye jab koi cheez select/add ho
            // (textbox/shape/photo/table/line sab); locked par
            // disabled. Undo se wapas aa jati hai.
            if (selected != null)
              IconButton(
                tooltip: 'Delete',
                onPressed: _isLocked(selected) ? null : _deleteSelected,
                icon: const Icon(Icons.delete_outline),
              ),
            IconButton(
              tooltip: 'Redo',
              onPressed: _redoStack.isEmpty ? null : _redo,
              icon: const Icon(Icons.redo),
            ),
          ],
        ),
        // Bara preview upar, neeche sirf EK drill-in line:
        // main tools -> sub-tools -> features, usi line mein.
        body: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: Container(
                    color: scheme.surfaceContainerHighest,
                    child: _buildCanvasArea(context),
                  ),
                ),
                _buildBottomLine(context, selected),
              ],
            ),
            if (_menuOpen)
              Positioned(
                top: 0,
                left: 0,
                bottom: 64,
                width: 76,
                child: _buildCurtainMenu(context),
              ),
          ],
        ),
      ),
    );
  }

  /// Hamburger tap par Photoshop/InPage jaisi bareek lambi toolbar
  /// left side par khulti hai; saare tools us ke andar ek vertical
  /// line mein hain. Tool tap karne par toolbar band ho jati hai aur
  /// us tool ke options neeche ek line mein aa jate hain.
  Widget _buildCurtainMenu(BuildContext context) {
    const tools = <(String, IconData, String)>[
      ('add', Icons.add_box_outlined, 'Add'),
      ('font', Icons.text_fields, 'Font'),
      ('photo', Icons.crop, 'Photo'),
      ('shape', Icons.category_outlined, 'Shape'),
      ('layout', Icons.dashboard_customize_outlined, 'Layout'),
      ('page', Icons.description_outlined, 'Page'),
      ('edit', Icons.edit_outlined, 'Edit'),
    ];
    return Material(
      color: _jaaniTint,
      elevation: 8,
      borderRadius: const BorderRadius.horizontal(right: Radius.circular(16)),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.horizontal(
            right: Radius.circular(16),
          ),
          border: Border.all(color: _jaaniGold, width: 1.2),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: SingleChildScrollView(
          child: Column(
            children: [
              for (final (id, icon, label) in tools)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() => _openTool(id)),
                    child: Container(
                      width: 64,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: _activeTool == id && _toolLevel > 0
                            ? _jaaniGreen
                            : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _jaaniGold),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            icon,
                            size: 24,
                            color: _activeTool == id && _toolLevel > 0
                                ? _jaaniGold
                                : _jaaniGreen,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: _activeTool == id && _toolLevel > 0
                                  ? Colors.white
                                  : _jaaniGreen,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Neeche sirf EK line (drill-in): level 0 main tools, tool tap
  /// par usi line mein sub-tools, sub-tool tap par usi line mein
  /// features. Koi scrolling panel nahi — line ke andar sirf
  /// horizontal swipe hai taake saare options ek line mein rahen.
  /// Tick aur Cross dono ek step wapas le jate hain.
  Widget _buildBottomLine(BuildContext context, PageElement? selected) {
    final scheme = Theme.of(context).colorScheme;
    void back() => setState(() {
      if (_menuOpen) {
        _menuOpen = false;
      } else {
        _toolBack();
      }
    });
    final canBack = _menuOpen || _toolLevel > 0;
    return Material(
      color: scheme.surfaceContainerLow,
      elevation: 2,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: _jaaniGold, width: 1.2),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              const SizedBox(width: 6),
              // Neeche left Cross.
              IconButton(
                tooltip: 'Cross — one step back',
                onPressed: canBack ? back : null,
                style: IconButton.styleFrom(
                  backgroundColor: _jaaniTint,
                  foregroundColor: _jaaniGreen,
                  side: const BorderSide(color: _jaaniGold),
                ),
                icon: const Icon(Icons.close),
              ),
              // Options ek hi line mein, left/right swipe.
              Expanded(
                child: _toolLevel == 0
                    ? _buildMainToolsRow(context)
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          children: _buildLineItems(context, selected),
                        ),
                      ),
              ),
              // Neeche right Tick.
              IconButton(
                tooltip: 'Tick — one step back',
                onPressed: canBack ? back : null,
                style: IconButton.styleFrom(
                  backgroundColor: _jaaniGreen,
                  foregroundColor: _jaaniGold,
                  side: const BorderSide(color: _jaaniGold),
                ),
                icon: const Icon(Icons.check),
              ),
              const SizedBox(width: 6),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMainToolsRow(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const tools = <(String, IconData, String)>[
      ('add', Icons.add_box_outlined, 'Add'),
      ('font', Icons.text_fields, 'Font'),
      ('photo', Icons.crop, 'Photo'),
      ('shape', Icons.category_outlined, 'Shape'),
      ('layout', Icons.dashboard_customize_outlined, 'Layout'),
      ('page', Icons.description_outlined, 'Page'),
      ('edit', Icons.edit_outlined, 'Edit'),
    ];
    return Row(
      children: [
        for (final (id, icon, label) in tools)
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _openTool(id)),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
                padding: const EdgeInsets.symmetric(vertical: 5),
                decoration: BoxDecoration(
                  color: _activeTool == id ? _jaaniGreen : Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _activeTool == id ? _jaaniGold : Colors.transparent,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      size: 22,
                      color: _activeTool == id
                          ? _jaaniGold
                          : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 1),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: _activeTool == id
                            ? FontWeight.w800
                            : FontWeight.w500,
                        color: _activeTool == id
                            ? Colors.white
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Group chip: tap par group ke saare features usi line mein
  /// aa jate hain (related options merged, koi option delete nahi).
  Widget _subToolChip(String id, String label, IconData icon) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ActionChip(
      avatar: Icon(icon, size: 18, color: _jaaniGreen),
      label: Text(
        label,
        style: const TextStyle(
          color: _jaaniGreen,
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
      backgroundColor: _jaaniTint,
      side: const BorderSide(color: _jaaniGold),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onPressed: () => setState(() => _openSubTool(id)),
    ),
  );

  /// Merged group ke andar section ka naam (dark green pill),
  /// taake lambi line mein har hissa saaf nazar aaye.
  Widget _groupLabel(String text) => Padding(
    padding: const EdgeInsets.only(left: 4, right: 8),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _jaaniGreen,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: _jaaniGold),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
  );

  Widget _hintItem(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  List<Widget> _buildLineItems(BuildContext context, PageElement? selected) =>
      switch (_activeTool) {
        'font' => _fontItems(context, selected),
        'photo' => _photoItems(context, selected),
        'shape' => _shapeItems(context, selected),
        'layout' => _layoutItems(context, selected),
        'page' => _pageItems(context),
        'edit' => _editItems(selected),
        _ => _addItems(),
      };

  /// Add sub-tools: tap par cheez lag jati hai aur usi ki tool ke
  /// sub-tools khul jate hain (auto-switch).
  List<Widget> _addItems() {
    if (_toolLevel == 1) {
      return [
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: _jaaniGreen,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: _pasteNews,
          icon: const Icon(Icons.content_paste_go_outlined),
          label: const Text('News Paste'),
        ),
        const SizedBox(width: 8),
        _subToolChip('contentAdd', 'Text/Photo/Table', Icons.add_box_outlined),
        _subToolChip(
          'designAdd',
          'Line/Banner',
          Icons.design_services_outlined,
        ),
        FilledButton.tonalIcon(
          onPressed: _hierarchySheet,
          icon: const Icon(Icons.format_size),
          label: const Text('Rank/Lead'),
        ),
      ];
    }
    return switch (_activeSubTool) {
      'designAdd' => [
        FilledButton.tonalIcon(
          onPressed: () => _addElement('line'),
          icon: const Icon(Icons.horizontal_rule),
          label: const Text('Line'),
        ),
        const SizedBox(width: 8),
        FilledButton.tonalIcon(
          onPressed: () => _addElement('banner'),
          icon: const Icon(Icons.campaign_outlined),
          label: const Text('Banner'),
        ),
      ],
      // 'contentAdd' (default)
      _ => [
        FilledButton.tonalIcon(
          onPressed: () => _addElement('text'),
          icon: const Icon(Icons.text_fields),
          label: const Text('Text'),
        ),
        const SizedBox(width: 8),
        FilledButton.tonalIcon(
          onPressed: () => _pickPhoto(),
          icon: const Icon(Icons.image_outlined),
          label: const Text('Image'),
        ),
        const SizedBox(width: 8),
        FilledButton.tonalIcon(
          onPressed: _addTable,
          icon: const Icon(Icons.table_chart_outlined),
          label: const Text('Table'),
        ),
      ],
    };
  }

  /// Edit line: page nav + edit/style/duplicate/lock/delete —
  /// saare purane options, ek hi line mein.
  List<Widget> _editItems(PageElement? selected) {
    final locked = selected != null && _isLocked(selected);
    final elementActions = <Widget>[
      IconButton(
        tooltip: 'Edit text',
        onPressed: selected == null || selected.type == 'line' || locked
            ? null
            : _editSelectedText,
        icon: const Icon(Icons.edit_outlined),
      ),
      IconButton(
        tooltip: 'Style preset',
        onPressed:
            selected == null ||
                selected.type == 'line' ||
                selected.type == 'image' ||
                locked
            ? null
            : _applyStylePreset,
        icon: const Icon(Icons.palette_outlined),
      ),
      IconButton(
        tooltip: 'Duplicate',
        onPressed: selected == null ? null : _duplicateSelected,
        icon: const Icon(Icons.copy_outlined),
      ),
      IconButton(
        tooltip: locked ? 'Unlock' : 'Lock',
        onPressed: selected == null ? null : _toggleLock,
        icon: Icon(locked ? Icons.lock : Icons.lock_open_outlined),
      ),
      IconButton(
        tooltip: 'Delete',
        onPressed: selected == null || locked ? null : _deleteSelected,
        icon: const Icon(Icons.delete_outline),
      ),
    ];
    if (_toolLevel == 2) {
      return [_groupLabel('Element'), ...elementActions];
    }
    return [
      IconButton(
        tooltip: 'Previous page',
        onPressed: _pageIndex > 0 ? () => _goToPage(_pageIndex - 1) : null,
        icon: const Icon(Icons.chevron_left),
      ),
      Text('Page ${_pageIndex + 1} of ${_project.pages.length}'),
      IconButton(
        tooltip: 'Next page',
        onPressed: _pageIndex < _project.pages.length - 1
            ? () => _goToPage(_pageIndex + 1)
            : null,
        icon: const Icon(Icons.chevron_right),
      ),
      const SizedBox(width: 12),
      _subToolChip('elementEdit', 'Element', Icons.tune_outlined),
    ];
  }

  /// Page sub-tools + features. Broadsheet • 8 col sab se pehle,
  /// columns mein 8 chip sab se samne, baqi counts bhi maujood.
  List<Widget> _pageItems(BuildContext context, {String? subTool}) {
    if (subTool == null && _toolLevel == 1) {
      return [
        _subToolChip('setup', 'Page setup', Icons.description_outlined),
        _subToolChip('columnsGroup', 'Columns', Icons.view_column_outlined),
        _subToolChip('output', 'Zoom/Export', Icons.ios_share_outlined),
      ];
    }
    PageSizePreset defOf(String id) => PageSizes.byId(id)!;
    return switch (subTool ?? _activeSubTool) {
      'setup' => [
        _groupLabel('Size'),
        ..._pageItems(context, subTool: 'size'),
        _groupLabel('Preset'),
        ..._pageItems(context, subTool: 'preset'),
      ],
      'columnsGroup' => [
        _groupLabel('Columns'),
        ..._pageItems(context, subTool: 'columns'),
        _groupLabel('Column text'),
        ..._pageItems(context, subTool: 'columnText'),
      ],
      'output' => [
        _groupLabel('Zoom'),
        ..._pageItems(context, subTool: 'zoom'),
        _groupLabel('Export/Check'),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ActionChip(
            avatar: const Icon(Icons.auto_stories_outlined, size: 18),
            label: const Text('Master page'),
            onPressed: _applyMasterPage,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ActionChip(
            avatar: const Icon(Icons.fact_check_outlined, size: 18),
            label: const Text('Preflight check'),
            onPressed: _showPreflight,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ActionChip(
            avatar: const Icon(Icons.image_outlined, size: 18),
            label: const Text('PNG export'),
            onPressed: _exportingImage
                ? null
                : () => _exportPageImage(wf.ExportImageFormat.png),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ActionChip(
            avatar: const Icon(Icons.photo_outlined, size: 18),
            label: const Text('JPG export'),
            onPressed: _exportingImage
                ? null
                : () => _exportPageImage(wf.ExportImageFormat.jpg),
          ),
        ),
      ],
      'preset' => [
        const Text('Preset:'),
        const SizedBox(width: 8),
        for (final (label, id, cols) in const [
          ('Broadsheet • 8 col', 'broadsheet', 8),
          ('Berliner • 6 col', 'berliner', 6),
          ('Tabloid • 5 col', 'tabloid', 5),
          ('A3 • 6 col', 'a3', 6),
          ('A3 • 4 col', 'a3', 4),
          ('A4 • 4 col', 'a4', 4),
          ('A4 • 3 col', 'a4', 3),
        ]) ...[
          ActionChip(
            label: Text(label),
            onPressed: () => _applyPagePreset(defOf(id), cols),
          ),
          const SizedBox(width: 6),
        ],
      ],
      'columns' => [
        const Text('Columns'),
        const SizedBox(width: 8),
        for (final c in ce.columnCountsFrontFirst) ...[
          ChoiceChip(
            label: Text('$c'),
            selected: _columns == c,
            onSelected: (_) => _setColumns(c),
          ),
          const SizedBox(width: 4),
        ],
      ],
      'columnText' => [
        const Icon(Icons.format_size, size: 18),
        const SizedBox(width: 6),
        const Text('Column text'),
        IconButton(
          tooltip: 'Column text smaller',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.remove_circle_outline),
          onPressed: _bodyTextElements.isEmpty
              ? null
              : () => _setColumnTextSize(_columnTextSize - 0.5),
        ),
        SizedBox(
          width: 180,
          child: Slider(
            value: _columnTextSize,
            min: 6,
            max: 18,
            divisions: 24,
            label: _columnTextSize.toStringAsFixed(1),
            onChangeStart: _bodyTextElements.isEmpty
                ? null
                : (_) {
                    if (!_columnSizeSnapshotTaken) {
                      _pushUndo();
                      _columnSizeSnapshotTaken = true;
                    }
                  },
            onChanged: _bodyTextElements.isEmpty
                ? null
                : (v) => _setColumnTextSize(v, snapshot: false),
            onChangeEnd: (_) => _columnSizeSnapshotTaken = false,
          ),
        ),
        IconButton(
          tooltip: 'Column text larger',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add_circle_outline),
          onPressed: _bodyTextElements.isEmpty
              ? null
              : () => _setColumnTextSize(_columnTextSize + 0.5),
        ),
        SizedBox(
          width: 38,
          child: Text(
            _columnTextSize.toStringAsFixed(1),
            textAlign: TextAlign.end,
          ),
        ),
      ],
      'zoom' => [
        const Icon(Icons.zoom_in, size: 20),
        SizedBox(
          width: 200,
          child: Slider(
            value: _zoom,
            min: 0.5,
            max: 2.0,
            divisions: 30,
            label: '${(_zoom * 100).round()}%',
            onChanged: (v) => setState(() => _zoom = v),
          ),
        ),
        Text('${(_zoom * 100).round()}%'),
      ],
      // 'size' (default): newspaper sizes + A3/A4 + custom mm +
      // orientation + current size label.
      _ => [
        const Text('Page size:'),
        const SizedBox(width: 8),
        for (final def in PageSizes.presets) ...[
          ChoiceChip(
            label: Text(
              '${def.label} ${PageSizes.formatMm(def.widthMm)}×'
              '${PageSizes.formatMm(def.heightMm)}',
            ),
            selected: _pageSizeId == def.id,
            onSelected: (_) => _setPagePreset(def),
          ),
          const SizedBox(width: 6),
        ],
        ChoiceChip(
          label: const Text('Custom mm…'),
          selected: _pageSizeId == 'custom',
          onSelected: (_) => _customPageSizeDialog(),
        ),
        const SizedBox(width: 12),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(
              value: false,
              icon: Icon(Icons.stay_current_portrait),
              label: Text('Portrait'),
            ),
            ButtonSegment(
              value: true,
              icon: Icon(Icons.stay_current_landscape),
              label: Text('Landscape'),
            ),
          ],
          selected: {_isLandscape},
          onSelectionChanged: (sel) => _setOrientation(landscape: sel.first),
        ),
        const SizedBox(width: 12),
        Text(_pageSizeLabel, style: Theme.of(context).textTheme.bodySmall),
      ],
    };
  }

  /// Photo sub-tools/features: box size, andar ki photo ka zoom
  /// aur pan, reset, photo badlein, shape. Photo ko box ke andar
  /// pakar kar drag karne se bhi pan hota hai, pinch zoom
  /// (crop mode _activeTool 'photo' par chalta rehta hai).
  List<Widget> _photoItems(
    BuildContext context,
    PageElement? selected, {
    String? subTool,
  }) {
    if (selected == null || selected.type != 'image') {
      return [
        _hintItem(context, 'Select a photo box on the page first'),
        const SizedBox(width: 8),
        FilledButton.icon(
          onPressed: () => _pickPhoto(),
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: const Text('Add photo'),
        ),
      ];
    }
    final e = selected;
    final locked = _isLocked(e);
    final hasPhoto = e.imagePath?.isNotEmpty ?? false;
    if (subTool == null && _toolLevel == 1) {
      return [
        const Icon(Icons.crop, size: 18),
        const SizedBox(width: 6),
        Text(
          hasPhoto
              ? 'Drag the photo to move it, pinch to zoom'
              : 'No photo in this box',
        ),
        const SizedBox(width: 10),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ActionChip(
            avatar: const Icon(Icons.photo_library_outlined, size: 18),
            label: const Text('Change photo'),
            onPressed: locked ? null : () => _pickPhoto(replace: true),
          ),
        ),
        _subToolChip('adjust', 'Adjust', Icons.tune_outlined),
        _subToolChip('photoBox', 'Box/Shape', Icons.crop_square_outlined),
      ];
    }
    void mutate(void Function() change, {bool snapshot = true}) {
      setState(() {
        if (snapshot) _pushUndo();
        change();
        _project.touch();
      });
    }

    Widget sliderItem(
      String label,
      double value,
      double min,
      double max,
      ValueChanged<double>? onChanged, {
      String? valueText,
    }) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: 86, child: Text(label)),
        SizedBox(
          width: 160,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChangeStart: onChanged == null
                ? null
                : (_) {
                    if (!_cropSnapshotTaken) {
                      _pushUndo();
                      _cropSnapshotTaken = true;
                    }
                  },
            onChanged: onChanged == null
                ? null
                : (v) => mutate(() => onChanged(v), snapshot: false),
            onChangeEnd: (_) => _cropSnapshotTaken = false,
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            valueText ?? '${value.round()}',
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
    return switch (subTool ?? _activeSubTool) {
      'adjust' => [
        _groupLabel('Photo zoom'),
        ..._photoItems(context, selected, subTool: 'zoom'),
        _groupLabel('Pan'),
        ..._photoItems(context, selected, subTool: 'pan'),
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: ActionChip(
            avatar: const Icon(Icons.restart_alt, size: 18),
            label: const Text('Reset'),
            onPressed: locked || !hasPhoto
                ? null
                : () => setState(() {
                    _pushUndo();
                    e.resetImageCrop();
                    _project.touch();
                  }),
          ),
        ),
      ],
      'photoBox' => [
        _groupLabel('Box size'),
        ..._photoItems(context, selected, subTool: 'boxSize'),
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: ActionChip(
            avatar: const Icon(Icons.circle_outlined, size: 18),
            label: const Text('Shape'),
            onPressed: locked ? null : _cycleShape,
          ),
        ),
      ],
      'zoom' => [
        sliderItem(
          'Photo zoom',
          e.imageZoom,
          1,
          4,
          locked || !hasPhoto ? null : (v) => e.imageZoom = v,
          valueText: '${e.imageZoom.toStringAsFixed(1)}x',
        ),
      ],
      'pan' => [
        sliderItem(
          'Left / Right',
          e.imageOffsetX,
          -1,
          1,
          locked || !hasPhoto ? null : (v) => e.imageOffsetX = v,
          valueText: '${(e.imageOffsetX * 100).round()}%',
        ),
        const SizedBox(width: 12),
        sliderItem(
          'Up / Down',
          e.imageOffsetY,
          -1,
          1,
          locked || !hasPhoto ? null : (v) => e.imageOffsetY = v,
          valueText: '${(e.imageOffsetY * 100).round()}%',
        ),
      ],
      // 'boxSize' (default)
      _ => [
        sliderItem(
          'Box width',
          e.width,
          40,
          math.max(41, _page.width - _margin * 2),
          locked
              ? null
              : (v) {
                  e.width = v;
                  _snapAndClamp(e);
                },
        ),
        const SizedBox(width: 12),
        sliderItem(
          'Box height',
          e.height,
          24,
          math.max(25, _page.height - _margin * 2),
          locked
              ? null
              : (v) {
                  e.height = v;
                  _snapAndClamp(e);
                },
        ),
      ],
    };
  }

  /// Shape sub-tools/features: shapes library + selected
  /// shape/line ke options (fill, outline, shadow, gradient,
  /// border, opacity, rotate, size). Text options Font mein hain.
  List<Widget> _shapeItems(
    BuildContext context,
    PageElement? selected, {
    String? subTool,
  }) {
    final e =
        (selected != null &&
            (selected.type == 'shape' || selected.type == 'line') &&
            !_isLocked(selected))
        ? selected
        : null;
    if (subTool == null && _toolLevel == 1) {
      return [
        _subToolChip('shapes', 'Shapes', Icons.category_outlined),
        if (e == null)
          _hintItem(context, 'Select a shape or add one from Shapes')
        else ...[
          _subToolChip(
            'look',
            e.type == 'line' ? 'Line style' : 'Shape/Border',
            Icons.format_color_fill_outlined,
          ),
          _subToolChip('sizeGroup', 'Size/Rotate', Icons.aspect_ratio_outlined),
          if (e.type == 'shape')
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                avatar: const Icon(Icons.text_fields, size: 18),
                label: const Text('Text style'),
                onPressed: () => setState(() => _openTool('font')),
              ),
            ),
        ],
      ];
    }
    void mutate(void Function() change, {bool snapshot = true}) {
      setState(() {
        if (snapshot) _pushUndo();
        change();
        _project.touch();
      });
    }

    const colours = <int>[
      0xFF14532D,
      0xFFB71C1C,
      0xFF111111,
      0xFFF9A825,
      0xFF1D4ED8,
      0xFFFFFFFF,
      0xFF6D28D9,
      0xFF374151,
    ];
    Widget swatch(int colour, bool isSelected, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: Color(colour),
            shape: BoxShape.circle,
            border: Border.all(
              color: isSelected
                  ? Theme.of(context).colorScheme.primary
                  : Colors.grey,
              width: isSelected ? 3 : 1,
            ),
          ),
        ),
      ),
    );
    Widget sliderItem(
      String label,
      double value,
      double min,
      double max,
      ValueChanged<double> onChanged,
    ) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label),
        SizedBox(
          width: 110,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChangeStart: (_) {
              if (!_fontPanelSnapshotTaken) {
                _pushUndo();
                _fontPanelSnapshotTaken = true;
              }
            },
            onChanged: (v) => mutate(() => onChanged(v), snapshot: false),
            onChangeEnd: (_) => _fontPanelSnapshotTaken = false,
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(value.toStringAsFixed(1), textAlign: TextAlign.end),
        ),
      ],
    );

    if ((subTool ?? _activeSubTool) == 'shapes' || e == null) {
      return [
        const Text('Shapes:'),
        const SizedBox(width: 8),
        for (final def in dt.shapesLibrary) ...[
          ActionChip(
            avatar: Icon(switch (def.kind) {
              dt.ShapeKind.rectangle => Icons.crop_square,
              dt.ShapeKind.circle => Icons.circle_outlined,
              dt.ShapeKind.star => Icons.star_outline,
              dt.ShapeKind.arrow => Icons.arrow_forward,
              dt.ShapeKind.ribbon => Icons.flag_outlined,
              dt.ShapeKind.line => Icons.horizontal_rule,
            }, size: 18),
            label: Text(def.label),
            onPressed: () => _addShape(def),
          ),
          const SizedBox(width: 6),
        ],
      ];
    }
    return switch (subTool ?? _activeSubTool) {
      'look' => [
        _groupLabel(e.type == 'line' ? 'Line colour' : 'Fill'),
        ..._shapeItems(context, selected, subTool: 'fill'),
        if (e.type == 'shape') ...[
          _groupLabel('Outline'),
          ..._shapeItems(context, selected, subTool: 'outline'),
        ],
        _groupLabel('Gradient'),
        ..._shapeItems(context, selected, subTool: 'gradient'),
        if (e.type == 'shape') ...[
          _groupLabel('Border'),
          ..._shapeItems(context, selected, subTool: 'border'),
          _groupLabel('Shadow'),
          ..._shapeItems(context, selected, subTool: 'shadow'),
        ],
      ],
      'sizeGroup' => [
        _groupLabel('Size'),
        ..._shapeItems(context, selected, subTool: 'size'),
        _groupLabel('Rotate'),
        ..._shapeItems(context, selected, subTool: 'rotate'),
        _groupLabel('Opacity'),
        ..._shapeItems(context, selected, subTool: 'opacity'),
      ],
      'fill' => [
        Text(e.type == 'line' ? 'Line colour:' : 'Fill:'),
        const SizedBox(width: 6),
        for (final c in colours)
          swatch(
            c,
            (e.type == 'line'
                    ? e.colorValue
                    : (e.backgroundColorValue ?? 0xFF14532D)) ==
                c,
            () => mutate(() {
              if (e.type == 'line') {
                e.colorValue = c;
              } else {
                e.backgroundColorValue = c;
                e.extra.remove('gradient');
              }
            }),
          ),
      ],
      'outline' => [
        const Text('Outline:'),
        const SizedBox(width: 6),
        for (final c in colours)
          swatch(c, e.colorValue == c, () => mutate(() => e.colorValue = c)),
      ],
      'size' => [
        if (e.type == 'shape')
          sliderItem(
            'Outline width',
            ((e.extra['strokeWidth'] as num?)?.toDouble() ?? 0).clamp(
              0.0,
              12.0,
            ),
            0,
            12,
            (v) => e.extra['strokeWidth'] = v,
          )
        else
          sliderItem(
            'Thickness',
            e.height.clamp(1.0, 40.0),
            1,
            40,
            (v) => e.height = v,
          ),
        sliderItem(
          'Width',
          e.width,
          40,
          math.max(41, _page.width - _margin * 2),
          (v) {
            e.width = v;
            _snapAndClamp(e);
          },
        ),
        sliderItem(
          'Height',
          e.height,
          e.type == 'line' ? 1 : 24,
          math.max(25, _page.height - _margin * 2),
          (v) {
            e.height = v;
            _snapAndClamp(e);
          },
        ),
      ],
      'gradient' => [
        const Text('Gradient:'),
        const SizedBox(width: 6),
        ChoiceChip(
          label: const Text('None'),
          selected: dt.gradientOf(e) == null,
          onSelected: (_) => _applyGradientPreset(null),
        ),
        const SizedBox(width: 6),
        for (final preset in dt.gradientPresets) ...[
          ChoiceChip(
            avatar: Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                gradient: LinearGradient(
                  colors: [for (final c in preset.colors) Color(c)],
                  stops: preset.stops,
                ),
              ),
            ),
            label: Text(preset.name),
            selected: dt.gradientOf(e)?.name == preset.name,
            onSelected: (_) => _applyGradientPreset(preset),
          ),
          const SizedBox(width: 6),
        ],
      ],
      'border' => [
        ActionChip(
          avatar: const Icon(Icons.border_all_outlined, size: 18),
          label: Text('Border: ${borderPresetOf(e).name}'),
          onPressed: _cycleBorder,
        ),
      ],
      'shadow' => [
        FilterChip(
          label: const Text('Shadow'),
          selected: ((e.extra['shadowBlur'] as num?)?.toDouble() ?? 0) > 0,
          onSelected: (on) => mutate(() {
            e.extra['shadowBlur'] = on ? 4.0 : 0.0;
            e.extra['shadowDx'] = on ? 3.0 : 0.0;
            e.extra['shadowDy'] = on ? 3.0 : 0.0;
          }),
        ),
      ],
      'rotate' => [
        ActionChip(
          avatar: const Icon(Icons.rotate_left, size: 18),
          label: const Text('-15°'),
          onPressed: () => _rotateSelected(-15),
        ),
        const SizedBox(width: 6),
        ActionChip(
          avatar: const Icon(Icons.rotate_right, size: 18),
          label: const Text('+15°'),
          onPressed: () => _rotateSelected(15),
        ),
      ],
      // 'opacity' (default)
      _ => [
        sliderItem('Opacity', dt.opacityOf(e), 0, 1, (v) {
          dt.setOpacity(e, v);
        }),
      ],
    };
  }

  /// Layout sub-tools/features: wrap, columns/baqia, border,
  /// inset, rotate, align, layer, hide, multi-select/group,
  /// opacity, gradient, copy/paste style, exact X/Y/W/H.
  List<Widget> _layoutItems(
    BuildContext context,
    PageElement? selected, {
    String? subTool,
  }) {
    final locked = selected != null && _isLocked(selected);
    final multi = _multiElements;
    final hiddenCount = _page.elements.where(dt.isHidden).length;
    final selectedHidden = selected != null && dt.isHidden(selected);
    final canWrap =
        selected != null &&
        !locked &&
        (selected.type == 'image' || selected.type == 'text');
    final wrapOn = selected != null && wrapPartner(_page, selected) != null;
    Widget chip(
      String label,
      IconData icon,
      VoidCallback? onPressed, {
      bool active = false,
    }) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FilterChip(
        avatar: Icon(icon, size: 18),
        label: Text(label),
        selected: active,
        onSelected: onPressed == null ? null : (_) => onPressed(),
      ),
    );
    if (subTool == null && _toolLevel == 1) {
      return [
        _subToolChip('arrange', 'Arrange', Icons.dashboard_customize_outlined),
        _subToolChip('boxGroup', 'Box/Style', Icons.border_all_outlined),
        _subToolChip('flow', 'Columns/Wrap', Icons.view_column_outlined),
      ];
    }
    return switch (subTool ?? _activeSubTool) {
      'arrange' => [
        _groupLabel('Align'),
        ..._layoutItems(context, selected, subTool: 'align'),
        _groupLabel('Layer'),
        ..._layoutItems(context, selected, subTool: 'layer'),
        _groupLabel('Lock/Hide'),
        chip(
          locked ? 'Unlock' : 'Lock',
          locked ? Icons.lock : Icons.lock_open_outlined,
          selected == null ? null : _toggleLock,
          active: locked,
        ),
        ..._layoutItems(context, selected, subTool: 'hide'),
        _groupLabel('Multi-select'),
        ..._layoutItems(context, selected, subTool: 'multi'),
        _groupLabel('Position'),
        ..._layoutItems(context, selected, subTool: 'position'),
      ],
      'boxGroup' => [
        _groupLabel('Border'),
        ..._layoutItems(context, selected, subTool: 'border'),
        _groupLabel('Inset'),
        ..._layoutItems(context, selected, subTool: 'inset'),
        _groupLabel('Rotate'),
        ..._layoutItems(context, selected, subTool: 'rotate'),
        _groupLabel('Opacity'),
        ..._layoutItems(context, selected, subTool: 'opacity'),
        _groupLabel('Gradient'),
        ..._layoutItems(context, selected, subTool: 'gradient'),
        _groupLabel('Style'),
        ..._layoutItems(context, selected, subTool: 'style'),
      ],
      'flow' => [
        _groupLabel('Wrap'),
        ..._layoutItems(context, selected, subTool: 'wrap'),
        _groupLabel('Columns/Continuation'),
        ..._layoutItems(context, selected, subTool: 'columns'),
      ],
      'wrap' => [
        chip(
          wrapOn ? 'Wrap OFF' : 'Photo Wrap',
          Icons.wrap_text,
          canWrap ? _toggleWrap : null,
          active: wrapOn,
        ),
        if (wrapOn) ...[
          const Text('Photo-text gap'),
          SizedBox(
            width: 160,
            child: Slider(
              value: wrapOffsetOf(selected),
              min: 0,
              max: 40,
              divisions: 20,
              label: '${wrapOffsetOf(selected).round()}',
              onChanged: locked ? null : _setWrapOffset,
            ),
          ),
        ],
      ],
      'columns' => [
        chip(
          'Columns/Continuation',
          Icons.view_column_outlined,
          selected != null && selected.type == 'text' && !locked
              ? _showColumnFormatSheet
              : null,
          active: selected?.extra['linkGroup'] != null,
        ),
      ],
      'border' => [
        chip(
          'Border',
          Icons.border_all_outlined,
          selected != null && selected.type != 'line' && !locked
              ? _cycleBorder
              : null,
          active: selected != null && borderPresetOf(selected).width > 0,
        ),
      ],
      'inset' => [
        chip(
          'Inset',
          Icons.padding_outlined,
          selected != null &&
                  selected.type != 'line' &&
                  selected.type != 'image' &&
                  !locked
              ? _cycleInset
              : null,
        ),
      ],
      'rotate' => [
        chip(
          'Rotate -15°',
          Icons.rotate_left,
          selected != null && !locked ? () => _rotateSelected(-15) : null,
        ),
        chip(
          'Rotate +15°',
          Icons.rotate_right,
          selected != null && !locked ? () => _rotateSelected(15) : null,
        ),
        if (selected != null && selected.rotation != 0)
          chip(
            'Straighten',
            Icons.straighten,
            locked ? null : () => _rotateSelected(-selected.rotation),
          ),
      ],
      'align' => [
        Text(multi.length >= 2 ? 'Align (selection):' : 'Align (page):'),
        for (final (mode, icon, tip) in const [
          (dt.AlignMode.left, Icons.align_horizontal_left, 'Left'),
          (dt.AlignMode.centerH, Icons.align_horizontal_center, 'Centre'),
          (dt.AlignMode.right, Icons.align_horizontal_right, 'Right'),
          (dt.AlignMode.top, Icons.align_vertical_top, 'Top'),
          (dt.AlignMode.middle, Icons.align_vertical_center, 'Middle'),
          (dt.AlignMode.bottom, Icons.align_vertical_bottom, 'Bottom'),
        ])
          IconButton(
            tooltip: tip,
            visualDensity: VisualDensity.compact,
            icon: Icon(icon, size: 20),
            onPressed: (multi.length >= 2 || (selected != null && !locked))
                ? () => _align(mode)
                : null,
          ),
      ],
      'layer' => [
        const Text('Layer:'),
        for (final (op, icon, tip) in const [
          (dt.LayerOp.bringForward, Icons.keyboard_arrow_up, 'Forward'),
          (dt.LayerOp.sendBackward, Icons.keyboard_arrow_down, 'Backward'),
          (dt.LayerOp.toFront, Icons.vertical_align_top, 'Bring to front'),
          (dt.LayerOp.toBack, Icons.vertical_align_bottom, 'Send to back'),
        ])
          IconButton(
            tooltip: tip,
            visualDensity: VisualDensity.compact,
            icon: Icon(icon, size: 20),
            onPressed: selected == null ? null : () => _layerOp(op),
          ),
      ],
      'hide' => [
        chip(
          selectedHidden
              ? 'Show'
              : (multi.length >= 2 ? 'Hide (${multi.length})' : 'Hide'),
          selectedHidden ? Icons.visibility : Icons.visibility_off,
          (selected != null || multi.length >= 2) ? _toggleHidden : null,
          active: selectedHidden,
        ),
        if (hiddenCount > 0)
          chip(
            'Show all ($hiddenCount)',
            Icons.visibility_outlined,
            _showAllHidden,
          ),
      ],
      'multi' => [
        chip(
          'Multi-select',
          Icons.select_all,
          () => setState(() {
            _multiSelect = !_multiSelect;
            if (_multiSelect) {
              if (selected != null) _multiIds.add(selected.id);
            } else {
              _multiIds.clear();
            }
          }),
          active: _multiSelect,
        ),
        if (_multiSelect)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              '${multi.length} selected — tap items on the page to choose',
            ),
          ),
        chip(
          'Group',
          Icons.workspaces_outline,
          multi.length >= 2 ? _groupSelected : null,
        ),
        chip(
          'Ungroup',
          Icons.call_split,
          selected != null &&
                  (dt.groupIdOf(selected) != null || multi.length >= 2)
              ? _ungroupSelected
              : null,
        ),
        chip(
          'Distribute ↔',
          Icons.horizontal_distribute,
          multi.length >= 3
              ? () => _distribute(dt.DistributeAxis.horizontal)
              : null,
        ),
        chip(
          'Distribute ↕',
          Icons.vertical_distribute,
          multi.length >= 3
              ? () => _distribute(dt.DistributeAxis.vertical)
              : null,
        ),
      ],
      'opacity' => [
        const Text('Opacity'),
        SizedBox(
          width: 180,
          child: Slider(
            value: selected == null ? 1 : dt.opacityOf(selected),
            min: 0,
            max: 1,
            divisions: 20,
            onChangeStart: selected == null || locked
                ? null
                : (_) {
                    if (!_opacitySnapshotTaken) {
                      _pushUndo();
                      _opacitySnapshotTaken = true;
                    }
                  },
            onChanged: selected == null || locked
                ? null
                : (v) => setState(() {
                    dt.setOpacity(selected, v);
                    _project.touch();
                  }),
            onChangeEnd: (_) => _opacitySnapshotTaken = false,
          ),
        ),
        Text(
          selected == null ? '—' : '${(dt.opacityOf(selected) * 100).round()}%',
        ),
      ],
      'gradient' => [
        const Text('Gradient:'),
        const SizedBox(width: 8),
        chip(
          'None',
          Icons.block,
          selected != null && !locked ? () => _applyGradientPreset(null) : null,
          active: selected != null && dt.gradientOf(selected) == null,
        ),
        for (final preset in dt.gradientPresets)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilterChip(
              avatar: Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  gradient: LinearGradient(
                    colors: [for (final c in preset.colors) Color(c)],
                    stops: preset.stops,
                  ),
                ),
              ),
              label: Text(preset.name),
              selected:
                  selected != null &&
                  dt.gradientOf(selected)?.name == preset.name,
              onSelected: selected == null || locked
                  ? null
                  : (_) => _applyGradientPreset(preset),
            ),
          ),
      ],
      'style' => [
        chip(
          'Copy style',
          Icons.format_paint_outlined,
          selected == null ? null : _copyStyle,
        ),
        chip(
          'Paste style',
          Icons.content_paste,
          selected != null && _copiedStyle != null && !locked
              ? _pasteStyle
              : null,
        ),
      ],
      // 'position' (default): exact X/Y/W/H (120 ya 25mm, Enter).
      _ =>
        selected == null
            ? [_hintItem(context, 'Select something on the page first')]
            : [
                for (final (label, field, value) in [
                  ('X', 'x', selected.x),
                  ('Y', 'y', selected.y),
                  ('W', 'w', selected.width),
                  ('H', 'h', selected.height),
                ]) ...[
                  SizedBox(
                    width: 92,
                    child: TextFormField(
                      key: ValueKey(
                        'num-${selected.id}-$field-'
                        '${value.toStringAsFixed(1)}',
                      ),
                      initialValue: value == value.roundToDouble()
                          ? '${value.round()}'
                          : value.toStringAsFixed(1),
                      enabled: !locked,
                      decoration: InputDecoration(
                        labelText: label,
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (v) => _applyNumeric(field, v),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                const Text('Write 120 or 25mm and press Enter'),
              ],
    };
  }

  /// Font sub-tools/features: style presets + family, size,
  /// alignment, spacing, text/BG colour, highlight, outline,
  /// shadow, border. Sab values element fields/`extra` mein save
  /// hoti hain (JSON backward-compatible); outline/shadow/border/
  /// BG PDF mein bhi waisay hi render hote hain.
  List<Widget> _fontItems(
    BuildContext context,
    PageElement? selected, {
    String? subTool,
  }) {
    const textTypes = {
      'text',
      'headline',
      'banner',
      'masthead',
      'table',
      'shape',
    };
    if (selected == null ||
        !textTypes.contains(selected.type) ||
        _isLocked(selected)) {
      return [
        _hintItem(context, 'Select a text / headline box on the page first'),
      ];
    }
    final e = selected;
    if (subTool == null && _toolLevel == 1) {
      return [
        _subToolChip('textStyle', 'Text Style', Icons.text_fields),
        _subToolChip('colourGroup', 'Colour', Icons.palette_outlined),
        _subToolChip('frameGroup', 'Border/Effects', Icons.border_all_outlined),
      ];
    }
    void mutate(void Function() change, {bool snapshot = true}) {
      setState(() {
        if (snapshot) _pushUndo();
        change();
        _project.touch();
      });
    }

    const fonts = ['Noto Nastaliq Urdu', 'Gulzar', 'Noto Naskh Arabic'];
    final allFonts = [...fonts, ..._customFonts];
    const colours = <int>[
      0xFF000000,
      0xFFB71C1C,
      0xFF14532D,
      0xFF1D4ED8,
      0xFFFFFFFF,
      0xFFB45309,
      0xFF6D28D9,
      0xFF374151,
    ];
    const bgColours = <int?>[
      null,
      0xFFFFFFFF,
      0xFF111111,
      0xFF14532D,
      0xFFB71C1C,
      0xFFF9A825,
      0xFFF1F3F6,
      0xFFFFF8E1,
      0xFF1D4ED8,
    ];
    const highlightColours = <int>[
      0xFFFFFF00,
      0xFFA7F3D0,
      0xFFFBCFE8,
      0xFFBAE6FD,
      0xFFFED7AA,
      0xFFF9A825,
    ];

    double extraNum(String key, double fallback) =>
        (e.extra[key] as num?)?.toDouble() ?? fallback;
    int extraInt(String key, int fallback) =>
        (e.extra[key] as num?)?.toInt() ?? fallback;

    final strokeWidth = extraNum('strokeWidth', 0).clamp(0.0, 10.0);
    final strokeColour = extraInt('strokeColorValue', 0xFF000000);
    final shadowBlur = extraNum('shadowBlur', 0).clamp(0.0, 12.0);
    final shadowDx = extraNum('shadowDx', 0).clamp(-10.0, 10.0);
    final shadowDy = extraNum('shadowDy', 0).clamp(-10.0, 10.0);
    final shadowColour = extraInt('shadowColorValue', 0xFF000000);
    final shadowOn = shadowBlur > 0 || shadowDx != 0 || shadowDy != 0;
    final highlightMode = e.extra['highlightMode']?.toString() ?? 'none';
    final highlightColour = extraInt('highlightColorValue', 0xFFFFFF00);
    final sizeStep = e.fontSize <= 18 ? 0.5 : 2.0;

    Widget swatch(int? colour, bool isSelected, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: colour == null ? Colors.transparent : Color(colour),
            shape: BoxShape.circle,
            border: Border.all(
              color: isSelected
                  ? Theme.of(context).colorScheme.primary
                  : Colors.grey,
              width: isSelected ? 3 : 1,
            ),
          ),
          child: colour == null
              ? const Icon(Icons.block, size: 16, color: Colors.grey)
              : null,
        ),
      ),
    );

    Widget sliderItem(
      String label,
      double value,
      double min,
      double max,
      int divisions,
      ValueChanged<double> onChanged, {
      String? valueText,
      double width = 120,
    }) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label),
        SizedBox(
          width: width,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChangeStart: (_) {
              if (!_fontPanelSnapshotTaken) {
                _pushUndo();
                _fontPanelSnapshotTaken = true;
              }
            },
            onChanged: (v) => mutate(() => onChanged(v), snapshot: false),
            onChangeEnd: (_) => _fontPanelSnapshotTaken = false,
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            valueText ?? value.toStringAsFixed(1),
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );

    return switch (subTool ?? _activeSubTool) {
      'textStyle' => [
        _groupLabel('Style'),
        ..._fontItems(context, selected, subTool: 'style'),
        _groupLabel('Size'),
        ..._fontItems(context, selected, subTool: 'size'),
        _groupLabel('Align'),
        ..._fontItems(context, selected, subTool: 'align'),
        _groupLabel('Spacing'),
        ..._fontItems(context, selected, subTool: 'spacing'),
      ],
      'colourGroup' => [
        _groupLabel('Colour'),
        ..._fontItems(context, selected, subTool: 'colour'),
        _groupLabel('Highlight'),
        ..._fontItems(context, selected, subTool: 'highlight'),
      ],
      'frameGroup' => [
        _groupLabel('Outline'),
        ..._fontItems(context, selected, subTool: 'outline'),
        _groupLabel('Shadow'),
        ..._fontItems(context, selected, subTool: 'shadow'),
        _groupLabel('Border'),
        ..._fontItems(context, selected, subTool: 'border'),
      ],
      // Style presets + font family + bold/italic/underline.
      'style' => [
        const Text('Style:'),
        const SizedBox(width: 6),
        for (final style in wf.ParagraphStyles.all.where(
          (s) => s.id != wf.ParagraphStyleId.sidebar,
        )) ...[
          ChoiceChip(
            label: Text(style.name),
            selected: e.extra['paragraphStyle'] == style.id.name,
            onSelected: (_) =>
                mutate(() => wf.ParagraphStyles.apply(style.id, e)),
          ),
          const SizedBox(width: 6),
        ],
        DropdownButton<String>(
          value: allFonts.contains(e.fontFamily) ? e.fontFamily : fonts.first,
          items: [
            for (final f in allFonts)
              DropdownMenuItem(value: f, child: Text(f)),
          ],
          onChanged: (f) {
            if (f != null) mutate(() => e.fontFamily = f);
          },
        ),
        const SizedBox(width: 6),
        FilterChip(
          label: const Text('B', style: TextStyle(fontWeight: FontWeight.w900)),
          selected: e.fontWeight >= 700,
          onSelected: (on) => mutate(() => e.fontWeight = on ? 800 : 400),
        ),
        const SizedBox(width: 6),
        FilterChip(
          label: const Text('I', style: TextStyle(fontStyle: FontStyle.italic)),
          selected: e.extra['italic'] == true,
          onSelected: (on) => mutate(() => e.extra['italic'] = on),
        ),
        const SizedBox(width: 6),
        FilterChip(
          label: const Text(
            'U',
            style: TextStyle(decoration: TextDecoration.underline),
          ),
          selected: e.extra['underline'] == true,
          onSelected: (on) => mutate(() => e.extra['underline'] = on),
        ),
      ],
      // Size (6 se dense).
      'size' => [
        const Icon(Icons.text_fields, size: 18),
        const SizedBox(width: 6),
        Text('Size ${e.fontSize.toStringAsFixed(1)}'),
        IconButton(
          tooltip: 'Size smaller',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.remove_circle_outline),
          onPressed: () =>
              mutate(() => e.fontSize = (e.fontSize - sizeStep).clamp(6, 160)),
        ),
        SizedBox(
          width: 150,
          child: Slider(
            value: e.fontSize.clamp(6, _sizeSliderMax(e)),
            min: 6,
            max: _sizeSliderMax(e),
            divisions: ((_sizeSliderMax(e) - 6) * 2).round(),
            onChangeStart: (_) {
              if (!_fontPanelSnapshotTaken) {
                _pushUndo();
                _fontPanelSnapshotTaken = true;
              }
            },
            onChanged: (v) => mutate(() => e.fontSize = v, snapshot: false),
            onChangeEnd: (_) => _fontPanelSnapshotTaken = false,
          ),
        ),
        IconButton(
          tooltip: 'Size larger',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add_circle_outline),
          onPressed: () =>
              mutate(() => e.fontSize = (e.fontSize + sizeStep).clamp(6, 160)),
        ),
      ],
      'align' => [
        for (final (align, icon) in const [
          ('right', Icons.format_align_right),
          ('center', Icons.format_align_center),
          ('left', Icons.format_align_left),
          ('justify', Icons.format_align_justify),
        ])
          IconButton(
            tooltip: align,
            visualDensity: VisualDensity.compact,
            isSelected: e.alignment == align,
            icon: Icon(icon),
            onPressed: () => mutate(() => e.alignment = align),
          ),
      ],
      'spacing' => [
        sliderItem(
          'Line',
          e.lineHeight,
          0.9,
          2.6,
          34,
          (v) => e.lineHeight = v,
          valueText: e.lineHeight.toStringAsFixed(2),
          width: 110,
        ),
        const SizedBox(width: 8),
        sliderItem(
          'Letter spacing',
          extraNum('letterSpacing', 0).clamp(-1.0, 8.0),
          -1,
          8,
          36,
          (v) => e.extra['letterSpacing'] = v,
          valueText: extraNum('letterSpacing', 0).toStringAsFixed(2),
          width: 110,
        ),
      ],
      // Text colour + box background colour.
      'colour' => [
        const Text('Text:'),
        const SizedBox(width: 6),
        for (final c in colours)
          swatch(c, e.colorValue == c, () => mutate(() => e.colorValue = c)),
        const SizedBox(width: 10),
        const Text('BG:'),
        const SizedBox(width: 6),
        for (final c in bgColours)
          swatch(
            c,
            e.backgroundColorValue == c,
            () => mutate(() {
              e.backgroundColorValue = c;
              if (e.extra['highlightMode'] == 'bg') {
                e.extra['highlightMode'] = 'none';
              }
            }),
          ),
      ],
      // Highlight: line marker ya poora box bg.
      'highlight' => [
        const Text('Highlight:'),
        const SizedBox(width: 6),
        for (final (mode, label) in const [
          ('none', 'Off'),
          ('line', 'Line'),
          ('bg', 'Box BG'),
        ]) ...[
          ChoiceChip(
            label: Text(label),
            selected: highlightMode == mode,
            onSelected: (_) => mutate(() {
              e.extra['highlightMode'] = mode;
              if (mode == 'bg') {
                e.backgroundColorValue = highlightColour;
              }
            }),
          ),
          const SizedBox(width: 6),
        ],
        for (final c in highlightColours)
          swatch(c, highlightColour == c, () {
            mutate(() {
              e.extra['highlightColorValue'] = c;
              if (highlightMode == 'none') {
                e.extra['highlightMode'] = 'line';
              } else if (highlightMode == 'bg') {
                e.backgroundColorValue = c;
              }
            });
          }),
      ],
      // Outline (stroke) width + colour.
      'outline' => [
        const Text('Outline:'),
        const SizedBox(width: 6),
        FilterChip(
          label: const Text('On'),
          selected: strokeWidth > 0,
          onSelected: (on) => mutate(
            () => e.extra['strokeWidth'] = on
                ? (strokeWidth > 0 ? strokeWidth : 1.0)
                : 0.0,
          ),
        ),
        sliderItem(
          'Width',
          strokeWidth,
          0,
          10,
          100,
          (v) => e.extra['strokeWidth'] = v,
        ),
        const SizedBox(width: 6),
        for (final c in colours)
          swatch(
            c,
            strokeColour == c,
            () => mutate(() => e.extra['strokeColorValue'] = c),
          ),
      ],
      // Shadow on/off + blur + offset X/Y + colour.
      'shadow' => [
        const Text('Shadow:'),
        const SizedBox(width: 6),
        FilterChip(
          label: const Text('On'),
          selected: shadowOn,
          onSelected: (on) => mutate(() {
            if (on) {
              e.extra['shadowBlur'] = shadowBlur > 0 ? shadowBlur : 3.0;
              e.extra['shadowDx'] = shadowDx != 0 ? shadowDx : 2.0;
              e.extra['shadowDy'] = shadowDy != 0 ? shadowDy : 2.0;
            } else {
              e.extra['shadowBlur'] = 0.0;
              e.extra['shadowDx'] = 0.0;
              e.extra['shadowDy'] = 0.0;
            }
          }),
        ),
        sliderItem(
          'Blur',
          shadowBlur,
          0,
          12,
          24,
          (v) => e.extra['shadowBlur'] = v,
          width: 100,
        ),
        sliderItem(
          'X',
          shadowDx,
          -10,
          10,
          40,
          (v) => e.extra['shadowDx'] = v,
          width: 100,
        ),
        sliderItem(
          'Y',
          shadowDy,
          -10,
          10,
          40,
          (v) => e.extra['shadowDy'] = v,
          width: 100,
        ),
        const SizedBox(width: 6),
        for (final c in colours)
          swatch(
            c,
            shadowColour == c,
            () => mutate(() => e.extra['shadowColorValue'] = c),
          ),
      ],
      // Border preset (cycle) + headline tools — default.
      _ => [
        const Text('Border:'),
        const SizedBox(width: 6),
        ActionChip(
          avatar: const Icon(Icons.border_all_outlined, size: 18),
          label: Text(borderPresetOf(e).name),
          onPressed: _cycleBorder,
        ),
        const SizedBox(width: 6),
        const Text('(tap = next border)'),
        if (e.type == 'headline' ||
            e.type == 'banner' ||
            e.type == 'masthead') ...[
          const SizedBox(width: 12),
          ActionChip(
            avatar: const Icon(Icons.fit_screen_outlined, size: 18),
            label: const Text('Headline Fit'),
            onPressed: _autoFitHeadline,
          ),
          const SizedBox(width: 6),
          ActionChip(
            avatar: const Icon(Icons.text_format_outlined, size: 18),
            label: const Text('Heading Style'),
            onPressed: _headingStyleSheet,
          ),
        ],
      ],
    };
  }

  Widget _buildCanvasArea(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final page = _page;
        final aspect = page.width / page.height;
        final fitWidth = math.min(
          constraints.maxWidth - 24,
          (constraints.maxHeight - 24) * aspect,
        );
        final canvasWidth = math.max(240.0, fitWidth) * _zoom;
        final canvasHeight = canvasWidth / aspect;
        final scale = canvasWidth / page.width;
        final physics = _interacting
            ? const NeverScrollableScrollPhysics()
            : const ClampingScrollPhysics();
        return SingleChildScrollView(
          physics: physics,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: physics,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: constraints.maxWidth,
                minHeight: constraints.maxHeight,
              ),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: _buildPageCanvas(
                    context,
                    canvasWidth,
                    canvasHeight,
                    scale,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPageCanvas(
    BuildContext context,
    double canvasWidth,
    double canvasHeight,
    double scale,
  ) {
    final page = _page;
    final hasMasterFooter = page.elements.any(
      (e) => e.extra['master'] == true && e.extra['kind'] == 'page-number',
    );
    return RepaintBoundary(
      key: _canvasKey,
      child: Material(
        color: Color(page.backgroundColorValue),
        elevation: 4,
        child: SizedBox(
          width: canvasWidth,
          height: canvasHeight,
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              // Tap empty canvas to deselect.
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() {
                    _selectedId = null;
                    _multiIds.clear();
                  }),
                ),
              ),
              // Column guides (PNG/JPG export mein nahi aate).
              if (!_hideChromeForExport)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _ColumnGuidesPainter(
                        columns: _columns,
                        pageWidth: page.width,
                        pageHeight: page.height,
                        margin: _margin,
                        scale: scale,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              // Hidden elements canvas par nahi dikhte.
              for (final element in dt.visibleInLayerOrder(page.elements))
                _buildElement(context, element, scale),
              // Fixed page-number footer (master footer ho to wohi kaafi).
              if (!_hideChromeForExport && !hasMasterFooter)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 6 * scale + 2,
                  child: IgnorePointer(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Padding(
                          padding: EdgeInsets.only(left: _margin * scale),
                          child: Text(
                            _project.title,
                            style: TextStyle(
                              fontSize: math.max(8, 15 * scale),
                              color: Colors.black54,
                            ),
                          ),
                        ),
                        Text(
                          'Page ${_pageIndex + 1} of ${_project.pages.length}',
                          style: TextStyle(
                            fontSize: math.max(8, 15 * scale),
                            color: Colors.black54,
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.only(right: _margin * scale),
                          child: Text(
                            _pageSizeShortLabel,
                            style: TextStyle(
                              fontSize: math.max(8, 15 * scale),
                              color: Colors.black54,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildElement(BuildContext context, PageElement e, double scale) {
    final isPrimary = e.id == _selectedId;
    final isSelected = _isChosen(e);
    final locked = _isLocked(e);
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
      left: e.x * scale,
      top: e.y * scale,
      width: e.width * scale,
      height: e.height * scale,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          // Doosri ungli (pinch) par snapshot flag reset na ho.
          if (_cropPointers.isEmpty) _dragSnapshotTaken = false;
          _tapDownPos = event.position;
          _tapDownId = e.id;
          _tapMoved = false;
          setState(() {
            _interacting = true;
            if (_multiSelect) {
              // Tap = select/unselect; group ke saathi saath chunte hain.
              final mates = dt.expandSelectionToGroups(_page.elements, [e]);
              if (_multiIds.contains(e.id)) {
                _multiIds.removeAll(mates.map((m) => m.id));
                _dragIds = {};
                if (_selectedId == e.id) {
                  _selectedId = _multiIds.isEmpty ? null : _multiIds.last;
                }
              } else {
                _multiIds.addAll(mates.map((m) => m.id));
                _selectedId = e.id;
                _dragIds = {..._multiIds};
              }
            } else {
              _selectedId = e.id;
              _dragIds = {e.id};
              // Tool strip pointer-up par tap confirm hone par badlegi
              // (neeche), taake drag current tool ka hi kaam kare.
            }
          });
          // Photo tool mein selected photo par ungli = crop pan/pinch,
          // box move nahi hota.
          if (!_multiSelect &&
              _activeTool == 'photo' &&
              e.type == 'image' &&
              !locked &&
              (e.imagePath?.isNotEmpty ?? false)) {
            _cropPointers[event.pointer] = event.position;
            if (_cropPointers.length == 2) {
              final pts = _cropPointers.values.toList();
              _cropPinchStartDist = (pts[0] - pts[1]).distance;
              _cropPinchStartZoom = e.imageZoom;
            }
          }
        },
        onPointerMove: (event) {
          if (_tapDownPos != null &&
              (event.position - _tapDownPos!).distance > 10) {
            _tapMoved = true;
          }
          if (locked || _resizing) return;
          if (_cropPointers.containsKey(event.pointer)) {
            if (!_dragSnapshotTaken) {
              _pushUndo();
              _dragSnapshotTaken = true;
            }
            _cropPointers[event.pointer] = event.position;
            setState(() {
              if (_cropPointers.length >= 2 && _cropPinchStartDist > 0) {
                final pts = _cropPointers.values.toList();
                final dist = (pts[0] - pts[1]).distance;
                e.imageZoom = _cropPinchStartZoom * dist / _cropPinchStartDist;
              } else {
                // Zoom 1 par pan nazar aaye is liye halka zoom khud lag jaye.
                if (e.imageZoom <= 1.001) e.imageZoom = 1.2;
                // Photo ko jis taraf kheenchein, wohi hissa nazar aaye:
                // drag right = left wala hissa, drag down = upar wala.
                final boxW = math.max(1.0, e.width * scale);
                final boxH = math.max(1.0, e.height * scale);
                e.imageOffsetX =
                    e.imageOffsetX - event.delta.dx / boxW * 2 / e.imageZoom;
                e.imageOffsetY =
                    e.imageOffsetY - event.delta.dy / boxH * 2 / e.imageZoom;
              }
            });
            return;
          }
          if (_multiSelect && _dragIds.isEmpty) return;
          if (!_dragSnapshotTaken) {
            _pushUndo();
            _dragSnapshotTaken = true;
          }
          if (_multiSelect && _dragIds.length > 1) {
            // Poora group/selection ek saath hilta hai, page ke andar.
            final members = _page.elements
                .where((el) => _dragIds.contains(el.id) && !_isLocked(el))
                .toList();
            final bounds = dt.boundsOf(members);
            if (bounds == null) return;
            var dx = event.delta.dx / scale;
            var dy = event.delta.dy / scale;
            final minDx = _margin - bounds.x;
            final maxDx = _page.width - _margin - bounds.right;
            final minDy = _margin - bounds.y;
            final maxDy = _page.height - _margin - bounds.bottom;
            dx = minDx <= maxDx ? dx.clamp(minDx, maxDx) : 0;
            dy = minDy <= maxDy ? dy.clamp(minDy, maxDy) : 0;
            setState(() => dt.moveGroup(members, dx, dy));
            return;
          }
          setState(() {
            final p = clampInsideSafeBorder(
              x: e.x + event.delta.dx / scale,
              y: e.y + event.delta.dy / scale,
              width: e.width,
              height: e.height,
              pageWidth: _page.width,
              pageHeight: _page.height,
              margin: _margin,
            );
            e.x = p.x;
            e.y = p.y;
          });
        },
        onPointerUp: (event) => setState(() {
          _cropPointers.remove(event.pointer);
          if (_cropPointers.isEmpty) _interacting = false;
          // Tap (drag nahi, resize handle nahi): element ki apni tool
          // strip khul jaye — text=Font, image=Photo, shape=Shape.
          if (!_multiSelect &&
              !_tapMoved &&
              _tapDownId == e.id &&
              _handlePointerId != event.pointer) {
            final tool = _toolForElement(e);
            if (tool != null) _openTool(tool);
          }
          if (_handlePointerId == event.pointer) _handlePointerId = null;
          _tapDownPos = null;
          _tapDownId = null;
          if (!locked && _dragSnapshotTaken) {
            if (!_multiSelect &&
                (e.type != 'image' || _activeTool != 'photo')) {
              // Chhorne par box khud column line/margin mein fit ho jata hai.
              _snapAndClamp(e);
            }
            _project.touch();
          }
        }),
        onPointerCancel: (event) => setState(() {
          _cropPointers.remove(event.pointer);
          _interacting = false;
          _tapDownPos = null;
          _tapDownId = null;
          if (_handlePointerId == event.pointer) _handlePointerId = null;
        }),
        child: GestureDetector(
          onDoubleTap: locked || _multiSelect
              ? null
              : (e.type == 'image' &&
                        (e.imagePath == null || e.imagePath!.isEmpty)
                    ? () => _pickPhoto(replace: true)
                    : _editSelectedText),
          child: Transform.rotate(
            angle: e.rotation * math.pi / 180,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      border: isSelected && !_hideChromeForExport
                          ? Border.all(color: scheme.primary, width: 1.6)
                          : null,
                    ),
                    child: Opacity(
                      opacity: dt.opacityOf(e),
                      child: _elementContent(context, e, scale),
                    ),
                  ),
                ),
                if (locked && !_hideChromeForExport)
                  Positioned(
                    top: 2,
                    right: 2,
                    child: Icon(Icons.lock, size: 14, color: scheme.primary),
                  ),
                if (isPrimary && _cropMode && !_hideChromeForExport)
                  Positioned(
                    left: 4,
                    top: 4,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.pan_tool_outlined,
                              size: 13,
                              color: Colors.white,
                            ),
                            SizedBox(width: 4),
                            Text(
                              'Move photo',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                // Resize handles: corner (dono), right (width),
                // bottom (height). Handle drag box-move/crop-pan se
                // alag hai (_resizing + _handlePointerId guard).
                if (isPrimary &&
                    !locked &&
                    !_multiSelect &&
                    !_hideChromeForExport) ...[
                  _resizeHandle(
                    e,
                    scale,
                    mode: 'width',
                    icon: Icons.swap_horiz,
                    right: -14,
                    top: e.height * scale / 2 - 14,
                  ),
                  _resizeHandle(
                    e,
                    scale,
                    mode: 'height',
                    icon: Icons.swap_vert,
                    left: e.width * scale / 2 - 14,
                    bottom: -14,
                  ),
                  _resizeHandle(
                    e,
                    scale,
                    mode: 'both',
                    icon: Icons.open_in_full,
                    right: -14,
                    bottom: -14,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Ek resize handle (mode: 'both' | 'width' | 'height').
  Widget _resizeHandle(
    PageElement e,
    double scale, {
    required String mode,
    required IconData icon,
    double? left,
    double? top,
    double? right,
    double? bottom,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          _handlePointerId = event.pointer;
          _pushUndo();
          setState(() {
            _resizing = true;
            _interacting = true;
          });
        },
        onPointerMove: (event) {
          setState(() {
            final minH =
                e.type == 'line' || dt.shapeKindOf(e) == dt.ShapeKind.line
                ? 3.0
                : 24.0;
            if (mode != 'height') {
              e.width = (e.width + event.delta.dx / scale).clamp(
                40,
                math.max(40, _page.width - _margin - e.x),
              );
            }
            if (mode != 'width') {
              e.height = (e.height + event.delta.dy / scale).clamp(
                minH,
                math.max(minH, _page.height - _margin - e.y),
              );
            }
          });
        },
        onPointerUp: (_) {
          // Resize chhorne par width column span par snap.
          if (mode != 'height') {
            e.width = snapBoxWidth(
              x: e.x,
              width: e.width,
              guides: columnGuides(
                pageWidth: _page.width,
                margin: _margin,
                columns: _columns,
              ),
            );
          }
          _snapAndClamp(e);
          _project.touch();
          setState(() {
            _resizing = false;
            _interacting = false;
          });
        },
        onPointerCancel: (_) => setState(() {
          _resizing = false;
          _interacting = false;
        }),
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: scheme.primary,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: Icon(icon, size: 14, color: scheme.onPrimary),
        ),
      ),
    );
  }

  TextAlign _textAlign(PageElement e) => switch (e.alignment) {
    'left' => TextAlign.left,
    'center' => TextAlign.center,
    'justify' => TextAlign.justify,
    _ => TextAlign.right,
  };

  /// Element style (font, colour, outline, shadow, spacing) scaled to
  /// the on-screen canvas size.
  NewspaperTextStyle _elementStyle(PageElement e, double scale) {
    final base = NewspaperTextStyle.fromElement(e, '');
    return base.copyWith(
      fontSize: math.max(7.0, e.fontSize * scale),
      letterSpacing: base.letterSpacing * scale,
      strokeWidth: base.strokeWidth * scale,
      shadowBlur: base.shadowBlur * scale,
      shadowDx: base.shadowDx * scale,
      shadowDy: base.shadowDy * scale,
    );
  }

  /// Canvas text with every bottom-strip effect: font family/style
  /// (bold/italic/underline), text colour, line highlight (marker
  /// behind each line), outline (stroke) and shadow. Box background,
  /// border and shadow/outline keys are the same ones PDF export
  /// already renders; italic/underline/highlight live in `extra`.
  Widget _styledText(
    PageElement e,
    double scale,
    String text, {
    TextAlign? align,
    int? maxLines,
    TextOverflow? overflow,
    int? colorOverride,
    int? fontWeightOverride,
  }) {
    final style = _elementStyle(e, scale);
    final italic = e.extra['italic'] == true;
    final underline = e.extra['underline'] == true;
    final highlightMode = e.extra['highlightMode']?.toString();
    final highlight = highlightMode == 'line'
        ? Color((e.extra['highlightColorValue'] as num?)?.toInt() ?? 0xFFFFFF00)
        : null;
    TextStyle ts({bool stroke = false}) => TextStyle(
      fontFamily: style.fontFamily,
      fontFamilyFallback: const [
        'Noto Nastaliq Urdu',
        'Gulzar',
        'Noto Naskh Arabic',
      ],
      fontSize: style.fontSize,
      fontWeight:
          FontWeight.values[(((fontWeightOverride ?? style.fontWeight) ~/ 100) -
                  1)
              .clamp(0, 8)],
      fontStyle: italic ? FontStyle.italic : FontStyle.normal,
      decoration: underline ? TextDecoration.underline : null,
      decorationColor: Color(colorOverride ?? style.colorValue),
      color: stroke ? null : Color(colorOverride ?? style.colorValue),
      backgroundColor: stroke ? null : highlight,
      foreground: stroke
          ? (Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = style.strokeWidth * 2
              ..color = Color(style.strokeColorValue))
          : null,
      height: style.lineHeight,
      letterSpacing: style.letterSpacing,
      shadows:
          !stroke &&
              (style.shadowBlur > 0 ||
                  style.shadowDx != 0 ||
                  style.shadowDy != 0)
          ? [
              Shadow(
                color: Color(style.shadowColorValue),
                blurRadius: style.shadowBlur,
                offset: Offset(style.shadowDx, style.shadowDy),
              ),
            ]
          : null,
    );
    final direction = e.isRtl ? TextDirection.rtl : TextDirection.ltr;
    final fill = Text(
      text,
      textAlign: align,
      maxLines: maxLines,
      overflow: overflow,
      textDirection: direction,
      style: ts(),
    );
    if (style.strokeWidth <= 0) return fill;
    return Stack(
      alignment: Alignment.center,
      children: [
        Text(
          text,
          textAlign: align,
          maxLines: maxLines,
          overflow: overflow,
          textDirection: direction,
          style: ts(stroke: true),
        ),
        fill,
      ],
    );
  }

  BoxDecoration _presetDecoration(PageElement e, double scale, {Color? color}) {
    final preset = borderPresetOf(e);
    final shape = e.type == 'image' ? shapeOf(e) : 'rect';
    // Gradient fill (photo par nahi, baqi boxon par).
    final gradientDef = e.type == 'image' ? null : dt.gradientOf(e);
    final (gdx, gdy) = gradientDef?.direction ?? (0.0, 1.0);
    return BoxDecoration(
      color: gradientDef == null ? color : null,
      gradient: gradientDef == null
          ? null
          : LinearGradient(
              begin: Alignment(-gdx, -gdy),
              end: Alignment(gdx, gdy),
              colors: [for (final c in gradientDef.colors) Color(c)],
              stops: gradientDef.stops,
            ),
      shape: shape == 'oval' ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: shape == 'rounded'
          ? BorderRadius.circular(22 * scale)
          : null,
      border: preset.width > 0
          ? Border.all(
              color: Color(preset.colorValue),
              width: math.max(1, preset.width * scale),
            )
          : null,
    );
  }

  /// Double-border preset: outer border + inner line.
  Widget _withBorder(PageElement e, double scale, Widget child) {
    final preset = borderPresetOf(e);
    if (!preset.isDouble) return child;
    return Container(
      decoration: BoxDecoration(
        border: Border.all(
          color: Color(preset.colorValue),
          width: math.max(1, 1.5 * scale),
        ),
      ),
      margin: EdgeInsets.all(5 * scale),
      child: child,
    );
  }

  Widget _tableContent(PageElement e, double scale) {
    final rows = parseTableRows(e.text);
    return Container(
      decoration: _presetDecoration(
        e,
        scale,
        color: e.backgroundColorValue == null
            ? Colors.white
            : Color(e.backgroundColorValue!),
      ),
      child: Column(
        children: [
          for (var r = 0; r < rows.length; r++)
            Expanded(
              child: Row(
                // RTL table: pehla khana right par.
                textDirection: TextDirection.rtl,
                children: [
                  for (var c = 0; c < rows[r].length; c++)
                    Expanded(
                      child: Container(
                        alignment: Alignment.center,
                        padding: EdgeInsets.symmetric(horizontal: 4 * scale),
                        decoration: BoxDecoration(
                          color: r == 0 ? const Color(0xFF14532D) : null,
                          border: Border.all(
                            color: const Color(0xFF111111),
                            width: math.max(0.6, 1.2 * scale),
                          ),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: _styledText(
                            e,
                            scale,
                            rows[r][c],
                            maxLines: 1,
                            align: TextAlign.center,
                            colorOverride: r == 0 ? 0xFFFFFFFF : null,
                            fontWeightOverride: r == 0 ? 800 : null,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _elementContent(BuildContext context, PageElement e, double scale) {
    switch (e.type) {
      case 'masthead':
        // Compact top-right masthead block: name, slogan, date/edition.
        final now = DateTime.now();
        const months = [
          'Jan',
          'Feb',
          'Mar',
          'Apr',
          'May',
          'Jun',
          'Jul',
          'Aug',
          'Sep',
          'Oct',
          'Nov',
          'Dec',
        ];
        final banner = e.extra['banner']?.toString() ?? _project.tagline;
        // Master peshani ke neeche tagline/date alag elements hain,
        // is liye box ke andar sirf naam dikhta hai.
        final dateLine = e.extra['master'] == true
            ? ''
            : [
                if (banner.isNotEmpty) banner,
                '${now.day} ${months[now.month - 1]} ${now.year}',
                if (_project.edition.isNotEmpty) _project.edition,
                if (_project.issueNumber.isNotEmpty)
                  'شمارہ ${_project.issueNumber}',
                if (_project.price.isNotEmpty) _project.price,
                _pageSizeShortLabel,
              ].join(' • ');
        final fg = Color(e.colorValue);
        return Container(
          decoration: _presetDecoration(
            e,
            scale,
            color: e.backgroundColorValue == null
                ? null
                : Color(e.backgroundColorValue!),
          ),
          padding: EdgeInsets.symmetric(
            horizontal: 10 * scale,
            vertical: 6 * scale,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: _styledText(
                  e,
                  scale,
                  e.text.isEmpty ? 'روزنامہ نگراں' : e.text,
                  maxLines: 1,
                  align: TextAlign.center,
                ),
              ),
              if (dateLine.isNotEmpty)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    dateLine,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: math.max(7, 17 * scale),
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
            ],
          ),
        );
      case 'image':
        final path = e.imagePath;
        final brightness = (e.extra['brightness'] as num?)?.toDouble() ?? 0;
        final contrast = (e.extra['contrast'] as num?)?.toDouble() ?? 1;
        final saturation = (e.extra['saturation'] as num?)?.toDouble() ?? 1;
        final quarterTurns =
            ((e.extra['quarterTurns'] as num?)?.toInt() ?? 0) % 4;
        final offset = 127.5 * (1 - contrast) + brightness * 255;
        final sat = saturation;
        final matrix = <double>[
          (0.2126 + 0.7874 * sat) * contrast,
          (0.7152 - 0.7152 * sat) * contrast,
          (0.0722 - 0.0722 * sat) * contrast,
          0,
          offset,
          (0.2126 - 0.2126 * sat) * contrast,
          (0.7152 + 0.2848 * sat) * contrast,
          (0.0722 - 0.0722 * sat) * contrast,
          0,
          offset,
          (0.2126 - 0.2126 * sat) * contrast,
          (0.7152 - 0.7152 * sat) * contrast,
          (0.0722 + 0.9278 * sat) * contrast,
          0,
          offset,
          0,
          0,
          0,
          1,
          0,
        ];
        final shape = shapeOf(e);
        final preset = borderPresetOf(e);
        Widget photoChild = path == null || path.isEmpty
            ? FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.image_outlined,
                      size: math.max(18, 64 * scale),
                      color: const Color(0xFF5B6577),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        e.text.isEmpty ? 'Add photo' : e.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: math.max(8, 17 * scale),
                          color: const Color(0xFF5B6577),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  // In-box crop: zoom + pan alignment se wohi hissa
                  // nazar aata hai jo user ne choose kiya (PDF bhi
                  // editedImageBytes mein yehi maths use karta hai).
                  ClipRect(
                    child: Transform.scale(
                      scale: e.imageZoom,
                      alignment: Alignment(e.imageOffsetX, e.imageOffsetY),
                      child: RotatedBox(
                        quarterTurns: quarterTurns,
                        child: ColorFiltered(
                          colorFilter: ColorFilter.matrix(matrix),
                          child: Image.file(
                            File(path),
                            fit: BoxFit.cover,
                            alignment: Alignment(
                              e.imageOffsetX,
                              e.imageOffsetY,
                            ),
                            errorBuilder: (_, _, _) => Center(
                              child: Icon(
                                Icons.broken_image_outlined,
                                size: math.max(18, 48 * scale),
                                color: const Color(0xFF5B6577),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (e.text.isNotEmpty)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        color: Colors.white.withValues(alpha: 0.8),
                        padding: EdgeInsets.symmetric(
                          horizontal: 6 * scale,
                          vertical: 2 * scale,
                        ),
                        child: Text(
                          e.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: math.max(8, 17 * scale),
                            fontFamily: e.fontFamily,
                            fontFamilyFallback: const [
                              'Noto Nastaliq Urdu',
                              'Gulzar',
                              'Noto Naskh Arabic',
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
        if (shape == 'oval') {
          photoChild = ClipOval(child: photoChild);
        } else if (shape == 'rounded') {
          photoChild = ClipRRect(
            borderRadius: BorderRadius.circular(22 * scale),
            child: photoChild,
          );
        }
        return Container(
          decoration: BoxDecoration(
            color: const Color(0xFFE8EAF0),
            shape: shape == 'oval' ? BoxShape.circle : BoxShape.rectangle,
            borderRadius: shape == 'rounded'
                ? BorderRadius.circular(22 * scale)
                : null,
            border: Border.all(
              color: preset.width > 0
                  ? Color(preset.colorValue)
                  : const Color(0xFF9AA3B2),
              width: preset.width > 0 ? math.max(1, preset.width * scale) : 1,
            ),
          ),
          child: photoChild,
        );
      case 'shape':
        return _withBorder(
          e,
          scale,
          Container(
            decoration: BoxDecoration(
              border: borderPresetOf(e).width > 0
                  ? Border.all(
                      color: Color(borderPresetOf(e).colorValue),
                      width: math.max(1, borderPresetOf(e).width * scale),
                    )
                  : null,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(painter: _ShapePainter(e, scale)),
                if (e.text.trim().isNotEmpty)
                  Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8 * scale),
                      child: _styledText(
                        e,
                        scale,
                        e.text,
                        align: TextAlign.center,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      case 'line':
        final lineGradient = dt.gradientOf(e);
        final (ldx, ldy) = lineGradient?.direction ?? (0.0, 1.0);
        return Align(
          alignment: Alignment.center,
          child: Container(
            height: math.max(1.5, e.height * scale),
            decoration: BoxDecoration(
              color: lineGradient == null ? Color(e.colorValue) : null,
              gradient: lineGradient == null
                  ? null
                  : LinearGradient(
                      begin: Alignment(-ldx, -ldy),
                      end: Alignment(ldx, ldy),
                      colors: [for (final c in lineGradient.colors) Color(c)],
                      stops: lineGradient.stops,
                    ),
            ),
          ),
        );
      case 'banner':
        return _withBorder(
          e,
          scale,
          Container(
            decoration: _presetDecoration(
              e,
              scale,
              color: e.backgroundColorValue == null
                  ? null
                  : Color(e.backgroundColorValue!),
            ),
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: insetOf(e) * scale),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: _styledText(
                e,
                scale,
                e.text,
                maxLines: 1,
                align: TextAlign.center,
              ),
            ),
          ),
        );
      case 'headline':
        return _withBorder(
          e,
          scale,
          Container(
            decoration: _presetDecoration(
              e,
              scale,
              color: e.backgroundColorValue == null
                  ? null
                  : Color(e.backgroundColorValue!),
            ),
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: insetOf(e) * scale),
            child: e.extra['autoFit'] == true
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _styledText(
                      e,
                      scale,
                      e.text,
                      maxLines: 1,
                      align: _textAlign(e),
                    ),
                  )
                : _styledText(e, scale, e.text, align: _textAlign(e)),
          ),
        );
      case 'table':
        return _tableContent(e, scale);
      default: // text / shape / unknown
        final shown = displayText(_project, e);
        final partner = wrapPartner(_page, e);
        final Widget body;
        if (partner != null && partner.type == 'image') {
          // Runaround: text photo ke gird bands mein flow hota hai;
          // photo move/resize ho to segments khud badal jate hain.
          final segments = wrapSegments(
            textElement: e,
            photo: partner,
            text: shown,
            offset: wrapOffsetOf(e),
          );
          body = Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              for (final seg in segments)
                Positioned(
                  left: seg.x * scale,
                  top: seg.y * scale,
                  width: seg.width * scale,
                  height: seg.height * scale,
                  child: Padding(
                    padding: EdgeInsets.all(insetOf(e) * scale),
                    child: _styledText(
                      e,
                      scale,
                      seg.text,
                      align: _textAlign(e),
                      overflow: TextOverflow.clip,
                    ),
                  ),
                ),
            ],
          );
        } else {
          body = Padding(
            padding: EdgeInsets.all(insetOf(e) * scale),
            child: _styledText(
              e,
              scale,
              shown,
              align: _textAlign(e),
              overflow: TextOverflow.clip,
            ),
          );
        }
        return _withBorder(
          e,
          scale,
          Container(
            decoration: _presetDecoration(
              e,
              scale,
              color: e.backgroundColorValue == null
                  ? null
                  : Color(e.backgroundColorValue!),
            ),
            child: Stack(
              children: [
                Positioned.fill(child: body),
                if (!_hideChromeForExport && linkedOverflow(_project, e))
                  Positioned(
                    left: 2,
                    bottom: 2,
                    child: Container(
                      color: const Color(0xFFB71C1C),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      child: const Text(
                        'بقیہ باقی ہے',
                        style: TextStyle(color: Colors.white, fontSize: 10),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
    }
  }
}

/// `type:'shape'` renderer: polygon points box mein scale, circle
/// ellipse, gradient/solid fill, stroke, shadow. Values snapshot kar
/// ke rakhta hai taake mutable element badalne par repaint ho.
class _ShapePainter extends CustomPainter {
  _ShapePainter(PageElement e, this.scale)
    : kind = dt.shapeKindOf(e) ?? dt.ShapeKind.rectangle,
      fillColor = e.backgroundColorValue ?? 0xFF14532D,
      strokeColor = e.colorValue,
      strokeWidth = (e.extra['strokeWidth'] as num?)?.toDouble() ?? 0,
      gradient = dt.gradientOf(e),
      shadowBlur = (e.extra['shadowBlur'] as num?)?.toDouble() ?? 0,
      shadowDx = (e.extra['shadowDx'] as num?)?.toDouble() ?? 0,
      shadowDy = (e.extra['shadowDy'] as num?)?.toDouble() ?? 0,
      shadowColor =
          (e.extra['shadowColorValue'] as num?)?.toInt() ?? 0x66000000;

  final dt.ShapeKind kind;
  final double scale;
  final int fillColor;
  final int strokeColor;
  final double strokeWidth;
  final dt.GradientDef? gradient;
  final double shadowBlur, shadowDx, shadowDy;
  final int shadowColor;

  @override
  void paint(Canvas canvas, Size size) {
    final def = dt.shapeDefOf(kind);
    final stroke = strokeWidth * scale;
    final inset = stroke / 2;
    final rect = Rect.fromLTWH(
      inset,
      inset,
      math.max(0, size.width - stroke),
      math.max(0, size.height - stroke),
    );
    final Path path;
    if (def.isEllipse) {
      path = Path()..addOval(rect);
    } else if (def.points.isEmpty) {
      path = Path()..addRect(rect);
    } else {
      path = Path();
      for (var i = 0; i < def.points.length; i++) {
        final (px, py) = def.points[i];
        final x = rect.left + px * rect.width;
        final y = rect.top + py * rect.height;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.close();
    }
    if (shadowBlur > 0 || shadowDx != 0 || shadowDy != 0) {
      canvas.save();
      canvas.translate(shadowDx * scale, shadowDy * scale);
      canvas.drawPath(
        path,
        Paint()
          ..color = Color(shadowColor)
          ..maskFilter = shadowBlur > 0
              ? MaskFilter.blur(BlurStyle.normal, shadowBlur * scale)
              : null,
      );
      canvas.restore();
    }
    final fill = Paint();
    final g = gradient;
    if (g != null) {
      final (dx, dy) = g.direction;
      fill.shader = LinearGradient(
        begin: Alignment(-dx, -dy),
        end: Alignment(dx, dy),
        colors: [for (final c in g.colors) Color(c)],
        stops: g.stops,
      ).createShader(rect);
    } else {
      fill.color = Color(fillColor);
    }
    canvas.drawPath(path, fill);
    if (stroke > 0) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = Color(strokeColor),
      );
    }
  }

  @override
  bool shouldRepaint(_ShapePainter old) =>
      old.kind != kind ||
      old.scale != scale ||
      old.fillColor != fillColor ||
      old.strokeColor != strokeColor ||
      old.strokeWidth != strokeWidth ||
      old.shadowBlur != shadowBlur ||
      old.shadowDx != shadowDx ||
      old.shadowDy != shadowDy ||
      old.shadowColor != shadowColor ||
      old.gradient?.colors.join(',') != gradient?.colors.join(',') ||
      old.gradient?.stops.join(',') != gradient?.stops.join(',') ||
      old.gradient?.angleDeg != gradient?.angleDeg;
}

class _ColumnGuidesPainter extends CustomPainter {
  _ColumnGuidesPainter({
    required this.columns,
    required this.pageWidth,
    required this.pageHeight,
    required this.margin,
    required this.scale,
    required this.color,
  });

  final int columns;
  final double pageWidth;
  final double pageHeight;
  final double margin;
  final double scale;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final contentW = pageWidth - margin * 2;
    final gutter = 10.0;
    final colW = (contentW - gutter * (columns - 1)) / columns;
    final top = 18 * scale;
    final bottom = (pageHeight - 48) * scale;
    final bandPaint = Paint()..color = color.withValues(alpha: 0.045);
    final linePaint = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..strokeWidth = 1;
    for (var i = 0; i < columns; i++) {
      final x = (margin + i * (colW + gutter)) * scale;
      final w = colW * scale;
      canvas.drawRect(Rect.fromLTRB(x, top, x + w, bottom), bandPaint);
      canvas.drawLine(Offset(x, top), Offset(x, bottom), linePaint);
      canvas.drawLine(Offset(x + w, top), Offset(x + w, bottom), linePaint);
    }
  }

  @override
  bool shouldRepaint(_ColumnGuidesPainter old) =>
      old.columns != columns ||
      old.pageWidth != pageWidth ||
      old.pageHeight != pageHeight ||
      old.scale != scale ||
      old.color != color;
}
