import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/project.dart';
import 'designer_tools_service.dart' as dt;
import 'layout_tools.dart';
import 'text_style_presets.dart';
import 'word_features_service.dart' as wf;

/// Exact-layout PDF export.
///
/// Every [PageElement] is placed at its saved x/y/width/height, scaled
/// from page units to PDF points. Masthead, banner, line, headline, text
/// and image elements are all rendered (nothing is dropped or re-flowed).
/// Urdu text is rasterised with Flutter's HarfBuzz shaping using the
/// bundled OFL fonts (Noto Nastaliq Urdu / Gulzar / Noto Naskh Arabic),
/// because the `pdf` package has no OpenType GSUB shaping and would
/// break Nastaliq joining (or fail on missing presentation-form glyphs).
/// Print options layered on top of the exact-layout export.
///
/// [bleedMm] grows the sheet on every side and extends the page
/// background into the bleed (content stays at trim position, offset
/// by the bleed). [cropMarks] adds trim marks outside the bleed area
/// (2 mm gap + 5 mm marks), growing the sheet further. [headerFooter]
/// (null = off) stamps a running header/footer with real page numbers
/// on every page; a page that already carries master page-number /
/// header furniture is skipped for that line so nothing doubles up.
/// [startPageNumber] is the printed number of the first page.
class PdfExportOptions {
  const PdfExportOptions({
    this.bleedMm = 0,
    this.cropMarks = false,
    this.headerFooter,
    this.startPageNumber = 1,
  });

  final double bleedMm;
  final bool cropMarks;
  final wf.HeaderFooterConfig? headerFooter;
  final int startPageNumber;

  double get bleedPt => bleedMm.clamp(0, 10).toDouble() * PdfPageFormat.mm;

  /// Space reserved outside the bleed for crop marks (gap + length).
  double get markSpacePt => cropMarks ? 7 * PdfPageFormat.mm : 0;

  /// Distance from sheet edge to trim edge, per side.
  double get insetPt => bleedPt + markSpacePt;

  PdfPageFormat sheetFormat(PdfPageFormat trim) => insetPt == 0
      ? trim
      : PdfPageFormat(
          trim.width + insetPt * 2,
          trim.height + insetPt * 2,
          marginAll: 0,
        );
}

/// Result of [PdfExportService.checkFonts]: which families the project
/// uses, which are bundled/custom/unknown, and (when PDF bytes are
/// given) how many embedded font programs the file actually carries.
class PdfFontCheck {
  const PdfFontCheck({
    required this.usedFamilies,
    required this.unknownFamilies,
    required this.embeddedFontCount,
    required this.baseFontNames,
  });

  final List<String> usedFamilies;

  /// Used families that are neither bundled nor imported custom fonts;
  /// they render through the Nastaliq fallback chain.
  final List<String> unknownFamilies;

  /// `/FontFile*` streams found in the PDF bytes (null = not scanned).
  final int? embeddedFontCount;
  final List<String> baseFontNames;

  /// Urdu text is rasterised (HarfBuzz-shaped PNG) because the `pdf`
  /// package cannot shape Nastaliq, so a correct export normally has
  /// ZERO embedded fonts and needs none at print time.
  bool get textRasterised => true;
}

class PdfExportService {
  PdfExportService._();

  /// PDF rect (points) for [e] on [page] in a [format]-sized PDF page.
  static ({double left, double top, double width, double height}) elementRect(
    PageElement e,
    NewspaperPage page,
    PdfPageFormat format,
  ) {
    final sx = format.width / page.width;
    final sy = format.height / page.height;
    return (
      left: e.x * sx,
      top: e.y * sy,
      width: e.width * sx,
      height: e.height * sy,
    );
  }

  /// PDF format for a fixed [preset] at its exact physical size,
  /// oriented to match [page] (a landscape page gets a landscape
  /// sheet). A3/A4 keep the `pdf` package's exact constants.
  static PdfPageFormat formatForPreset(
    NewspaperPage page,
    PageSizePreset preset,
  ) {
    final (double w, double h) = switch (preset.id) {
      'a3' => (PdfPageFormat.a3.width, PdfPageFormat.a3.height),
      'a4' => (PdfPageFormat.a4.width, PdfPageFormat.a4.height),
      _ => (
        preset.widthMm * PdfPageFormat.mm,
        preset.heightMm * PdfPageFormat.mm,
      ),
    };
    final landscape = page.width > page.height;
    return PdfPageFormat(landscape ? h : w, landscape ? w : h, marginAll: 0);
  }

  /// PDF format at the page's own physical size (units @96 dpi →
  /// points), exactly as designed. This is what makes broadsheet,
  /// tabloid, berliner and custom pages print at true size.
  static PdfPageFormat formatForPage(NewspaperPage page) {
    // Detected presets use their EXACT mm (legacy rounded units would
    // give A4 595.5x842.25pt instead of 595.28x841.89, broadsheet
    // height 1638.75 instead of 1637.95). Custom pages convert units.
    final preset = PageSizes.detect(page.width, page.height);
    if (preset != null) return formatForPreset(page, preset);
    return PdfPageFormat(
      page.widthMm * PdfPageFormat.mm,
      page.heightMm * PdfPageFormat.mm,
      marginAll: 0,
    );
  }

  /// Bundled OFL families (pubspec fonts) available to the rasteriser.
  static const List<String> bundledFontFamilies = [
    'Noto Nastaliq Urdu',
    'Gulzar',
    'Noto Naskh Arabic',
  ];

