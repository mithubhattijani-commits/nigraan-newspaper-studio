import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../models/project.dart';
import '../services/pdf_export_service.dart';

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
  late String _size; // 'A3' | 'A4' — page size se auto

  @override
  void initState() {
    super.initState();
    final pages = widget.project?.pages;
    final first = (pages == null || pages.isEmpty) ? null : pages.first;
    _size = (first != null && (first.width > 1200 || first.height > 1200))
        ? 'A3'
        : 'A4';
  }

  bool _busy = false;
  String? _status;

  PdfPageFormat get _format {
    final project = widget.project;
    if (project == null || project.pages.isEmpty) {
      return _size == 'A3' ? PdfPageFormat.a3 : PdfPageFormat.a4;
    }
    return PdfExportService.formatFor(project.pages.first, _size);
  }

  Future<Uint8List> _buildPdf() =>
      PdfExportService.buildPdf(widget.project!, size: _size);

  String get _filename {
    final safe = (widget.project?.title ?? 'newspaper')
        .replaceAll(RegExp(r'[^\w\- ]'), '')
        .trim()
        .replaceAll(' ', '_');
    return '${safe.isEmpty ? 'newspaper' : safe}_$_size.pdf';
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
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'A4', label: Text('A4')),
              ButtonSegment(value: 'A3', label: Text('A3')),
            ],
            selected: {_size},
            onSelectionChanged: (s) => setState(() => _size = s.first),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: (project == null || _busy) ? null : _share,
            icon: const Icon(Icons.share_outlined),
            label: Text(
              _busy ? 'PDF ban rahi hai…' : 'PDF bana kar share / save karen',
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: (project == null || _busy) ? null : _print,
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
                  const Text(
                    '• Ye PDF RGB colour mein banti hai. CMYK chahiye to '
                    'printing press / print shop ko PDF convert karni hogi — '
                    'app CMYK PDF nahi banati.\n'
                    '• Bundled Urdu fonts (Noto Nastaliq Urdu, Gulzar, '
                    'Noto Naskh Arabic) PDF mein embed hote hain.\n'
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
