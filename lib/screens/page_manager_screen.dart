import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/project.dart';
import 'page_designer_screen.dart';

/// Page manager for Nigraan Newspaper Studio: add, duplicate, rename,
/// delete and reorder pages, with a live miniature preview of each page.
/// Tapping a page opens it in the page designer.
class PageManagerScreen extends StatefulWidget {
  const PageManagerScreen({super.key, this.project});

  final NewspaperProject? project;

  @override
  State<PageManagerScreen> createState() => _PageManagerScreenState();
}

class _PageManagerScreenState extends State<PageManagerScreen> {
  late final NewspaperProject _project;
  int _idCounter = 0;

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
  }

  String _sizeLabel(NewspaperPage page) =>
      '${page.sizeLabel} • ${page.sizeDimensionLabel} • '
      '${page.orientationLabel}';

  /// Masthead block at the top-right, like a traditional Urdu daily.
  PageElement _makeMasthead(NewspaperPage page, {int columns = 6}) {
    final contentW = page.width - 48;
    final mastW = contentW * 0.36;
    return PageElement(
      id: _newId('masthead'),
      type: 'masthead',
      text: 'روزنامہ نگراں',
      x: 24 + contentW - mastW,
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

  void _addPage() {
    final last = _project.pages.last;
    // Carry the column count of the previous page's masthead, if any.
    var columns = 6;
    for (final e in last.elements) {
      if (e.type == 'masthead') {
        columns = ((e.extra['columns'] as num?)?.toInt() ?? 6).clamp(2, 6);
      }
    }
    final page = NewspaperPage(
      id: _newId('page'),
      name: 'Page ${_project.pages.length + 1}',
      width: last.width,
      height: last.height,
      backgroundColorValue: last.backgroundColorValue,
    );
    page.elements.add(_makeMasthead(page, columns: columns));
    setState(() {
      _project.pages.add(page);
      _project.touch();
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('${page.name} add ho gaya')));
  }

  void _duplicatePage(int index) {
    final source = _project.pages[index];
    final copy = NewspaperPage(
      id: _newId('page'),
      name: '${source.name} copy',
      width: source.width,
      height: source.height,
      backgroundColorValue: source.backgroundColorValue,
      extra: Map.of(source.extra),
      elements: source.elements.map((e) {
        final json = e.toJson()..['id'] = _newId(e.type);
        return PageElement.fromJson(json);
      }).toList(),
    );
    setState(() {
      _project.pages.insert(index + 1, copy);
      _project.touch();
    });
  }

  Future<void> _deletePage(int index) async {
    if (_project.pages.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kam az kam ek page rehna chahiye')),
      );
      return;
    }
    final page = _project.pages[index];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${page.name}"?'),
        content: const Text(
          'Yeh page aur is ke tamam elements delete ho jayenge.',
        ),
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
    if (confirmed != true || !mounted) return;
    setState(() {
      _project.pages.removeAt(index);
      _project.touch();
    });
  }

  Future<void> _renamePage(int index) async {
    final page = _project.pages[index];
    final controller = TextEditingController(text: page.name);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename page'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            labelText: 'Page name',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || result.isEmpty || !mounted) return;
    setState(() {
      page.name = result;
      _project.touch();
    });
  }

  /// Page size badalna: fixed presets (broadsheet/tabloid/berliner/
  /// A3/A4) ya custom mm. Orientation page ki maujooda rehti hai jab
  /// tak toggle na badlen; elements designer ki tarah page ke andar
  /// clamp ho jate hain (scale nahi hote).
  Future<void> _changePageSize(int index) async {
    final page = _project.pages[index];
    var selectedId = page.sizeId;
    var landscape = page.isLandscape;
    final widthController = TextEditingController(
      text: PageSizes.formatMm(page.widthMm),
    );
    final heightController = TextEditingController(
      text: PageSizes.formatMm(page.heightMm),
    );
    final result = await showDialog<({PageSizePreset preset, bool landscape})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final customW = double.tryParse(widthController.text.trim());
          final customH = double.tryParse(heightController.text.trim());
          final customValid =
              customW != null &&
              customH != null &&
              customW >= PageSizes.minCustomMm &&
              customW <= PageSizes.maxCustomMm &&
              customH >= PageSizes.minCustomMm &&
              customH <= PageSizes.maxCustomMm;
          final canApply = selectedId != PageSizes.customId || customValid;
          return AlertDialog(
            title: const Text('Page size'),
            content: SingleChildScrollView(
              child: RadioGroup<String>(
                groupValue: selectedId,
                onChanged: (v) => setDialogState(() => selectedId = v!),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final preset in PageSizes.presets)
                      RadioListTile<String>(
                        value: preset.id,
                        title: Text(preset.label),
                        subtitle: Text(preset.dimensionLabel),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    RadioListTile<String>(
                      value: PageSizes.customId,
                      title: const Text('Custom'),
                      subtitle: Text(
                        'Har side ${PageSizes.minCustomMm.toInt()}–'
                        '${PageSizes.maxCustomMm.toInt()} mm',
                      ),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                    ),
                    if (selectedId == PageSizes.customId)
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: widthController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                border: OutlineInputBorder(),
                                labelText: 'Width (mm)',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: heightController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                border: OutlineInputBorder(),
                                labelText: 'Height (mm)',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                            ),
                          ),
                        ],
                      )
                    else
                      SwitchListTile(
                        value: landscape,
                        onChanged: (v) => setDialogState(() => landscape = v),
                        title: const Text('Landscape'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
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
                onPressed: canApply
                    ? () => Navigator.pop(context, (
                        preset: selectedId == PageSizes.customId
                            ? PageSizes.custom(
                                widthMm: customW!,
                                heightMm: customH!,
                              )
                            : PageSizes.byId(selectedId)!,
                        // Custom dimensions as entered hain.
                        landscape: selectedId == PageSizes.customId
                            ? false
                            : landscape,
                      ))
                    : null,
                child: const Text('Apply'),
              ),
            ],
          );
        },
      ),
    );
    widthController.dispose();
    heightController.dispose();
    if (result == null || !mounted) return;
    setState(() {
      page.applyPageSize(result.preset, landscape: result.landscape);
      for (final e in page.elements) {
        e.width = math.min(e.width, math.max(1, page.width - 16));
        e.height = math.min(e.height, math.max(1, page.height - 16));
        e.x = e.x.clamp(0, math.max(0, page.width - e.width));
        e.y = e.y.clamp(0, math.max(0, page.height - e.height));
      }
      _project.touch();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${page.name}: ${_sizeLabel(page)}')),
    );
  }

  void _movePage(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _project.pages.length) return;
    setState(() {
      final page = _project.pages.removeAt(index);
      _project.pages.insert(target, page);
      _project.touch();
    });
  }

  void _onReorder(int oldIndex, int newIndex) {
    // onReorderItem already adjusts newIndex for the removed item.
    setState(() {
      final page = _project.pages.removeAt(oldIndex);
      _project.pages.insert(newIndex, page);
      _project.touch();
    });
  }

  Future<void> _openInDesigner(int index) async {
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              PageDesignerScreen(project: _project, initialPageIndex: index),
        ),
      );
    } catch (_) {}
    if (mounted) setState(() {}); // refresh previews after edits
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pages'),
        actions: [
          IconButton(
            tooltip: 'Add page',
            onPressed: _addPage,
            icon: const Icon(Icons.note_add_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addPage,
        icon: const Icon(Icons.add),
        label: const Text('Add Page'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _project.title,
                    style: Theme.of(context).textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Chip(
                  avatar: const Icon(Icons.menu_book_outlined, size: 16),
                  label: Text(
                    '${_project.pages.length} '
                    '${_project.pages.length == 1 ? 'page' : 'pages'}',
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Page par tap karen designer khulne ke liye. '
                'Handle drag kar ke order badlen.',
              ),
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              itemCount: _project.pages.length,
              onReorderItem: _onReorder,
              itemBuilder: (context, index) => _buildPageCard(context, index),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPageCard(BuildContext context, int index) {
    final page = _project.pages[index];
    return Card(
      key: ValueKey(page.id),
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openInDesigner(index),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PagePreview(page: page, width: 76),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      page.name,
                      style: Theme.of(context).textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Page ${index + 1} of ${_project.pages.length} • '
                      '${_sizeLabel(page)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    Text(
                      '${page.elements.length} elements',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 4,
                      children: [
                        TextButton.icon(
                          onPressed: () => _openInDesigner(index),
                          icon: const Icon(
                            Icons.design_services_outlined,
                            size: 18,
                          ),
                          label: const Text('Design'),
                        ),
                        TextButton.icon(
                          onPressed: () => _duplicatePage(index),
                          icon: const Icon(Icons.copy_outlined, size: 18),
                          label: const Text('Duplicate'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Column(
                children: [
                  ReorderableDragStartListener(
                    index: index,
                    child: const Padding(
                      padding: EdgeInsets.all(8),
                      child: Icon(Icons.drag_handle),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Page options',
                    onSelected: (value) {
                      switch (value) {
                        case 'rename':
                          _renamePage(index);
                        case 'size':
                          _changePageSize(index);
                        case 'duplicate':
                          _duplicatePage(index);
                        case 'up':
                          _movePage(index, -1);
                        case 'down':
                          _movePage(index, 1);
                        case 'delete':
                          _deletePage(index);
                      }
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                        value: 'rename',
                        child: ListTile(
                          leading: Icon(Icons.edit_outlined),
                          title: Text('Rename'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'duplicate',
                        child: ListTile(
                          leading: Icon(Icons.copy_outlined),
                          title: Text('Duplicate'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'size',
                        child: ListTile(
                          leading: Icon(Icons.aspect_ratio_outlined),
                          title: Text('Page size'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'up',
                        enabled: index > 0,
                        child: const ListTile(
                          leading: Icon(Icons.arrow_upward),
                          title: Text('Move up'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'down',
                        enabled: index < _project.pages.length - 1,
                        child: const ListTile(
                          leading: Icon(Icons.arrow_downward),
                          title: Text('Move down'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        enabled: _project.pages.length > 1,
                        child: const ListTile(
                          leading: Icon(Icons.delete_outline),
                          title: Text('Delete'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Miniature rendering of a page's real elements, scaled to [width].
class _PagePreview extends StatelessWidget {
  const _PagePreview({required this.page, required this.width});

  final NewspaperPage page;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scale = width / page.width;
    final height = page.height * scale;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFB9C0CC)),
      ),
      child: ClipRect(
        child: Stack(
          children: [
            for (final e in page.elements)
              Positioned(
                left: e.x * scale,
                top: e.y * scale,
                width: math.max(2, e.width * scale),
                height: math.max(1.5, e.height * scale),
                child: _previewBlock(e, scale),
              ),
          ],
        ),
      ),
    );
  }

  Widget _previewBlock(PageElement e, double scale) {
    switch (e.type) {
      case 'masthead':
        return Container(
          color: e.backgroundColorValue == null
              ? null
              : Color(e.backgroundColorValue!),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              e.text.isEmpty ? 'روزنامہ نگراں' : e.text,
              maxLines: 1,
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w800,
                color: Color(e.colorValue),
              ),
            ),
          ),
        );
      case 'image':
        return Container(
          color: const Color(0xFFD7DCE5),
          child: const Icon(
            Icons.image_outlined,
            size: 14,
            color: Color(0xFF5B6577),
          ),
        );
      case 'line':
        return Align(
          alignment: Alignment.center,
          child: Container(height: 1.5, color: Color(e.colorValue)),
        );
      case 'banner':
        return Container(
          color: Color(e.backgroundColorValue ?? 0xFFB71C1C),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              e.text,
              maxLines: 1,
              style: TextStyle(
                fontSize: 6,
                fontWeight: FontWeight.w700,
                color: Color(e.colorValue),
              ),
            ),
          ),
        );
      case 'headline':
        return Container(
          color: e.backgroundColorValue == null
              ? const Color(0xFF444444)
              : Color(e.backgroundColorValue!),
        );
      default:
        return Container(
          color: e.backgroundColorValue == null
              ? const Color(0xFFE3E7EE)
              : Color(e.backgroundColorValue!),
        );
    }
  }
}