  /// Font audit: families used vs bundled/imported, plus an embedded-
  /// font scan of [pdfBytes] when given. Honest result for this app:
  /// text is rasterised at ~300 dpi, so fonts are NOT embedded and
  /// print shops need no font files; unknown families fall back to
  /// Noto Nastaliq Urdu in the raster.
  static PdfFontCheck checkFonts(
    NewspaperProject project, {
    Uint8List? pdfBytes,
    Set<String> customFamilies = const {},
  }) {
    final used = <String>{
      for (final page in project.pages)
        for (final e in page.elements)
          if (e.text.trim().isNotEmpty) e.fontFamily,
    }.toList()..sort();
    final known = {...bundledFontFamilies, ...customFamilies};
    int? embedded;
    var baseFonts = <String>[];
    if (pdfBytes != null) {
      final raw = latin1.decode(pdfBytes, allowInvalid: true);
      embedded = RegExp(r'/FontFile[23]?\b').allMatches(raw).length;
      baseFonts = RegExp(
        r'/BaseFont\s*/([^\s/<>\[\]()]+)',
      ).allMatches(raw).map((m) => m.group(1)!).toSet().toList()..sort();
    }
    return PdfFontCheck(
      usedFamilies: used,
      unknownFamilies: [
        for (final f in used)
          if (!known.contains(f)) f,
      ],
      embeddedFontCount: embedded,
      baseFontNames: baseFonts,
    );
  }

  /// PDF format for an explicit custom millimetre size, as entered
  /// (clamped to [PageSizes.minCustomMm]..[PageSizes.maxCustomMm]).
  static PdfPageFormat formatForCustomMm(double widthMm, double heightMm) {
    final preset = PageSizes.custom(widthMm: widthMm, heightMm: heightMm);
    return PdfPageFormat(
      preset.widthMm * PdfPageFormat.mm,
      preset.heightMm * PdfPageFormat.mm,
      marginAll: 0,
    );
  }

  /// Resolves an export [size] for [page]. Accepts preset ids/names
  /// ('broadsheet', 'tabloid', 'berliner', 'A3', 'A4', any case) plus
  /// 'auto'/'custom'/'page' for the page's own physical size.
  /// Unknown values also fall back to the page's own size instead of
  /// silently shrinking everything onto A4.
  static PdfPageFormat formatFor(NewspaperPage page, String size) {
    final key = size.toLowerCase().replaceAll(RegExp(r'[\s\-_]'), '');
    if (key == PageSizes.autoId || key == PageSizes.customId || key == 'page') {
      return formatForPage(page);
    }
    final preset = PageSizes.byId(size);
    return preset == null ? formatForPage(page) : formatForPreset(page, preset);
  }

  static double _num(Object? v, double fallback) =>
      v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? fallback;

  /// Applies stored photo edits (crop aspect, quarter-turn rotation,
  /// brightness/contrast/saturation) to [bytes]. Returns edited JPEG
  /// bytes, or the original bytes if decoding/editing fails.
  ///
  /// When [boxAspect] (box width/height) is given and the element has
  /// an in-box crop (`imageZoom`/`imageOffsetX`/`imageOffsetY`), the
  /// exact visible region the designer shows is cropped out, so the
  /// PDF matches the pan/zoom the user chose.
  static Uint8List editedImageBytes(
    Uint8List bytes,
    Map<String, dynamic> extra, {
    double? boxAspect,
  }) {
    try {
      final brightness = _num(extra['brightness'], 0).clamp(-1.0, 1.0);
      final contrast = _num(extra['contrast'], 1).clamp(0.0, 2.0);
      final saturation = _num(extra['saturation'], 1).clamp(0.0, 2.0);
      final quarterTurns = (_num(extra['quarterTurns'], 0).round() % 4 + 4) % 4;
      final aspect = extra['aspectRatio'] is num
          ? (extra['aspectRatio'] as num).toDouble()
          : null;
      final zoom = _num(extra['imageZoom'], 1).clamp(1.0, 4.0);
      final offX = _num(extra['imageOffsetX'], 0).clamp(-1.0, 1.0);
      final offY = _num(extra['imageOffsetY'], 0).clamp(-1.0, 1.0);
      final hasCrop =
          boxAspect != null &&
          boxAspect > 0 &&
          (zoom > 1.001 || offX != 0 || offY != 0);
      if (brightness == 0 &&
          contrast == 1 &&
          saturation == 1 &&
          quarterTurns == 0 &&
          aspect == null &&
          !hasCrop) {
        return bytes;
      }
      var image = img.decodeImage(bytes);
      if (image == null) return bytes;
      image = img.bakeOrientation(image);
      if (aspect != null && aspect > 0) {
        final current = image.width / image.height;
        if (current > aspect) {
          final w = math.max(1, (image.height * aspect).round());
          image = img.copyCrop(
            image,
            x: (image.width - w) ~/ 2,
            y: 0,
            width: w,
            height: image.height,
          );
        } else if (current < aspect) {
          final h = math.max(1, (image.width / aspect).round());
          image = img.copyCrop(
            image,
            x: 0,
            y: (image.height - h) ~/ 2,
            width: image.width,
            height: h,
          );
        }
      }
      if (quarterTurns != 0) {
        image = img.copyRotate(image, angle: quarterTurns * 90);
      }
      if (hasCrop) {
        // Cover-crop to the box aspect at the pan alignment, then
        // shrink by 1/zoom around the same focal point — identical
        // maths to the designer's Transform.scale + alignment.
        final target = boxAspect;
        final current = image.width / image.height;
        double sw, sh;
        if (current > target) {
          sh = image.height.toDouble();
          sw = sh * target;
        } else {
          sw = image.width.toDouble();
          sh = sw / target;
        }
        final fx = (offX + 1) / 2;
        final fy = (offY + 1) / 2;
        final sx = (image.width - sw) * fx;
        final sy = (image.height - sh) * fy;
        final cw = math.max(1, (sw / zoom).round());
        final ch = math.max(1, (sh / zoom).round());
        final cx = (sx + fx * sw * (1 - 1 / zoom))
            .round()
            .clamp(0, math.max(0, image.width - cw))
            .toInt();
        final cy = (sy + fy * sh * (1 - 1 / zoom))
            .round()
            .clamp(0, math.max(0, image.height - ch))
            .toInt();
        image = img.copyCrop(image, x: cx, y: cy, width: cw, height: ch);
      }
      if (brightness != 0 || contrast != 1 || saturation != 1) {
        // Photo studio brightness is additive (-1..1); image package
        // brightness is a multiplier (1 = unchanged), so map it across.
        image = img.adjustColor(
          image,
          brightness: 1 + brightness,
          contrast: contrast,
          saturation: saturation,
        );
      }
      return img.encodeJpg(image, quality: 92);
    } catch (_) {
      return bytes;
    }
  }

