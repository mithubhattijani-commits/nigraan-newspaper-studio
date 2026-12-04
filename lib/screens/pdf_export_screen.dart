import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../models/project.dart';
import '../services/pdf_export_service.dart';
import '../services/text_style_presets.dart';
import '../services/unity_ads_service.dart';
import '../services/word_features_service.dart' as wf;

/// PDF export: exact page layout (every element at its saved position,
/// masthead/banner/line included) with bundled OFL Urdu fonts.
///
/// Honest limit: the `pdf` package writes RGB colour. Print shops needing
/// CMYK must convert the PDF at their end.
class PdfExportScreen extends StatefulWidget {
  const PdfExportScreen({super.key, this.project});

  final NewspaperProject? project;

  @override
  State<PdfExportScreen> createState() => _PdfExportScreenState();
}

class _PdfExportScreenState extends State<PdfExportScreen> {
  // 'auto' | preset id ('broadsheet'|'tabloid'|'berliner'|'a3'|'a4')
  // | 'custom' — default page size se auto-detect hota hai.
  late String _size;
  late final TextEditingController _customWidth;
  late final TextEditingController _customHeight;

  /// True when every page can share one export sheet: same preset
  /// (orientation may differ — format orients per page), or custom
  /// pages with identical dimensions. Two custom pages of different
  /// sizes must NOT share: defaulting to 'custom' would force the
  /// first page's mm onto all of them, so those default to Auto.
  static bool _sameSheet(List<NewspaperPage> pages) {
    if (pages.isEmpty) return false;
    final first = pages.first;
    return pages.every(
      (p) =>
          p.sizeId == first.sizeId &&
          (first.sizeId != PageSizes.customId ||
              ((p.width - first.width).abs() < 0.5 &&
                  (p.height - first.height).abs() < 0.5)),
    );
  }

  @override
  void initState() {
    super.initState();
    final pages = widget.project?.pages ?? const <NewspaperPage>[];
    final first = pages.isEmpty ? null : pages.first;
    _size = first == null
        ? PageSizes.a4.id
        : (_sameSheet(pages) ? first.sizeId : PageSizes.autoId);
    _customWidth = TextEditingController(
      text: first == null ? '210' : PageSizes.formatMm(first.widthMm),
    );
    _customHeight = TextEditingController(
      text: first == null ? '297' : PageSizes.formatMm(first.heightMm),
    );
  }

  @override
  void dispose() {
    _customWidth.dispose();
    _customHeight.dispose();
    super.dispose();
  }

