import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'pdf_export_screen.dart';

import '../models/project.dart';
import '../services/layout_tools.dart';
import '../services/snap_tools.dart';
import '../services/text_style_presets.dart';
import '../services/user_templates.dart';

/// Visual page designer for Nigraan Newspaper Studio.
///
/// Works directly on the shared [NewspaperProject] model: page size and
/// orientation live in [NewspaperPage.width]/[NewspaperPage.height]
/// (A4 = 794x1123, A3 = 1123x1587 page units), the column count and
/// template name live in the masthead element's `extra` bag, and the
/// lock flag lives in each element's `extra['locked']`.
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
  _Snapshot(this.pageIndex, this.width, this.height, this.elements);
  final int pageIndex;
  final double width;
  final double height;
  final List<PageElement> elements;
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

  /// Photo-editor layout: big preview on top, main tools row at the
  /// bottom; tapping a tool shows its options in the strip above the
  /// tools row. 'add' | 'font' | 'photo' | 'layout' | 'page' | 'edit'.
  String _activeTool = 'add';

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

  final List<_Snapshot> _undoStack = [];
  final List<_Snapshot> _redoStack = [];

  static const double _a4Short = 794;
  static const double _a4Long = 1123;
  static const double _a3Short = 1123;
  static const double _a3Long = 1587;
  static const double _margin = 24;

  NewspaperPage get _page =>
      _project.pages[_pageIndex.clamp(0, _project.pages.length - 1)];

  PageElement? get _selected {
    for (final e in _page.elements) {
      if (e.id == _selectedId) return e;
    }
    return null;
  }

  PageElement? get _masthead {
    for (final e in _page.elements) {
      if (e.type == 'masthead') return e;
    }
    return null;
  }

  bool get _isA3 => math.max(_page.width, _page.height) > 1200;
  bool get _isLandscape => _page.width > _page.height;
  int get _columns =>
      ((_masthead?.extra['columns'] as num?)?.toInt() ?? 6).clamp(2, 6);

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
    _ensureMasthead(_page, seedIfEmpty: true);
    CustomFontService.loadAll()
        .then((_) => CustomFontService.families())
        .then((families) {
          if (mounted) setState(() => _customFonts = families);
        })
        .catchError((_) {});
  }

  /// Masthead block at the top-right, like a traditional Urdu daily.
  PageElement _makeMasthead(NewspaperPage page) {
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
      extra: {'columns': 6, 'banner': 'عوام کی آواز'},
    );
  }

  void _ensureMasthead(NewspaperPage page, {bool seedIfEmpty = false}) {
    final hasMasthead = page.elements.any((e) => e.type == 'masthead');
    if (!hasMasthead) {
      page.elements.insert(0, _makeMasthead(page));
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
    if (_selected != null && !_page.elements.contains(_selected)) {
      _selectedId = null;
    }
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

  void _setPageSize({required bool a3, required bool landscape}) {
    final short = a3 ? _a3Short : _a4Short;
    final long = a3 ? _a3Long : _a4Long;
    final newW = landscape ? long : short;
    final newH = landscape ? short : long;
    if (newW == _page.width && newH == _page.height) return;
    setState(() {
      _pushUndo();
      _page.width = newW;
      _page.height = newH;
      for (final e in _page.elements) {
        e.width = math.min(e.width, newW - 16);
        e.height = math.min(e.height, newH - 16);
        e.x = e.x.clamp(0, math.max(0, newW - e.width));
        e.y = e.y.clamp(0, math.max(0, newH - e.height));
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
          text: 'Naya text yahan likhen…',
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
              title: const Text('Gallery se photo'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Camera se photo'),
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
        _activeTool = 'photo';
        _project.touch();
      });
    } catch (e) {
      _snack('Photo pick nahi ho saki: $e');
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
          'table' => 'Table (har line: khana | khana)',
          _ => 'Text',
        }),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: (e.type == 'text' || e.type == 'table') ? 8 : 2,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'Text likhen',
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
                'Style preset lagayein',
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
        _snack('Pehle page par photo aur khabar (text) dono rakhen');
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
      _snack('Wrap ON: photo move karen, text khud gird flow hoga');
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

  /// Linked columns + baqia: khabar columns mein khud baantti hai,
  /// zyada ho to baqia next page par tag ke saath jati hai.
  void _makeLinkedColumns({bool pushUndo = true}) {
    final e = _selected;
    if (e == null || e.type != 'text' || _isLocked(e)) return;
    if (e.extra['linkGroup'] != null) {
      _snack('Ye khabar pehle se linked columns mein hai');
      return;
    }
    setState(() {
      if (pushUndo) _pushUndo();
      final page = _page;
      final columns = e.width > 520 ? 3 : 2;
      const gutter = 10.0;
      final colW = (e.width - gutter * (columns - 1)) / columns;
      final group = _newId('link');
      final boxes = <PageElement>[];
      for (var i = 0; i < columns; i++) {
        // RTL: pehla column sab se right par.
        final x = e.x + (columns - 1 - i) * (colW + gutter);
        final box = i == 0
            ? e
            : PageElement.fromJson(e.toJson()..['id'] = _newId('text'));
        box
          ..x = x
          ..width = colW
          ..text = i == 0 ? e.text : '';
        box.extra['linkGroup'] = group;
        box.extra['linkOrder'] = i;
        box.extra.remove('wrap');
        box.extra.remove('wrapPartnerId');
        boxes.add(box);
      }
      page.elements.addAll(boxes.skip(1));
      var order = columns;
      var overflow = splitByCapacities(
        e.text,
        boxes.map(elementCapacity).toList(),
      ).overflow;
      var baqiaPage = _pageIndex;
      var guard = 0;
      while (overflow.isNotEmpty && guard < 3) {
        guard++;
        baqiaPage++;
        while (_project.pages.length <= baqiaPage) {
          final np = _project.addPage();
          _ensureMasthead(np);
        }
        final target = _project.pages[baqiaPage];
        final topY = target.height * 0.12;
        final tag = PageElement(
          id: _newId('banner'),
          type: 'banner',
          text: 'بقیہ از صفحہ ${_pageIndex + 1}',
          x: target.width - _margin - colW,
          y: topY,
          width: colW,
          height: 30,
          fontSize: 19,
          fontWeight: 800,
          alignment: 'center',
          colorValue: 0xFFFFFFFF,
          backgroundColorValue: 0xFF111111,
          extra: {'kind': 'baqia-tag'},
        );
        final cont = PageElement.fromJson(e.toJson()..['id'] = _newId('text'))
          ..x = target.width - _margin - colW
          ..y = topY + 36
          ..width = colW
          ..height = target.height * 0.6
          ..text = '';
        cont.extra['linkGroup'] = group;
        cont.extra['linkOrder'] = order++;
        target.elements.addAll([tag, cont]);
        boxes.add(cont);
        overflow = splitByCapacities(
          e.text,
          boxes.map(elementCapacity).toList(),
        ).overflow;
      }
      if (baqiaPage > _pageIndex) {
        page.elements.add(
          PageElement(
            id: _newId('banner'),
            type: 'banner',
            text: 'بقیہ: صفحہ ${baqiaPage + 1}',
            x: e.x,
            y: math.min(e.y + e.height + 4, page.height - 34),
            width: colW,
            height: 28,
            fontSize: 18,
            fontWeight: 800,
            alignment: 'center',
            colorValue: 0xFFFFFFFF,
            backgroundColorValue: 0xFF111111,
            extra: {'kind': 'baqia-tag'},
          ),
        );
        _snack('Columns ban gaye, baqia صفحہ ${baqiaPage + 1} par gaya');
      } else {
        _snack('Khabar $columns linked columns mein baant di');
      }
      _project.touch();
    });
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
    _snack('Headline box mein fit kar di');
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
                    ('normal', 'Normal kala'),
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
    _snack('Heading style lag gaya + auto-fit');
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
      'rounded' => 'Photo shape: gol konay (rounded)',
      'oval' => 'Photo shape: gol (oval)',
      _ => 'Photo shape: chaukor',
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
                'Table lagayein (one-tap)',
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
      _project.touch();
    });
  }

  /// One-tap page setup presets: size + columns aik saath.
  void _applyPagePreset({required bool a3, required int columns}) {
    _setPageSize(a3: a3, landscape: false);
    _setColumns(columns);
    _snack('${a3 ? 'A3' : 'A4'} • $columns columns set ho gaya');
  }

  /// Khabar paste -> headline + columns auto-flow + baqia tag.
  /// Pehli chhoti line headline ban jati hai, baqi khabar columns mein.
  Future<void> _pasteNews() async {
    String? clip;
    try {
      clip = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      clip = null;
    }
    if (!mounted) return;
    if (clip == null || clip.trim().isEmpty) {
      final controller = TextEditingController();
      clip = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Khabar paste karen'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLines: 8,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'Pehli line headline, baqi khabar…',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('Lagayein'),
            ),
          ],
        ),
      );
      controller.dispose();
      if (!mounted) return;
    }
    final raw = (clip ?? '').trim();
    if (raw.isEmpty) {
      _snack('Clipboard khali hai — pehle khabar copy karen');
      return;
    }
    final lines = raw
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    var headline = 'یہاں سرخی لکھیں';
    var body = raw;
    if (lines.length > 1 && lines.first.length <= 90) {
      headline = lines.first;
      body = lines.skip(1).join('\n');
    }
    final page = _page;
    final contentW = page.width - _margin * 2;
    final mast = _masthead;
    final topY = (mast == null
        ? page.height * 0.14
        : mast.y + mast.height + 14);
    final headH = page.height * 0.065;
    final head = PageElement(
      id: _newId('headline'),
      type: 'headline',
      text: headline,
      x: _margin,
      y: topY,
      width: contentW,
      height: headH,
      fontSize: page.width * 0.055,
      fontWeight: 800,
      alignment: 'center',
      extra: {'hierarchy': 'lead', 'autoFit': true},
    );
    final textEl = PageElement(
      id: _newId('text'),
      type: 'text',
      text: body,
      x: _margin,
      y: topY + headH + 8,
      width: contentW,
      height: page.height * 0.38,
      fontSize: 16,
      lineHeight: 1.6,
      alignment: 'justify',
    );
    _pushUndo();
    page.elements.addAll([head, textEl]);
    _selectedId = textEl.id;
    _project.touch();
    // Columns + baqia auto-flow (undo snapshot oopar le liya hai).
    _makeLinkedColumns(pushUndo: false);
    _snack('Khabar lag gayi — headline + columns auto-flow ho gaya');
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
    _snack('${spec.label} lag gaya — double-tap karke سرخی likhen');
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
    _snack('Kicker + deck lag gaya');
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
                'Khabar ka darja chunein (one-tap)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 4),
              const Text(
                'Headline select ho to usi par lage ga, warna nayi banegi.',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (value, label) in const [
                    ('superLead', 'Super Lead — sab se bari'),
                    ('lead', 'Lead — doosri bari'),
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
      _snack('Pehle headline add karke darja dein (Super Lead/Lead)');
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
    _snack('Auto layout ho gaya — Super Lead oopar, Lead neeche, baqi columns');
  }

  // ---- build -------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _selected;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Page Designer'),
        actions: [
          IconButton(
            tooltip: 'Template save karein',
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
          IconButton(
            tooltip: 'Redo',
            onPressed: _redoStack.isEmpty ? null : _redo,
            icon: const Icon(Icons.redo),
          ),
        ],
      ),
      // Photo-editor layout: bara preview upar, neeche options strip,
      // sab se neeche main tools ki line. Tool par tap karne se usi
      // tool ke options strip mein line mein show hote hain.
      body: Column(
        children: [
          Expanded(
            child: Container(
              color: scheme.surfaceContainerHighest,
              child: _buildCanvasArea(context),
            ),
          ),
          _buildOptionsStrip(context, selected),
          _buildMainToolsRow(context),
        ],
      ),
    );
  }

  /// Neeche wali main tools line (photo editor jaisi). Har tool par
  /// tap karne se uske options upar wali strip mein aa jate hain.
  Widget _buildMainToolsRow(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const tools = <(String, IconData, String)>[
      ('add', Icons.add_box_outlined, 'Add'),
      ('font', Icons.text_fields, 'Font'),
      ('photo', Icons.crop, 'Photo'),
      ('layout', Icons.dashboard_customize_outlined, 'Layout'),
      ('page', Icons.description_outlined, 'Page'),
      ('edit', Icons.edit_outlined, 'Edit'),
    ];
    return Material(
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            for (final (id, icon, label) in tools)
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => _activeTool = id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          icon,
                          size: 23,
                          color: _activeTool == id
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: _activeTool == id
                                ? FontWeight.w800
                                : FontWeight.w500,
                            color: _activeTool == id
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Container(
                          height: 3,
                          width: 26,
                          decoration: BoxDecoration(
                            color: _activeTool == id
                                ? scheme.primary
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(2),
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
    );
  }

  /// Selected tool ke options — fixed height strip taake tool badalne
  /// par preview jump na kare; zyada options hon to strip ke andar
  /// scroll ho jata hai.
  Widget _buildOptionsStrip(BuildContext context, PageElement? selected) {
    final scheme = Theme.of(context).colorScheme;
    Widget hint(String text) => Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      ),
    );
    final Widget content = switch (_activeTool) {
      'font' =>
        (selected == null ||
                !const {
                  'text',
                  'headline',
                  'banner',
                  'masthead',
                  'table',
                }.contains(selected.type) ||
                _isLocked(selected))
            ? hint('Pehle page par koi text / headline box select karein')
            : _buildFontPanel(context, selected),
      'photo' => _buildPhotoPanel(context, selected),
      'layout' => _buildToolsBar(context, selected),
      'page' => _buildSetupBar(context),
      'edit' => _buildBottomBar(context, selected),
      _ => _buildAddBar(context),
    };
    return Material(
      color: scheme.surface,
      elevation: 2,
      child: SizedBox(
        height: 118,
        width: double.infinity,
        child: SingleChildScrollView(
          child: Align(alignment: Alignment.topCenter, child: content),
        ),
      ),
    );
  }

  /// Photo tool ke options: box ka size (bara/chhota), andar ki photo
  /// ka zoom aur pan (konsa hissa nazar aaye), reset, photo badlein,
  /// shape. Photo ko box ke andar pakar kar drag karne se bhi pan
  /// hota hai, do ungliyon se pinch zoom.
  Widget _buildPhotoPanel(BuildContext context, PageElement? selected) {
    if (selected == null || selected.type != 'image') {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Pehle page par photo box select karein'),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () => _pickPhoto(),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Photo lagayein'),
            ),
          ],
        ),
      );
    }
    final e = selected;
    final locked = _isLocked(e);
    final hasPhoto = e.imagePath?.isNotEmpty ?? false;
    void mutate(void Function() change, {bool snapshot = true}) {
      setState(() {
        if (snapshot) _pushUndo();
        change();
        _project.touch();
      });
    }

    Widget sliderRow(
      String label,
      double value,
      double min,
      double max,
      ValueChanged<double>? onChanged, {
      String? valueText,
    }) => Row(
      children: [
        SizedBox(width: 86, child: Text(label)),
        Expanded(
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
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                const Icon(Icons.crop, size: 18),
                const SizedBox(width: 6),
                Text(
                  hasPhoto
                      ? 'Photo ko pakar kar hilayein, pinch se zoom'
                      : 'Is box mein photo nahi hai',
                ),
                const SizedBox(width: 10),
                ActionChip(
                  avatar: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('Photo badlein'),
                  onPressed: locked ? null : () => _pickPhoto(replace: true),
                ),
                const SizedBox(width: 6),
                ActionChip(
                  avatar: const Icon(Icons.restart_alt, size: 18),
                  label: const Text('Reset'),
                  onPressed: locked || !hasPhoto
                      ? null
                      : () => mutate(e.resetImageCrop),
                ),
                const SizedBox(width: 6),
                ActionChip(
                  avatar: const Icon(Icons.circle_outlined, size: 18),
                  label: const Text('Shape'),
                  onPressed: locked ? null : _cycleShape,
                ),
              ],
            ),
          ),
          sliderRow(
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
          sliderRow(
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
          sliderRow(
            'Photo zoom',
            e.imageZoom,
            1,
            4,
            locked || !hasPhoto ? null : (v) => e.imageZoom = v,
            valueText: '${e.imageZoom.toStringAsFixed(1)}x',
          ),
          sliderRow(
            'Left / Right',
            e.imageOffsetX,
            -1,
            1,
            locked || !hasPhoto ? null : (v) => e.imageOffsetX = v,
            valueText: '${(e.imageOffsetX * 100).round()}%',
          ),
          sliderRow(
            'Upar / Neeche',
            e.imageOffsetY,
            -1,
            1,
            locked || !hasPhoto ? null : (v) => e.imageOffsetY = v,
            valueText: '${(e.imageOffsetY * 100).round()}%',
          ),
        ],
      ),
    );
  }

  Widget _buildSetupBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('A4')),
                    ButtonSegment(value: true, label: Text('A3')),
                  ],
                  selected: {_isA3},
                  onSelectionChanged: (s) =>
                      _setPageSize(a3: s.first, landscape: _isLandscape),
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
                  onSelectionChanged: (s) =>
                      _setPageSize(a3: _isA3, landscape: s.first),
                ),
                const SizedBox(width: 12),
                Text(
                  _isA3
                      ? (_isLandscape ? 'A3 420×297 mm' : 'A3 297×420 mm')
                      : (_isLandscape ? 'A4 297×210 mm' : 'A4 210×297 mm'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                const Text('Preset:'),
                const SizedBox(width: 8),
                for (final (label, a3, cols) in const [
                  ('A3 • 6 col', true, 6),
                  ('A3 • 4 col', true, 4),
                  ('A4 • 4 col', false, 4),
                  ('A4 • 3 col', false, 3),
                ]) ...[
                  ActionChip(
                    label: Text(label),
                    onPressed: () => _applyPagePreset(a3: a3, columns: cols),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          Row(
            children: [
              const Text('Columns'),
              const SizedBox(width: 8),
              for (var c = 2; c <= 6; c++) ...[
                ChoiceChip(
                  label: Text('$c'),
                  selected: _columns == c,
                  onSelected: (_) => _setColumns(c),
                ),
                const SizedBox(width: 4),
              ],
              const SizedBox(width: 8),
              const Icon(Icons.zoom_in, size: 20),
              Expanded(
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
          ),
        ],
      ),
    );
  }

  Widget _buildAddBar(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          FilledButton.icon(
            onPressed: _pasteNews,
            icon: const Icon(Icons.content_paste_go_outlined),
            label: const Text('Khabar Paste'),
          ),
          const SizedBox(width: 8),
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
            onPressed: () => _addElement('line'),
            icon: const Icon(Icons.horizontal_rule),
            label: const Text('Line'),
          ),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            onPressed: _hierarchySheet,
            icon: const Icon(Icons.format_size),
            label: const Text('Darja/Lead'),
          ),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            onPressed: _addTable,
            icon: const Icon(Icons.table_chart_outlined),
            label: const Text('Table'),
          ),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            onPressed: () => _addElement('banner'),
            icon: const Icon(Icons.campaign_outlined),
            label: const Text('Banner'),
          ),
        ],
      ),
    );
  }

  Widget _buildToolsBar(BuildContext context, PageElement? selected) {
    final locked = selected != null && _isLocked(selected);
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
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Row(
            children: [
              chip(
                wrapOn ? 'Wrap OFF' : 'Photo Wrap',
                Icons.wrap_text,
                canWrap ? _toggleWrap : null,
                active: wrapOn,
              ),
              chip(
                'Columns/Baqia',
                Icons.view_column_outlined,
                selected != null && selected.type == 'text' && !locked
                    ? _makeLinkedColumns
                    : null,
                active: selected?.extra['linkGroup'] != null,
              ),
              chip(
                'Headline Fit',
                Icons.fit_screen_outlined,
                selected != null &&
                        !locked &&
                        (selected.type == 'headline' ||
                            selected.type == 'banner' ||
                            selected.type == 'masthead')
                    ? _autoFitHeadline
                    : null,
                active: selected?.extra['autoFit'] == true,
              ),
              chip(
                'Heading Style',
                Icons.text_format_outlined,
                selected != null &&
                        !locked &&
                        (selected.type == 'headline' ||
                            selected.type == 'banner' ||
                            selected.type == 'masthead')
                    ? _headingStyleSheet
                    : null,
                active: selected?.extra['headingStyle'] != null,
              ),
              chip(
                'Photo Shape',
                Icons.circle_outlined,
                selected != null && selected.type == 'image' && !locked
                    ? _cycleShape
                    : null,
                active: selected != null && shapeOf(selected) != 'rect',
              ),
              chip(
                'Photo badlein',
                Icons.photo_library_outlined,
                selected != null && selected.type == 'image' && !locked
                    ? () => _pickPhoto(replace: true)
                    : null,
              ),
              chip(
                'Border',
                Icons.border_all_outlined,
                selected != null && selected.type != 'line' && !locked
                    ? _cycleBorder
                    : null,
                active: selected != null && borderPresetOf(selected).width > 0,
              ),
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
                  'Seedha karo',
                  Icons.straighten,
                  locked ? null : () => _rotateSelected(-selected.rotation),
                ),
            ],
          ),
        ),
        if (wrapOn)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                const Text('Photo-text fasla'),
                Expanded(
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
            ),
          ),
      ],
    );
  }

  /// Selected text box ka direct font panel (InPage character panel):
  /// size, font, colour, alignment, line height, bold.
  Widget _buildFontPanel(BuildContext context, PageElement? selected) {
    const textTypes = {'text', 'headline', 'banner', 'masthead', 'table'};
    if (selected == null ||
        !textTypes.contains(selected.type) ||
        _isLocked(selected)) {
      return const SizedBox.shrink();
    }
    final e = selected;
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
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  const Icon(Icons.text_fields, size: 18),
                  const SizedBox(width: 6),
                  Text('Size ${e.fontSize.round()}'),
                  IconButton(
                    tooltip: 'Size chhota',
                    icon: const Icon(Icons.remove_circle_outline),
                    onPressed: () => mutate(
                      () => e.fontSize = (e.fontSize - 2).clamp(8, 120),
                    ),
                  ),
                  SizedBox(
                    width: 130,
                    child: Slider(
                      value: e.fontSize.clamp(8, 96),
                      min: 8,
                      max: 96,
                      onChangeStart: (_) {
                        if (!_fontPanelSnapshotTaken) {
                          _pushUndo();
                          _fontPanelSnapshotTaken = true;
                        }
                      },
                      onChanged: (v) =>
                          mutate(() => e.fontSize = v, snapshot: false),
                      onChangeEnd: (_) => _fontPanelSnapshotTaken = false,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Size bara',
                    icon: const Icon(Icons.add_circle_outline),
                    onPressed: () => mutate(
                      () => e.fontSize = (e.fontSize + 2).clamp(8, 120),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DropdownButton<String>(
                    value: allFonts.contains(e.fontFamily)
                        ? e.fontFamily
                        : fonts.first,
                    items: [
                      for (final f in allFonts)
                        DropdownMenuItem(value: f, child: Text(f)),
                    ],
                    onChanged: (f) {
                      if (f != null) mutate(() => e.fontFamily = f);
                    },
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('Bold'),
                    selected: e.fontWeight >= 700,
                    onSelected: (on) =>
                        mutate(() => e.fontWeight = on ? 800 : 400),
                  ),
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (align, icon) in const [
                    ('right', Icons.format_align_right),
                    ('center', Icons.format_align_center),
                    ('left', Icons.format_align_left),
                    ('justify', Icons.format_align_justify),
                  ])
                    IconButton(
                      tooltip: align,
                      isSelected: e.alignment == align,
                      icon: Icon(icon),
                      onPressed: () => mutate(() => e.alignment = align),
                    ),
                  const SizedBox(width: 8),
                  const Text('Line'),
                  SizedBox(
                    width: 110,
                    child: Slider(
                      value: e.lineHeight.clamp(1.0, 2.6),
                      min: 1.0,
                      max: 2.6,
                      onChangeStart: (_) {
                        if (!_fontPanelSnapshotTaken) {
                          _pushUndo();
                          _fontPanelSnapshotTaken = true;
                        }
                      },
                      onChanged: (v) =>
                          mutate(() => e.lineHeight = v, snapshot: false),
                      onChangeEnd: (_) => _fontPanelSnapshotTaken = false,
                    ),
                  ),
                  const SizedBox(width: 8),
                  for (final c in colours)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InkWell(
                        onTap: () => mutate(() => e.colorValue = c),
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: Color(c),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: e.colorValue == c
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.grey,
                              width: e.colorValue == c ? 3 : 1,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context, PageElement? selected) {
    final locked = selected != null && _isLocked(selected);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Previous page',
              onPressed: _pageIndex > 0
                  ? () => _goToPage(_pageIndex - 1)
                  : null,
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
            const Spacer(),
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
          ],
        ),
      ),
    );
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
    return Material(
      color: Colors.white,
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
                onTap: () => setState(() => _selectedId = null),
              ),
            ),
            // Column guides.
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
            for (final element in ([
              ...page.elements,
            ]..sort((a, b) => a.zIndex.compareTo(b.zIndex))))
              _buildElement(context, element, scale),
            // Fixed page-number footer.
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
                        _isA3 ? 'A3' : 'A4',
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
    );
  }

  Widget _buildElement(BuildContext context, PageElement e, double scale) {
    final isSelected = e.id == _selectedId;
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
          setState(() {
            _selectedId = e.id;
            _interacting = true;
            _dragSnapshotTaken = false;
          });
          // Photo tool mein selected photo par ungli = crop pan/pinch,
          // box move nahi hota.
          if (_activeTool == 'photo' &&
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
          if (!_dragSnapshotTaken) {
            _pushUndo();
            _dragSnapshotTaken = true;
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
          if (!locked && _dragSnapshotTaken) {
            if (e.type != 'image' || _activeTool != 'photo') {
              // Chhorne par box khud column line/margin mein fit ho jata hai.
              _snapAndClamp(e);
            }
            _project.touch();
          }
        }),
        onPointerCancel: (event) => setState(() {
          _cropPointers.remove(event.pointer);
          _interacting = false;
        }),
        child: GestureDetector(
          onDoubleTap: locked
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
                      border: isSelected
                          ? Border.all(color: scheme.primary, width: 1.6)
                          : null,
                    ),
                    child: _elementContent(context, e, scale),
                  ),
                ),
                if (locked)
                  Positioned(
                    top: 2,
                    right: 2,
                    child: Icon(Icons.lock, size: 14, color: scheme.primary),
                  ),
                if (isSelected && _cropMode)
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
                              'Photo hilayein',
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
                if (isSelected && !locked)
                  Positioned(
                    right: -15,
                    bottom: -15,
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (_) {
                        _pushUndo();
                        setState(() {
                          _resizing = true;
                          _interacting = true;
                        });
                      },
                      onPointerMove: (event) {
                        setState(() {
                          final minH = e.type == 'line' ? 3.0 : 24.0;
                          e.width = (e.width + event.delta.dx / scale).clamp(
                            40,
                            math.max(40, _page.width - _margin - e.x),
                          );
                          e.height = (e.height + event.delta.dy / scale).clamp(
                            minH,
                            math.max(minH, _page.height - _margin - e.y),
                          );
                        });
                      },
                      onPointerUp: (_) {
                        // Resize chhorne par width column span par snap.
                        e.width = snapBoxWidth(
                          x: e.x,
                          width: e.width,
                          guides: columnGuides(
                            pageWidth: _page.width,
                            margin: _margin,
                            columns: _columns,
                          ),
                        );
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
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: Icon(
                          Icons.open_in_full,
                          size: 15,
                          color: scheme.onPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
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

  BoxDecoration _presetDecoration(PageElement e, double scale, {Color? color}) {
    final preset = borderPresetOf(e);
    final shape = e.type == 'image' ? shapeOf(e) : 'rect';
    return BoxDecoration(
      color: color,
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
      decoration: _presetDecoration(e, scale, color: Colors.white),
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
                          child: Text(
                            rows[r][c],
                            maxLines: 1,
                            textDirection: TextDirection.rtl,
                            style: TextStyle(
                              fontFamily: e.fontFamily,
                              fontFamilyFallback: const [
                                'Noto Nastaliq Urdu',
                                'Gulzar',
                                'Noto Naskh Arabic',
                              ],
                              fontSize: math.max(8, e.fontSize * scale),
                              fontWeight: r == 0
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: r == 0
                                  ? Colors.white
                                  : Color(e.colorValue),
                            ),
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
        final dateLine = [
          if (banner.isNotEmpty) banner,
          '${now.day} ${months[now.month - 1]} ${now.year}',
          if (_project.edition.isNotEmpty) _project.edition,
          if (_project.issueNumber.isNotEmpty) 'شمارہ ${_project.issueNumber}',
          if (_project.price.isNotEmpty) _project.price,
          _isA3 ? 'A3' : 'A4',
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
                child: _elementStyle(e, scale).buildText(
                  e.text.isEmpty ? 'روزنامہ نگراں' : e.text,
                  maxLines: 1,
                  align: TextAlign.center,
                ),
              ),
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
            ? Column(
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
                      e.text.isEmpty ? 'Photo lagayein' : e.text,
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
      case 'line':
        return Align(
          alignment: Alignment.center,
          child: Container(
            height: math.max(1.5, e.height * scale),
            color: Color(e.colorValue),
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
              color: Color(e.backgroundColorValue ?? 0xFFB71C1C),
            ),
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: insetOf(e) * scale),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: _elementStyle(
                e,
                scale,
              ).buildText(e.text, maxLines: 1, align: TextAlign.center),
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
                    child: _elementStyle(
                      e,
                      scale,
                    ).buildText(e.text, maxLines: 1, align: _textAlign(e)),
                  )
                : _elementStyle(
                    e,
                    scale,
                  ).buildText(e.text, align: _textAlign(e)),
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
                    child: _elementStyle(e, scale).buildText(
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
            child: _elementStyle(e, scale).buildText(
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
                if (linkedOverflow(_project, e))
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