  static TextAlign _flutterAlign(String a) => switch (a) {
    'left' => TextAlign.left,
    'center' => TextAlign.center,
    'justify' => TextAlign.justify,
    _ => TextAlign.right,
  };

  /// Rasterises one text block with correct Urdu shaping at print
  /// resolution, sized exactly to its PDF box.
  ///
  /// Mirrors the designer's canvas text: bold/italic/underline,
  /// line highlight (`highlightMode == 'line'` marker behind each
  /// line; `'bg'` is the box background, handled by the container
  /// decoration), outline stroke and shadow. [applyTextEffects] /
  /// [applyOutlineShadow] turn those off for the plain texts the
  /// designer renders without them (masthead date line, photo
  /// caption, placeholder).
  ///
  /// The raster is padded by a bleed margin and positioned back over
  /// the box with overflow visible, so outline/shadow/italic glyph
  /// overhang is not clipped at the box edge (the designer canvas
  /// lets it spill too). Layout size stays exactly the box.
  static Future<pw.Widget> _styledText(
    PageElement e,
    double scale,
    double boxWidth,
    double boxHeight, {
    String? text,
    TextAlign? align,
    double? fontSize,
    int? colorValue,
    int? fontWeight,
    double? lineHeight,
    int? maxLines,
    bool fitSingleLine = false,
    bool centerVertically = false,
    double horizontalPadding = 0,
    double verticalPadding = 0,
    bool applyTextEffects = true,
    bool applyOutlineShadow = true,
    bool applyLetterSpacing = true,
    bool ellipsis = false,
  }) async {
    final value = text ?? e.text;
    if (value.isEmpty || boxWidth <= 0 || boxHeight <= 0) {
      return pw.SizedBox(width: boxWidth, height: boxHeight);
    }
    final direction = e.textDirection == 'ltr'
        ? TextDirection.ltr
        : TextDirection.rtl;
    final textAlign = align ?? _flutterAlign(e.alignment);
    final baseSize = (fontSize ?? e.fontSize) * scale;
    final strokeWidth = applyOutlineShadow
        ? _num(e.extra['strokeWidth'], 0) * scale
        : 0.0;
    final shadowBlur = applyOutlineShadow
        ? _num(e.extra['shadowBlur'], 0) * scale
        : 0.0;
    final shadowDx = applyOutlineShadow
        ? _num(e.extra['shadowDx'], 0) * scale
        : 0.0;
    final shadowDy = applyOutlineShadow
        ? _num(e.extra['shadowDy'], 0) * scale
        : 0.0;
    final italic = applyTextEffects && e.extra['italic'] == true;
    final underline = applyTextEffects && e.extra['underline'] == true;
    final highlight =
        applyTextEffects && e.extra['highlightMode']?.toString() == 'line'
        ? Color(_num(e.extra['highlightColorValue'], 0xFFFFFF00).toInt())
        : null;
    final fillColor = Color(colorValue ?? e.colorValue);

    TextStyle style({bool stroke = false}) => TextStyle(
      fontFamily: e.fontFamily,
      fontFamilyFallback: const [
        'Noto Nastaliq Urdu',
        'Gulzar',
        'Noto Naskh Arabic',
      ],
      fontSize: baseSize,
      fontWeight: FontWeight
          .values[(((fontWeight ?? e.fontWeight) ~/ 100) - 1).clamp(0, 8)],
      fontStyle: italic ? FontStyle.italic : FontStyle.normal,
      decoration: underline ? TextDecoration.underline : null,
      decorationColor: fillColor,
      color: stroke ? null : fillColor,
      backgroundColor: stroke ? null : highlight,
      foreground: stroke
          ? (Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = strokeWidth * 2
              ..color = Color(
                _num(e.extra['strokeColorValue'], 0xFF000000).toInt(),
              ))
          : null,
      height: lineHeight ?? e.lineHeight,
      letterSpacing: applyLetterSpacing
          ? _num(e.extra['letterSpacing'], 0) * scale
          : 0,
      shadows: !stroke && (shadowBlur > 0 || shadowDx != 0 || shadowDy != 0)
          ? [
              Shadow(
                color: Color(
                  _num(e.extra['shadowColorValue'], 0xFF000000).toInt(),
                ),
                blurRadius: shadowBlur,
                offset: Offset(shadowDx, shadowDy),
              ),
            ]
          : null,
    );

    TextPainter painter({bool stroke = false}) => TextPainter(
      text: TextSpan(
        text: value,
        style: style(stroke: stroke),
      ),
      textAlign: textAlign,
      textDirection: direction,
      maxLines: maxLines,
      ellipsis: ellipsis && maxLines != null ? '…' : null,
    );

    final availW = math.max(1.0, boxWidth - horizontalPadding * 2);
    final availH = math.max(1.0, boxHeight - verticalPadding * 2);
    final fill = painter();
    if (fitSingleLine) {
      fill.layout(maxWidth: double.infinity);
    } else {
      fill.layout(maxWidth: availW);
    }
    var drawScale = 1.0;
    if (fitSingleLine && (fill.width > availW || fill.height > availH)) {
      drawScale = math.min(availW / fill.width, availH / fill.height);
    }
    final drawnW = fill.width * drawScale;
    final drawnH = fill.height * drawScale;
    final dx = switch (textAlign) {
      TextAlign.left => horizontalPadding,
      TextAlign.center => (boxWidth - drawnW) / 2,
      _ => boxWidth - horizontalPadding - drawnW,
    };
    final dy = centerVertically ? (boxHeight - drawnH) / 2 : verticalPadding;

    // Bleed so outline (extends strokeWidth past the glyph), shadow
    // (offset + blur) and italic/Nastaliq overhang survive instead of
    // being clipped at the box edge. Capped for corrupt extra values.
    final bleed = math.min(
      48.0 * scale + 4,
      strokeWidth +
          math.max(shadowDx.abs(), shadowDy.abs()) +
          shadowBlur * 1.5 +
          baseSize * 0.12 +
          2,
    );
    final rasterW = boxWidth + bleed * 2;
    final rasterH = boxHeight + bleed * 2;

    // ~300 dpi, capped so a full-page element stays manageable.
    var pixelScale = 4.0;
    final pixels = rasterW * rasterH * pixelScale * pixelScale;
    if (pixels > 6000000) {
      pixelScale = math.sqrt(6000000 / (rasterW * rasterH));
    }
    pixelScale = pixelScale.clamp(1.0, 4.0);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(pixelScale);
    canvas.clipRect(Rect.fromLTWH(0, 0, rasterW, rasterH));
    canvas.translate(bleed + dx, bleed + dy);
    canvas.scale(drawScale);
    if (strokeWidth > 0) {
      final strokePainter = painter(stroke: true);
      if (fitSingleLine) {
        strokePainter.layout(maxWidth: double.infinity);
      } else {
        strokePainter.layout(maxWidth: availW);
      }
      strokePainter.paint(canvas, Offset.zero);
    }
    fill.paint(canvas, Offset.zero);
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      math.max(1, (rasterW * pixelScale).ceil()),
      math.max(1, (rasterH * pixelScale).ceil()),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    if (data == null) return pw.SizedBox(width: boxWidth, height: boxHeight);
    return pw.Stack(
      overflow: pw.Overflow.visible,
      children: [
        pw.SizedBox(width: boxWidth, height: boxHeight),
        pw.Positioned(
          left: -bleed,
          top: -bleed,
          child: pw.Image(
            pw.MemoryImage(data.buffer.asUint8List()),
            width: rasterW,
            height: rasterH,
            fit: pw.BoxFit.fill,
          ),
        ),
      ],
    );
  }