  bool _busy = false;
  String? _status;
  bool _pageNumbers = true;
  bool _header = false;
  bool _bleed = false;
  bool _cropMarks = false;
  PdfFontCheck? _fontCheck;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refreshFontCheck();
  }

  Future<void> _refreshFontCheck() async {
    final project = widget.project;
    if (project == null) return;
    final custom = (await CustomFontService.families()).toSet();
    if (mounted) {
      setState(
        () => _fontCheck = PdfExportService.checkFonts(
          project,
          customFamilies: custom,
        ),
      );
    }
  }

  PdfExportOptions get _options => PdfExportOptions(
    bleedMm: _bleed ? 3 : 0,
    cropMarks: _cropMarks,
    headerFooter: (_pageNumbers || _header)
        ? wf.HeaderFooterConfig(
            headerTemplate: _header ? '{newspaper} — {date}' : '',
            footerTemplate: _pageNumbers ? '{pageLabel} | {website}' : '',
          )
        : null,
  );

  double? get _customWidthMm => double.tryParse(_customWidth.text.trim());
  double? get _customHeightMm => double.tryParse(_customHeight.text.trim());

  bool get _customValid {
    final w = _customWidthMm;
    final h = _customHeightMm;
    return w != null &&
        h != null &&
        w >= PageSizes.minCustomMm &&
        w <= PageSizes.maxCustomMm &&
        h >= PageSizes.minCustomMm &&
        h <= PageSizes.maxCustomMm;
  }

  bool get _canExport =>
      widget.project != null &&
      !_busy &&
      (_size != PageSizes.customId || _customValid);

  PdfPageFormat get _format {
    final project = widget.project;
    if (_size == PageSizes.customId && _customValid) {
      return PdfExportService.formatForCustomMm(
        _customWidthMm!,
        _customHeightMm!,
      );
    }
    if (project == null || project.pages.isEmpty) {
      return PdfPageFormat.a4;
    }
    return PdfExportService.formatFor(project.pages.first, _size);
  }

  Future<Uint8List> _buildPdf() async {
    final bytes = await PdfExportService.buildPdf(
      widget.project!,
      size: _size,
      customWidthMm: _size == PageSizes.customId ? _customWidthMm : null,
      customHeightMm: _size == PageSizes.customId ? _customHeightMm : null,
      options: _options,
    );
    // Font-embed scan of the actual file just built.
    final custom = (await CustomFontService.families()).toSet();
    if (mounted) {
      setState(
        () => _fontCheck = PdfExportService.checkFonts(
          widget.project!,
          pdfBytes: bytes,
          customFamilies: custom,
        ),
      );
    }
    return bytes;
  }

  Future<void> _preview() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('PDF Preview')),
          body: PdfPreview(
            build: (_) => _buildPdf(),
            pdfFileName: _filename,
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
          ),
        ),
      ),
    );
  }

  String get _sizeFileLabel => switch (_size) {
    PageSizes.autoId => 'Auto',
    PageSizes.customId =>
      'Custom_${PageSizes.formatMm(_customWidthMm ?? 0)}x'
          '${PageSizes.formatMm(_customHeightMm ?? 0)}mm',
    _ => PageSizes.byId(_size)?.label ?? _size,
  };

  String get _filename {
    final safe = (widget.project?.title ?? 'newspaper')
        .replaceAll(RegExp(r'[^\w\- ]'), '')
        .trim()
        .replaceAll(' ', '_');
    return '${safe.isEmpty ? 'newspaper' : safe}_$_sizeFileLabel.pdf';
  }

  Future<void> _share() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final bytes = await _buildPdf();
      await Printing.sharePdf(bytes: bytes, filename: _filename);
      if (mounted) setState(() => _status = 'PDF share sheet khul gayi.');
      // Kaam ho gaya, ab capped interstitial (fail-soft; share
      // kabhi block nahi hota).
      UnityAdsService.maybeShowPdfInterstitial();
    } catch (e) {
      if (mounted) setState(() => _status = 'PDF nahi ban saki: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _print() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await Printing.layoutPdf(
        name: _filename,
        format: _format,
        onLayout: (_) => _buildPdf(),
      );
    } catch (e) {
      if (mounted) setState(() => _status = 'Print preview nahi khula: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final project = widget.project;
    final theme = Theme.of(context);
    final int elementCount = project == null
        ? 0
        : project.pages.fold(0, (sum, p) => sum + p.elements.length);
    return Scaffold(
      appBar: AppBar(title: const Text('PDF Export')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (project == null)
            Card(
              color: theme.colorScheme.errorContainer,
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Koi project open nahi — pehle project kholen, phir PDF export karen.',
                ),
              ),
            )
          else ...[
            Text(project.title, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text('${project.pages.length} page(s) • $elementCount element(s)'),
          ],
          const SizedBox(height: 20),
          Text('Page size', style: theme.textTheme.titleMedium),
          if (project != null && project.pages.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              _sameSheet(project.pages)
                  ? 'Page: ${project.pages.first.sizeLabel} • '
                        '${project.pages.first.sizeDimensionLabel} • '
                        '${project.pages.first.orientationLabel}'
                  : 'Pages ke sizes mukhtalif hain — Auto har page ko '
                        'us ke apne size par export karega.',
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Auto (page size)'),
                selected: _size == PageSizes.autoId,
                onSelected: (_) => setState(() => _size = PageSizes.autoId),
              ),
              for (final preset in PageSizes.presets)
                ChoiceChip(
                  label: Text(preset.labelWithDimensions),
                  selected: _size == preset.id,
                  onSelected: (_) => setState(() => _size = preset.id),
                ),
              ChoiceChip(
                label: const Text('Custom'),
                selected: _size == PageSizes.customId,
                onSelected: (_) => setState(() => _size = PageSizes.customId),
              ),
            ],
          ),
          if (_size == PageSizes.customId) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _customWidth,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Width (mm)',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _customHeight,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Height (mm)',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _customValid
                  ? 'Custom sheet: '
                        '${PageSizes.formatMm(_customWidthMm!)}×'
                        '${PageSizes.formatMm(_customHeightMm!)} mm'
                  : 'Har side ${PageSizes.minCustomMm.toInt()}–'
                        '${PageSizes.maxCustomMm.toInt()} mm ke darmiyan '
                        'honi chahiye.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: _customValid ? null : theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text('Print options', style: theme.textTheme.titleMedium),
          SwitchListTile(
            value: _pageNumbers,
            onChanged: (v) => setState(() => _pageNumbers = v),
            title: const Text('Page number (footer)'),
            subtitle: const Text(
              'Har page par sahi number; master footer wale page par double nahi hoga.',
            ),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
          SwitchListTile(
            value: _header,
            onChanged: (v) => setState(() => _header = v),
            title: const Text('Header (akhbar + date)'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
          SwitchListTile(
            value: _bleed,
            onChanged: (v) => setState(() => _bleed = v),
            title: const Text('Bleed 3 mm'),
            subtitle: const Text('Press printing ke liye kinare extra.'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
          SwitchListTile(
            value: _cropMarks,
            onChanged: (v) => setState(() => _cropMarks = v),
            title: const Text('Crop marks'),
            subtitle: const Text('Trim line ke nishan sheet par.'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _canExport ? _preview : null,
            icon: const Icon(Icons.preview_outlined),
            label: const Text('PDF preview dekhen'),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _canExport ? _share : null,
            icon: const Icon(Icons.share_outlined),
            label: Text(
              _busy ? 'PDF ban rahi hai…' : 'PDF bana kar share / save karen',
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _canExport ? _print : null,
            icon: const Icon(Icons.print_outlined),
            label: const Text('Print preview'),
          ),
          if (_status != null) ...[const SizedBox(height: 16), Text(_status!)],
          const SizedBox(height: 24),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Print notes (honest limits)',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  if (_fontCheck != null) ...[
                    Text(
                      'Fonts used: '
                      '${_fontCheck!.usedFamilies.isEmpty ? '—' : _fontCheck!.usedFamilies.join(', ')}'
                      '${_fontCheck!.unknownFamilies.isEmpty ? '' : '\nUnknown (Nastaliq fallback): ${_fontCheck!.unknownFamilies.join(', ')}'}'
                      '${_fontCheck!.embeddedFontCount == null ? '' : '\nEmbedded fonts in last PDF: ${_fontCheck!.embeddedFontCount} (text raster hai, ye theek hai)'}',
                    ),
                    const SizedBox(height: 8),
                  ],
                  const Text(
                    '• Ye PDF RGB colour mein banti hai. CMYK chahiye to '
                    'printing press / print shop ko PDF convert karni hogi — '
                    'app CMYK PDF nahi banati.\n'
                    '• Urdu text sahi shaping ke saath ~300 dpi image '
                    'ban kar PDF mein jata hai — fonts embed nahi hote '
                    'aur print shop ko font files nahi chahiyein.\n'
                    '• Har element apni exact jagah par jata hai — '
                    'masthead, banner, lines, headlines, text aur edited '
                    'photos sab shamil hain.',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
