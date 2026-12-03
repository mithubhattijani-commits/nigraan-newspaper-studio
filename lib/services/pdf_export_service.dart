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

/// Exact-layout PDF export.
///
/// Every [PageElement] is placed at its saved x/y/width/height, scaled
/// from page units to PDF points. Masthead, banner, line, headline, text
/// and image elements are all rendered (nothing is dropped or re-flowed).
/// Urdu text is rasterised with Flutter's HarfBuzz shaping using the
/// bundled OFL fonts (Noto Nastaliq Urdu / Gulzar / Noto Naskh Arabic),
/// because the `pdf` package has no OpenType GSUB shaping and would
/// break Nastaliq joining (or fail on missing presentation-form glyphs).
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

  static PdfPageFormat formatFor(NewspaperPage page, String size) {
    final base = size == 'A3' ? PdfPageFormat.a3 : PdfPageFormat.a4;
    final landscape = page.width > page.height;
    return PdfPageFormat(
      landscape ? base.height : base.width,
      landscape ? base.width : base.height,
      marginAll: 0,
    );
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
  static Future<pw.Widget> _styledText(
    PageElement e,
    double scale,
    double boxWidth,
    double boxHeight, {
    String? text,
    TextAlign? align,
    double? fontSize,
    int? colorValue,
    int? maxLines,
    bool fitSingleLine = false,
    bool centerVertically = false,
    double horizontalPadding = 0,
    double verticalPadding = 0,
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
    final strokeWidth = _num(e.extra['strokeWidth'], 0) * scale;
    final shadowBlur = _num(e.extra['shadowBlur'], 0) * scale;
    final shadowDx = _num(e.extra['shadowDx'], 0) * scale;
    final shadowDy = _num(e.extra['shadowDy'], 0) * scale;

    TextStyle style({bool stroke = false}) => TextStyle(
      fontFamily: e.fontFamily,
      fontFamilyFallback: const [
        'Noto Nastaliq Urdu',
        'Gulzar',
        'Noto Naskh Arabic',
      ],
      fontSize: baseSize,
      fontWeight: FontWeight.values[((e.fontWeight ~/ 100) - 1).clamp(0, 8)],
      color: stroke ? null : Color(colorValue ?? e.colorValue),
      foreground: stroke
          ? (Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = strokeWidth * 2
              ..color = Color(
                _num(e.extra['strokeColorValue'], 0xFF000000).toInt(),
              ))
          : null,
      height: e.lineHeight,
      letterSpacing: _num(e.extra['letterSpacing'], 0) * scale,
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

    // ~300 dpi, capped so a full-page element stays manageable.
    var pixelScale = 4.0;
    final pixels = boxWidth * boxHeight * pixelScale * pixelScale;
    if (pixels > 6000000) {
      pixelScale = math.sqrt(6000000 / (boxWidth * boxHeight));
    }
    pixelScale = pixelScale.clamp(1.0, 4.0);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(pixelScale);
    canvas.clipRect(Rect.fromLTWH(0, 0, boxWidth, boxHeight));
    canvas.translate(dx, dy);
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
      math.max(1, (boxWidth * pixelScale).ceil()),
      math.max(1, (boxHeight * pixelScale).ceil()),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    if (data == null) return pw.SizedBox(width: boxWidth, height: boxHeight);
    return pw.Image(
      pw.MemoryImage(data.buffer.asUint8List()),
      width: boxWidth,
      height: boxHeight,
      fit: pw.BoxFit.fill,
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
      decoration: _decoration(e, scale, color: PdfColors.white),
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

    var pixelScale = 4.0;
    final pixels = boxWidth * boxHeight * pixelScale * pixelScale;
    if (pixels > 6000000) {
      pixelScale = math.sqrt(6000000 / (boxWidth * boxHeight));
    }
    pixelScale = pixelScale.clamp(1.0, 4.0);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(pixelScale);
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
      math.max(1, (boxWidth * pixelScale).ceil()),
      math.max(1, (boxHeight * pixelScale).ceil()),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    if (data == null) return pw.SizedBox(width: boxWidth, height: boxHeight);
    final shapeImage = pw.Image(
      pw.MemoryImage(data.buffer.asUint8List()),
      width: boxWidth,
      height: boxHeight,
      fit: pw.BoxFit.fill,
    );
    if (e.text.trim().isEmpty) return shapeImage;
    return pw.Stack(
      fit: pw.StackFit.expand,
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
  }

  static Future<pw.Widget> _elementWidget(
    PageElement e,
    NewspaperProject project,
    NewspaperPage page,
    double scale,
    double boxWidth,
    double boxHeight,
  ) async {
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
            ),
            child: await _styledText(
              e,
              scale,
              boxWidth,
              boxHeight,
              text: e.text.isEmpty ? 'تصویر' : e.text,
              align: TextAlign.center,
              fontSize: math.min(e.fontSize, 20),
              colorValue: 0xFF5B6577,
              centerVertically: true,
              horizontalPadding: 6 * scale,
            ),
          );
        }
        final captionHeight = e.text.trim().isEmpty
            ? 0.0
            : math.min(boxHeight * 0.22, 34 * scale);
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
                    fontSize: math.min(e.fontSize, 18),
                    centerVertically: true,
                    horizontalPadding: 6 * scale,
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
        return pw.Container(decoration: _decoration(e, scale), child: photo);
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
                  verticalPadding: 4 * scale,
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
                    maxLines: 1,
                    fitSingleLine: true,
                    centerVertically: true,
                    horizontalPadding: 10 * scale,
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
            decoration: _decoration(
              e,
              scale,
              color: bg ?? const PdfColor.fromInt(0xFFB71C1C),
            ),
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
        final shown = displayText(project, e);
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

  static Future<Uint8List> buildPdf(
    NewspaperProject project, {
    String size = 'A4',
  }) async {
    try {
      await CustomFontService.loadAll();
    } catch (_) {}
    final doc = pw.Document(title: project.title);
    for (final page in project.pages) {
      final format = formatFor(page, size);
      final scale = format.width / page.width;
      // Hidden elements never print; layer order back-to-front.
      final elements = dt.visibleInLayerOrder(page.elements);
      final children = <pw.Widget>[
        pw.Positioned.fill(
          child: pw.Container(
            color: PdfColor.fromInt(page.backgroundColorValue),
          ),
        ),
      ];
      for (final e in elements) {
        final rect = elementRect(e, page, format);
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
          pw.Positioned(left: rect.left, top: rect.top, child: child),
        );
      }
      doc.addPage(
        pw.Page(
          pageFormat: format,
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