  /// Gradient fill from `extra['gradient']` (designer_tools), or null.
  /// pw.Alignment y grows upward (topLeft = (-1, 1)), opposite of the
  /// screen, so the direction's y is flipped here.
  static pw.LinearGradient? _gradient(PageElement e) {
    final g = dt.gradientOf(e);
    if (g == null) return null;
    final (dx, dy) = g.direction;
    return pw.LinearGradient(
      begin: pw.Alignment(-dx, dy),
      end: pw.Alignment(dx, -dy),
      colors: [for (final c in g.colors) PdfColor.fromInt(c)],
      stops: g.stops,
    );
  }

  static pw.BoxDecoration _decoration(
    PageElement e,
    double scale, {
    PdfColor? color,
    bool imageDefaultBorder = false,
  }) {
    final preset = borderPresetOf(e);
    final shape = e.type == 'image' ? shapeOf(e) : 'rect';
    // Photos keep their pixels; gradient fills apply to box elements.
    final gradient = e.type == 'image' ? null : _gradient(e);
    return pw.BoxDecoration(
      color: gradient == null ? color : null,
      gradient: gradient,
      shape: shape == 'oval' ? pw.BoxShape.circle : pw.BoxShape.rectangle,
      borderRadius: shape == 'rounded'
          ? pw.BorderRadius.circular(22 * scale)
          : null,
      border: preset.width > 0
          ? pw.Border.all(
              color: PdfColor.fromInt(preset.colorValue),
              width: math.max(0.75, preset.width * scale),
            )
          : imageDefaultBorder
          ? pw.Border.all(
              color: const PdfColor.fromInt(0xFF9AA3B2),
              width: math.max(0.75, scale),
            )
          : null,
    );
  }

  static pw.Widget _withBorder(
    PageElement e,
    double scale,
    double boxWidth,
    double boxHeight,
    pw.Widget child,
  ) {
    final preset = borderPresetOf(e);
    if (!preset.isDouble) return child;
    final inset = 5 * scale;
    return pw.Stack(
      fit: pw.StackFit.expand,
      overflow: pw.Overflow.visible,
      children: [
        child,
        pw.Positioned(
          left: inset,
          top: inset,
          child: pw.Container(
            width: math.max(0, boxWidth - inset * 2),
            height: math.max(0, boxHeight - inset * 2),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(
                color: PdfColor.fromInt(preset.colorValue),
                width: math.max(0.6, 1.5 * scale),
              ),
            ),
          ),
        ),
      ],
    );
  }

  static Future<pw.Widget> _tableWidget(
    PageElement e,
    double scale,
    double boxWidth,
    double boxHeight,
  ) async {
    final rows = parseTableRows(e.text);
    final cellW = boxWidth / rows.first.length;
    final cellH = boxHeight / rows.length;
    final tableRows = <pw.TableRow>[];
    for (var r = 0; r < rows.length; r++) {
      final cells = <pw.Widget>[];
      // RTL table: pehla khana right par (PDF table LTR hai, ulta rakho).
      for (var c = rows[r].length - 1; c >= 0; c--) {
        cells.add(
          pw.Container(
            width: cellW,
            height: cellH,
            color: r == 0 ? const PdfColor.fromInt(0xFF14532D) : null,
            child: await _styledText(
              e,
              scale,
              cellW,
              cellH,
              text: rows[r][c],
              align: TextAlign.center,
              colorValue: r == 0 ? 0xFFFFFFFF : e.colorValue,
              // Designer table cells go through its full styled text:
              // header bold, body element weight, italic/underline/
              // line-highlight/outline/shadow/spacing all apply.
              fontWeight: r == 0 ? 800 : e.fontWeight,
              maxLines: 1,
              fitSingleLine: true,
              centerVertically: true,
              horizontalPadding: 4 * scale,
            ),
          ),
        );
      }
      tableRows.add(pw.TableRow(children: cells));
    }
    return pw.Container(
      // Table BG: element background wins, white only as default
      // (gradient still overrides, as in the designer).
      decoration: _decoration(
        e,
        scale,
        color: e.backgroundColorValue == null
            ? PdfColors.white
            : PdfColor.fromInt(e.backgroundColorValue!),
      ),
      child: pw.Table(
        border: pw.TableBorder.all(
          color: const PdfColor.fromInt(0xFF111111),
          width: math.max(0.6, 1.2 * scale),
        ),
        children: tableRows,
      ),
    );
  }

  /// `type:'shape'` element (rectangle/circle/star/arrow/ribbon/line):
  /// polygon points scaled into the box, ellipse, gradient or solid
  /// fill, stroke and shadow — rasterised like text so the PDF matches
  /// the canvas painter exactly. Optional text is overlaid centred.
  static Future<pw.Widget> _shapeWidget(
    PageElement e,
    double scale,
    double boxWidth,
    double boxHeight,
  ) async {
    final def = dt.shapeDefOf(dt.shapeKindOf(e) ?? dt.ShapeKind.rectangle);
    final gradient = dt.gradientOf(e);
    final strokeWidth = _num(e.extra['strokeWidth'], 0) * scale;
    final shadowBlur = _num(e.extra['shadowBlur'], 0) * scale;
    final shadowDx = _num(e.extra['shadowDx'], 0) * scale;
    final shadowDy = _num(e.extra['shadowDy'], 0) * scale;

    Path pathFor(Rect rect) {
      if (def.isEllipse) return Path()..addOval(rect);
      if (def.points.isEmpty) return Path()..addRect(rect);
      final path = Path();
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
      return path..close();
    }

    // Bleed-padded raster (see _styledText) so the shape's shadow
    // and stroke are not cut at the box edge.
    final bleed = math.min(
      48.0 * scale + 4,
      strokeWidth +
          math.max(shadowDx.abs(), shadowDy.abs()) +
          shadowBlur * 1.5 +
          2,
    );
    final rasterW = boxWidth + bleed * 2;
    final rasterH = boxHeight + bleed * 2;
    var pixelScale = 4.0;
    final pixels = rasterW * rasterH * pixelScale * pixelScale;
    if (pixels > 6000000) {
      pixelScale = math.sqrt(6000000 / (rasterW * rasterH));
    }
    pixelScale = pixelScale.clamp(1.0, 4.0);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(pixelScale);
    canvas.translate(bleed, bleed);
    final inset = strokeWidth / 2;
    final rect = Rect.fromLTWH(
      inset,
      inset,
      math.max(0, boxWidth - strokeWidth),
      math.max(0, boxHeight - strokeWidth),
    );
    final path = pathFor(rect);
    if (shadowBlur > 0 || shadowDx != 0 || shadowDy != 0) {
      canvas.save();
      canvas.translate(shadowDx, shadowDy);
      canvas.drawPath(
        path,
        Paint()
          ..color = Color(_num(e.extra['shadowColorValue'], 0x66000000).toInt())
          ..maskFilter = shadowBlur > 0
              ? MaskFilter.blur(BlurStyle.normal, shadowBlur)
              : null,
      );
      canvas.restore();
    }
    final fill = Paint();
    if (gradient != null) {
      final (dx, dy) = gradient.direction;
      final center = Offset(boxWidth / 2, boxHeight / 2);
      fill.shader = ui.Gradient.linear(
        center - Offset(dx * boxWidth / 2, dy * boxHeight / 2),
        center + Offset(dx * boxWidth / 2, dy * boxHeight / 2),
        [for (final c in gradient.colors) Color(c)],
        gradient.stops,
      );
    } else {
      fill.color = Color(e.backgroundColorValue ?? 0xFF14532D);
    }
    canvas.drawPath(path, fill);
    if (strokeWidth > 0) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..color = Color(e.colorValue),
      );
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      math.max(1, (rasterW * pixelScale).ceil()),
      math.max(1, (rasterH * pixelScale).ceil()),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    if (data == null) return pw.SizedBox(width: boxWidth, height: boxHeight);
    final shapeImage = pw.Stack(
      overflow: pw.Overflow.visible,
      children: [
        pw.SizedBox(width: boxWidth, height: boxHeight),
        pw.Positioned(
          left: -bleed,
          top: -bleed,
          child: pw.Image(
            pw.MemoryImage(data.buffer.asUint8List()),
            width: rasterW,
            height: rasterH,
            fit: pw.BoxFit.fill,
          ),
        ),
      ],
    );
    final pw.Widget content = e.text.trim().isEmpty
        ? shapeImage
        : pw.Stack(
            fit: pw.StackFit.expand,
            overflow: pw.Overflow.visible,
            children: [
              shapeImage,
              pw.Positioned.fill(
                child: await _styledText(
                  e,
                  scale,
                  boxWidth,
                  boxHeight,
                  align: TextAlign.center,
                  centerVertically: true,
                  horizontalPadding: 8 * scale,
                ),
              ),
            ],
          );
    // Border preset around the shape box (designer container border
    // + double-border inner line), separate from the shape's own
    // strokeWidth outline in the raster.
    final preset = borderPresetOf(e);
    return _withBorder(
      e,
      scale,
      boxWidth,
      boxHeight,
      pw.Container(
        decoration: pw.BoxDecoration(
          border: preset.width > 0
              ? pw.Border.all(
                  color: PdfColor.fromInt(preset.colorValue),
                  width: math.max(0.75, preset.width * scale),
                )
              : null,
        ),
        child: content,
      ),
    );
  }

  static Future<pw.Widget> _elementWidget(
    PageElement e,
    NewspaperProject project,
    NewspaperPage page,
    double scale,
    double boxWidth,
    double boxHeight, {
    int pageIndex = 0,
    int totalPages = 1,
  }) async {
    final bg = e.backgroundColorValue == null
        ? null
        : PdfColor.fromInt(e.backgroundColorValue!);
    switch (e.type) {
      case 'shape':
        return _shapeWidget(e, scale, boxWidth, boxHeight);
      case 'line':
        final gradient = _gradient(e);
        return gradient == null
            ? pw.Container(color: PdfColor.fromInt(e.colorValue))
            : pw.Container(decoration: pw.BoxDecoration(gradient: gradient));
      case 'image':
        final path = e.imagePath;
        Uint8List? bytes;
        if (path != null && path.isNotEmpty) {
          try {
            final file = File(path);
            if (await file.exists()) {
              bytes = editedImageBytes(
                await file.readAsBytes(),
                e.extra,
                boxAspect: e.height > 0 ? e.width / e.height : null,
              );
            }
          } catch (_) {
            bytes = null;
          }
        }
        if (bytes == null) {
          return pw.Container(
            decoration: _decoration(
              e,
              scale,
              color: const PdfColor.fromInt(0xFFE8EAF0),
              imageDefaultBorder: true,
            ),
            child: await _styledText(
              e,
              scale,
              boxWidth,
              boxHeight,
              // Designer placeholder text/style (icon not in PDF).
              text: e.text.isEmpty ? 'Photo lagayein' : e.text,
              align: TextAlign.center,
              fontSize: 17,
              colorValue: 0xFF5B6577,
              maxLines: 2,
              ellipsis: true,
              centerVertically: true,
              horizontalPadding: 6 * scale,
              applyTextEffects: false,
              applyOutlineShadow: false,
              applyLetterSpacing: false,
            ),
          );
        }
        // Designer caption strip: 17-unit text, max 2 lines, white
        // 80% bar at the photo bottom, 6/2 padding.
        final captionLines = e.text.trim().isEmpty
            ? 0
            : math.min(
                2,
                math.max(
                  1,
                  (e.text.length / math.max(1, boxWidth / (17 * scale * 0.5)))
                      .ceil(),
                ),
              );
        final captionHeight = captionLines == 0
            ? 0.0
            : math.min(
                boxHeight * 0.5,
                (captionLines * 17 * e.lineHeight + 4) * scale,
              );
        final shape = shapeOf(e);
        pw.Widget photo = pw.Stack(
          fit: pw.StackFit.expand,
          children: [
            pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.cover),
            if (captionHeight > 0)
              pw.Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: pw.Container(
                  height: captionHeight,
                  color: const PdfColor.fromInt(0xCCFFFFFF),
                  child: await _styledText(
                    e,
                    scale,
                    boxWidth,
                    captionHeight,
                    align: TextAlign.center,
                    fontSize: 17,
                    colorValue: 0xFF000000,
                    maxLines: 2,
                    ellipsis: true,
                    horizontalPadding: 6 * scale,
                    verticalPadding: 2 * scale,
                    applyTextEffects: false,
                    applyOutlineShadow: false,
                    applyLetterSpacing: false,
                  ),
                ),
              ),
          ],
        );
        if (shape == 'oval') {
          photo = pw.ClipOval(child: photo);
        } else if (shape == 'rounded') {
          photo = pw.ClipRRect(
            horizontalRadius: 22 * scale,
            verticalRadius: 22 * scale,
            child: photo,
          );
        }
        return pw.Container(
          decoration: _decoration(e, scale, imageDefaultBorder: true),
          child: photo,
        );
      case 'masthead':
        final banner = e.extra['banner']?.toString() ?? project.tagline;
        // Master peshani ke neeche tagline/date alag elements hain.
        final dateLine = e.extra['master'] == true
            ? ''
            : [
                if (banner.isNotEmpty) banner,
                if (project.date.isNotEmpty) project.date,
                if (project.edition.isNotEmpty) project.edition,
                if (project.issueNumber.isNotEmpty)
                  'شمارہ ${project.issueNumber}',
                if (project.price.isNotEmpty) project.price,
                page.sizeLabel,
              ].join(' • ');
        final dateHeight = dateLine.isEmpty ? 0.0 : boxHeight * 0.28;
        return pw.Container(
          decoration: _decoration(e, scale, color: bg),
          child: pw.Column(
            children: [
              pw.SizedBox(
                width: boxWidth,
                height: boxHeight - dateHeight,
                child: await _styledText(
                  e,
                  scale,
                  boxWidth,
                  boxHeight - dateHeight,
                  text: e.text.isEmpty ? project.newspaperName : e.text,
                  align: TextAlign.center,
                  maxLines: 1,
                  fitSingleLine: true,
                  centerVertically: true,
                  horizontalPadding: 10 * scale,
                  verticalPadding: 6 * scale,
                ),
              ),
              if (dateHeight > 0)
                pw.SizedBox(
                  width: boxWidth,
                  height: dateHeight,
                  child: await _styledText(
                    e,
                    scale,
                    boxWidth,
                    dateHeight,
                    text: dateLine,
                    align: TextAlign.center,
                    fontSize: 17,
                    fontWeight: 600,
                    maxLines: 1,
                    fitSingleLine: true,
                    centerVertically: true,
                    horizontalPadding: 10 * scale,
                    applyTextEffects: false,
                    applyOutlineShadow: false,
                    applyLetterSpacing: false,
                  ),
                ),
            ],
          ),
        );
      case 'banner':
        return _withBorder(
          e,
          scale,
          boxWidth,
          boxHeight,
          pw.Container(
            // BG off (null background) stays transparent — no
            // hardcoded red fallback, matching the designer.
            decoration: _decoration(e, scale, color: bg),
            child: await _styledText(
              e,
              scale,
              boxWidth,
              boxHeight,
              align: TextAlign.center,
              maxLines: 1,
              fitSingleLine: true,
              centerVertically: true,
              horizontalPadding: insetOf(e) * scale,
            ),
          ),
        );
      case 'headline':
        return _withBorder(
          e,
          scale,
          boxWidth,
          boxHeight,
          pw.Container(
            decoration: _decoration(e, scale, color: bg),
            child: await _styledText(
              e,
              scale,
              boxWidth,
              boxHeight,
              centerVertically: true,
              maxLines: e.extra['autoFit'] == true ? 1 : null,
              fitSingleLine: e.extra['autoFit'] == true,
              horizontalPadding: insetOf(e) * scale,
            ),
          ),
        );
      case 'table':
        return _tableWidget(e, scale, boxWidth, boxHeight);
      default: // text and any unknown type: render its text, never drop it
        var shown = displayText(project, e);
        if (e.extra['master'] == true) {
          // Master furniture is regenerated for THIS page position, so
          // duplicate/reorder can never print a stale number/date.
          shown = switch (e.extra['kind']) {
            'page-number' => wf.HeaderFooterGenerator.footerFor(
              project,
              pageIndex + 1,
              totalPages,
            ),
            'date-line' => wf.HeaderFooterGenerator.dateEditionText(project),
            _ =>
              shown
                  .replaceAll(
                    '{page}',
                    wf.HeaderFooterGenerator.pageNumberText(
                      pageIndex + 1,
                      totalPages,
                      style: wf.PageNumberStyle.plain,
                    ),
                  )
                  .replaceAll(
                    '{date}',
                    wf.HeaderFooterGenerator.dateEditionText(project),
                  ),
          };
        }
        final partner = wrapPartner(page, e);
        if (partner != null && partner.type == 'image') {
          // Runaround PDF mein bhi: text photo ke gird bands mein.
          final segments = wrapSegments(
            textElement: e,
            photo: partner,
            text: shown,
            offset: wrapOffsetOf(e),
          );
          final children = <pw.Widget>[];
          for (final seg in segments) {
            children.add(
              pw.Positioned(
                left: seg.x * scale,
                top: seg.y * scale,
                child: pw.SizedBox(
                  width: seg.width * scale,
                  height: seg.height * scale,
                  child: await _styledText(
                    e,
                    scale,
                    seg.width * scale,
                    seg.height * scale,
                    text: seg.text,
                    horizontalPadding: insetOf(e) * scale,
                    verticalPadding: insetOf(e) * scale,
                  ),
                ),
              ),
            );
          }
          return _withBorder(
            e,
            scale,
            boxWidth,
            boxHeight,
            pw.Container(
              decoration: _decoration(e, scale, color: bg),
              child: pw.Stack(
                fit: pw.StackFit.expand,
                overflow: pw.Overflow.clip,
                children: children,
              ),
            ),
          );
        }
        return _withBorder(
          e,
          scale,
          boxWidth,
          boxHeight,
          pw.Container(
            decoration: _decoration(e, scale, color: bg),
            child: await _styledText(
              e,
              scale,
              boxWidth,
              boxHeight,
              text: shown,
              horizontalPadding: insetOf(e) * scale,
              verticalPadding: insetOf(e) * scale,
            ),
          ),
        );
    }
  }

  /// Crop marks at the trim corners: 2 mm gap from trim/bleed edge,
  /// 5 mm long, hairline. [inset] = sheet edge → trim edge distance.
  static List<pw.Widget> _cropMarks(PdfPageFormat trim, double inset) {
    const gap = 2 * PdfPageFormat.mm;
    const len = 5 * PdfPageFormat.mm;
    const t = 0.5; // hairline pt
    final x0 = inset, y0 = inset;
    final x1 = inset + trim.width, y1 = inset + trim.height;
    pw.Widget h(double left, double top) => pw.Positioned(
      left: left,
      top: top - t / 2,
      child: pw.Container(width: len, height: t, color: PdfColors.black),
    );
    pw.Widget v(double left, double top) => pw.Positioned(
      left: left - t / 2,
      top: top,
      child: pw.Container(width: t, height: len, color: PdfColors.black),
    );
    return [
      // horizontal marks (left/right of each trim corner)
      h(x0 - gap - len, y0), h(x1 + gap, y0),
      h(x0 - gap - len, y1), h(x1 + gap, y1),
      // vertical marks (above/below each trim corner)
      v(x0, y0 - gap - len), v(x0, y1 + gap),
      v(x1, y0 - gap - len), v(x1, y1 + gap),
    ];
  }

  /// Running header/footer line stamped inside the trim area.
  static Future<pw.Widget> _headerFooterLine(
    String text,
    double trimWidth,
    double scale,
  ) async {
    final e = PageElement(
      id: 'hf',
      type: 'text',
      text: text,
      fontSize: 14,
      fontWeight: 600,
      alignment: 'center',
    );
    final h = 20 * scale;
    return pw.SizedBox(
      width: trimWidth,
      height: h,
      child: await _styledText(
        e,
        scale,
        trimWidth,
        h,
        align: TextAlign.center,
        maxLines: 1,
        fitSingleLine: true,
        centerVertically: true,
        horizontalPadding: 24 * scale,
        applyTextEffects: false,
        applyOutlineShadow: false,
        applyLetterSpacing: false,
      ),
    );
  }

  /// Builds the PDF. [size] is a preset id/name ('broadsheet',
  /// 'tabloid', 'berliner', 'A3', 'A4') forcing every page onto that
  /// sheet, or 'auto' (default) / 'custom' exporting each page at its
  /// own exact physical size — so mixed-size projects keep every page
  /// true. [customWidthMm]+[customHeightMm] (both required) override
  /// [size] with one explicit custom sheet for all pages. [options]
  /// adds bleed/crop marks and running header/footer page numbering.
  static Future<Uint8List> buildPdf(
    NewspaperProject project, {
    String size = PageSizes.autoId,
    double? customWidthMm,
    double? customHeightMm,
    PdfExportOptions options = const PdfExportOptions(),
  }) async {
    try {
      await CustomFontService.loadAll();
    } catch (_) {}
    final doc = pw.Document(title: project.title);
    final customFormat = (customWidthMm != null && customHeightMm != null)
        ? formatForCustomMm(customWidthMm, customHeightMm)
        : null;
    final total = project.pages.length;
    for (var i = 0; i < total; i++) {
      final page = project.pages[i];
      final trim = customFormat ?? formatFor(page, size);
      final sheet = options.sheetFormat(trim);
      final inset = options.insetPt;
      final scale = trim.width / page.width;
      // Hidden elements never print; layer order back-to-front.
      final elements = dt.visibleInLayerOrder(page.elements);
      final children = <pw.Widget>[
        // Background fills the whole sheet, extending into the bleed.
        pw.Positioned.fill(
          child: pw.Container(
            color: PdfColor.fromInt(page.backgroundColorValue),
          ),
        ),
      ];
      for (final e in elements) {
        final rect = elementRect(e, page, trim);
        pw.Widget child = pw.SizedBox(
          width: rect.width,
          height: rect.height,
          child: await _elementWidget(
            e,
            project,
            page,
            scale,
            rect.width,
            rect.height,
            pageIndex: i,
            totalPages: total,
          ),
        );
        if (e.rotation != 0) {
          child = pw.Transform.rotate(
            angle: e.rotation * math.pi / 180,
            child: child,
          );
        }
        final opacity = dt.opacityOf(e);
        if (opacity < 1) {
          child = pw.Opacity(opacity: opacity, child: child);
        }
        children.add(
          pw.Positioned(
            left: inset + rect.left,
            top: inset + rect.top,
            child: child,
          ),
        );
      }
      final hf = options.headerFooter;
      if (hf != null) {
        final printed = options.startPageNumber + i;
        final hasMasterNumber = elements.any(
          (e) => e.extra['master'] == true && e.extra['kind'] == 'page-number',
        );
        final hasHeader = elements.any((e) => e.extra['role'] == 'header');
        final header = hasHeader
            ? ''
            : wf.HeaderFooterGenerator.headerFor(
                project,
                printed,
                options.startPageNumber + total - 1,
                hf,
              );
        final footer = hasMasterNumber
            ? ''
            : wf.HeaderFooterGenerator.footerFor(
                project,
                printed,
                options.startPageNumber + total - 1,
                hf,
              );
        if (header.trim().isNotEmpty) {
          children.add(
            pw.Positioned(
              left: inset,
              top: inset + 4 * PdfPageFormat.mm,
              child: await _headerFooterLine(header, trim.width, scale),
            ),
          );
        }
        if (footer.trim().isNotEmpty) {
          children.add(
            pw.Positioned(
              left: inset,
              top: inset + trim.height - 4 * PdfPageFormat.mm - 20 * scale,
              child: await _headerFooterLine(footer, trim.width, scale),
            ),
          );
        }
      }
      if (options.cropMarks) children.addAll(_cropMarks(trim, inset));
      doc.addPage(
        pw.Page(
          pageFormat: sheet,
          build: (_) => pw.Stack(
            fit: pw.StackFit.expand,
            overflow: pw.Overflow.clip,
            children: children,
          ),
        ),
      );
    }
    return doc.save();
  }
}
