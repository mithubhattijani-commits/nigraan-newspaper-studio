/// Reusable newspaper text/headline styles.
///
/// A style captures everything a user needs to recreate reference-style
/// Urdu newspaper design themselves: Nastaliq/Naskh (or imported custom)
/// font, size, weight, colour, background bar/box, outline (stroke),
/// shadow, letter spacing and line height. Built-in presets ship with
/// the app; user presets are saved in SharedPreferences and can be
/// reused on any headline/text element. The style values are also
/// written into [PageElement.extra] so the page designer renders them.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/project.dart';

class NewspaperTextStyle {
  const NewspaperTextStyle({
    required this.name,
    this.fontFamily = 'Noto Nastaliq Urdu',
    this.fontSize = 48,
    this.fontWeight = 800,
    this.colorValue = 0xFF000000,
    this.backgroundColorValue,
    this.lineHeight = 1.5,
    this.letterSpacing = 0,
    this.strokeWidth = 0,
    this.strokeColorValue = 0xFF000000,
    this.shadowBlur = 0,
    this.shadowDx = 0,
    this.shadowDy = 0,
    this.shadowColorValue = 0xFF000000,
    this.alignment = 'center',
  });

  final String name;
  final String fontFamily;
  final double fontSize;
  final int fontWeight; // 100..900
  final int colorValue;
  final int? backgroundColorValue;
  final double lineHeight;
  final double letterSpacing;
  final double strokeWidth;
  final int strokeColorValue;
  final double shadowBlur;
  final double shadowDx;
  final double shadowDy;
  final int shadowColorValue;
  final String alignment; // left | center | right | justify

  NewspaperTextStyle copyWith({
    String? name,
    String? fontFamily,
    double? fontSize,
    int? fontWeight,
    int? colorValue,
    int? backgroundColorValue,
    bool clearBackground = false,
    double? lineHeight,
    double? letterSpacing,
    double? strokeWidth,
    int? strokeColorValue,
    double? shadowBlur,
    double? shadowDx,
    double? shadowDy,
    int? shadowColorValue,
    String? alignment,
  }) => NewspaperTextStyle(
    name: name ?? this.name,
    fontFamily: fontFamily ?? this.fontFamily,
    fontSize: fontSize ?? this.fontSize,
    fontWeight: fontWeight ?? this.fontWeight,
    colorValue: colorValue ?? this.colorValue,
    backgroundColorValue: clearBackground
        ? null
        : backgroundColorValue ?? this.backgroundColorValue,
    lineHeight: lineHeight ?? this.lineHeight,
    letterSpacing: letterSpacing ?? this.letterSpacing,
    strokeWidth: strokeWidth ?? this.strokeWidth,
    strokeColorValue: strokeColorValue ?? this.strokeColorValue,
    shadowBlur: shadowBlur ?? this.shadowBlur,
    shadowDx: shadowDx ?? this.shadowDx,
    shadowDy: shadowDy ?? this.shadowDy,
    shadowColorValue: shadowColorValue ?? this.shadowColorValue,
    alignment: alignment ?? this.alignment,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'fontFamily': fontFamily,
    'fontSize': fontSize,
    'fontWeight': fontWeight,
    'colorValue': colorValue,
    'backgroundColorValue': backgroundColorValue,
    'lineHeight': lineHeight,
    'letterSpacing': letterSpacing,
    'strokeWidth': strokeWidth,
    'strokeColorValue': strokeColorValue,
    'shadowBlur': shadowBlur,
    'shadowDx': shadowDx,
    'shadowDy': shadowDy,
    'shadowColorValue': shadowColorValue,
    'alignment': alignment,
  };

  factory NewspaperTextStyle.fromJson(
    Map<String, dynamic> j,
  ) => NewspaperTextStyle(
    name: '${j['name'] ?? 'My Style'}',
    fontFamily: '${j['fontFamily'] ?? 'Noto Nastaliq Urdu'}',
    fontSize: (j['fontSize'] as num?)?.toDouble() ?? 48,
    fontWeight: (j['fontWeight'] as num?)?.toInt() ?? 800,
    colorValue: (j['colorValue'] as num?)?.toInt() ?? 0xFF000000,
    backgroundColorValue: (j['backgroundColorValue'] as num?)?.toInt(),
    lineHeight: (j['lineHeight'] as num?)?.toDouble() ?? 1.5,
    letterSpacing: (j['letterSpacing'] as num?)?.toDouble() ?? 0,
    strokeWidth: (j['strokeWidth'] as num?)?.toDouble() ?? 0,
    strokeColorValue: (j['strokeColorValue'] as num?)?.toInt() ?? 0xFF000000,
    shadowBlur: (j['shadowBlur'] as num?)?.toDouble() ?? 0,
    shadowDx: (j['shadowDx'] as num?)?.toDouble() ?? 0,
    shadowDy: (j['shadowDy'] as num?)?.toDouble() ?? 0,
    shadowColorValue: (j['shadowColorValue'] as num?)?.toInt() ?? 0xFF000000,
    alignment: '${j['alignment'] ?? 'center'}',
  );

  /// Writes this style onto an editable page element.
  void applyTo(PageElement e, {bool keepFontSize = false}) {
    e.fontFamily = fontFamily;
    if (!keepFontSize) e.fontSize = fontSize;
    e.fontWeight = fontWeight;
    e.colorValue = colorValue;
    e.backgroundColorValue = backgroundColorValue;
    e.lineHeight = lineHeight;
    e.alignment = alignment;
    e.extra.addAll({
      'stylePreset': name,
      'letterSpacing': letterSpacing,
      'strokeWidth': strokeWidth,
      'strokeColorValue': strokeColorValue,
      'shadowBlur': shadowBlur,
      'shadowDx': shadowDx,
      'shadowDy': shadowDy,
      'shadowColorValue': shadowColorValue,
    });
  }

  factory NewspaperTextStyle.fromElement(PageElement e, String name) =>
      NewspaperTextStyle(
        name: name,
        fontFamily: e.fontFamily,
        fontSize: e.fontSize,
        fontWeight: e.fontWeight,
        colorValue: e.colorValue,
        backgroundColorValue: e.backgroundColorValue,
        lineHeight: e.lineHeight,
        letterSpacing: (e.extra['letterSpacing'] as num?)?.toDouble() ?? 0,
        strokeWidth: (e.extra['strokeWidth'] as num?)?.toDouble() ?? 0,
        strokeColorValue:
            (e.extra['strokeColorValue'] as num?)?.toInt() ?? 0xFF000000,
        shadowBlur: (e.extra['shadowBlur'] as num?)?.toDouble() ?? 0,
        shadowDx: (e.extra['shadowDx'] as num?)?.toDouble() ?? 0,
        shadowDy: (e.extra['shadowDy'] as num?)?.toDouble() ?? 0,
        shadowColorValue:
            (e.extra['shadowColorValue'] as num?)?.toInt() ?? 0xFF000000,
        alignment: e.alignment,
      );

  TextStyle toTextStyle({double? size}) => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: const [
      'Noto Nastaliq Urdu',
      'Gulzar',
      'Noto Naskh Arabic',
    ],
    fontSize: size ?? fontSize,
    fontWeight: FontWeight.values[((fontWeight ~/ 100) - 1).clamp(0, 8)],
    color: Color(colorValue),
    height: lineHeight,
    letterSpacing: letterSpacing,
    shadows: shadowBlur > 0 || shadowDx != 0 || shadowDy != 0
        ? [
            Shadow(
              color: Color(shadowColorValue),
              blurRadius: shadowBlur,
              offset: Offset(shadowDx, shadowDy),
            ),
          ]
        : null,
  );

  /// Renders [text] with outline (stroke) behind the fill, like the
  /// heavy display headlines in Urdu dailies.
  Widget buildText(
    String text, {
    double? size,
    TextAlign? align,
    int? maxLines,
    TextOverflow? overflow,
  }) {
    final fill = Text(
      text,
      textAlign: align,
      maxLines: maxLines,
      overflow: overflow,
      textDirection: TextDirection.rtl,
      style: toTextStyle(size: size),
    );
    if (strokeWidth <= 0) return fill;
    return Stack(
      alignment: Alignment.center,
      children: [
        Text(
          text,
          textAlign: align,
          maxLines: maxLines,
          overflow: overflow,
          textDirection: TextDirection.rtl,
          style: toTextStyle(size: size).copyWith(
            color: null,
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = strokeWidth * 2
              ..color = Color(strokeColorValue),
          ),
        ),
        fill,
      ],
    );
  }
}

/// Built-in reference-style presets.
const List<NewspaperTextStyle> builtinTextStyles = [
  NewspaperTextStyle(
    name: 'Nastaliq Lead Black',
    fontSize: 66,
    shadowBlur: 2,
    shadowDx: 2,
    shadowDy: 2,
    shadowColorValue: 0xFF9E9E9E,
  ),
  NewspaperTextStyle(
    name: 'Nastaliq Outline',
    fontSize: 60,
    colorValue: 0xFFFFFFFF,
    strokeWidth: 1.6,
    strokeColorValue: 0xFF000000,
    shadowBlur: 3,
    shadowDx: 3,
    shadowDy: 3,
  ),
  NewspaperTextStyle(
    name: 'White on Black Bar',
    fontSize: 34,
    colorValue: 0xFFFFFFFF,
    backgroundColorValue: 0xFF111111,
    lineHeight: 1.4,
  ),
  NewspaperTextStyle(
    name: 'Red Breaking Bar',
    fontSize: 36,
    colorValue: 0xFFFFFFFF,
    backgroundColorValue: 0xFFB71C1C,
    lineHeight: 1.4,
  ),
  NewspaperTextStyle(
    name: 'Gulzar Display Headline',
    fontFamily: 'Gulzar',
    fontSize: 58,
    fontWeight: 400,
    shadowBlur: 2,
    shadowDx: 2,
    shadowDy: 2,
    shadowColorValue: 0xFF9E9E9E,
  ),
  NewspaperTextStyle(
    name: 'Blue Naskh Headline',
    fontFamily: 'Noto Naskh Arabic',
    fontSize: 40,
    colorValue: 0xFF0D47A1,
  ),
  NewspaperTextStyle(
    name: 'Red Nastaliq Subhead',
    fontSize: 34,
    colorValue: 0xFFB71C1C,
  ),
  NewspaperTextStyle(
    name: 'Gold Masthead',
    fontSize: 66,
    colorValue: 0xFFF5C542,
    backgroundColorValue: 0xFF111111,
    strokeWidth: 0.8,
    strokeColorValue: 0xFF000000,
    shadowBlur: 3,
    shadowDx: 2,
    shadowDy: 2,
  ),
  NewspaperTextStyle(
    name: 'Body Text Nastaliq',
    fontSize: 16,
    fontWeight: 400,
    lineHeight: 1.7,
    alignment: 'justify',
  ),
  NewspaperTextStyle(
    name: 'Body Text Naskh',
    fontFamily: 'Noto Naskh Arabic',
    fontSize: 16,
    fontWeight: 400,
    lineHeight: 1.7,
    alignment: 'justify',
  ),
];

/// Saves/loads the user's own style presets for reuse.
abstract final class StylePresetStore {
  static const _key = 'nigraan_style_presets_v1';

  static Future<List<NewspaperTextStyle>> loadCustom() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return [];
      try {
        return (jsonDecode(raw) as List)
            .whereType<Map>()
            .map(
              (m) => NewspaperTextStyle.fromJson(Map<String, dynamic>.from(m)),
            )
            .toList();
      } catch (_) {
        return [];
      }
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveCustom(List<NewspaperTextStyle> styles) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode(styles.map((s) => s.toJson()).toList()),
      );
    } catch (_) {
      // Preset save failure must not crash the designer.
    }
  }
}

/// Imports a user-supplied .ttf/.otf font (legally licensed by the user),
/// copies it into app storage and registers it with [FontLoader] so it
/// can be used in headlines/text and survives restarts.
abstract final class CustomFontService {
  static const _key = 'nigraan_custom_fonts_v1'; // JSON: {family: path}
  static final Set<String> _loaded = {};

  static Future<Map<String, String>> registry() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return {};
      try {
        return Map<String, dynamic>.from(jsonDecode(raw) as Map)
            .map((k, v) => MapEntry(k, '$v'));
      } catch (_) {
        return {};
      }
    } catch (_) {
      return {};
    }
  }

  static Future<List<String>> families() async =>
      (await registry()).keys.toList();

  /// Loads every imported font (call when a designer screen opens).
  static Future<void> loadAll() async {
    for (final entry in (await registry()).entries) {
      try {
        await _load(entry.key, entry.value);
      } catch (_) {}
    }
  }

  static Future<void> _load(String family, String path) async {
    if (_loaded.contains(family)) return;
    try {
      final file = File(path);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
      _loaded.add(family);
    } catch (_) {
      // Broken custom font: bundled fonts remain available.
    }
  }

  /// Copies [sourcePath] into app storage under [family] and loads it.
  static Future<String> importFont(String sourcePath, String family) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/fonts');
    await dir.create(recursive: true);
    final ext = sourcePath.toLowerCase().endsWith('.otf') ? 'otf' : 'ttf';
    final dest =
        '${dir.path}/${family.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.$ext';
    await File(sourcePath).copy(dest);
    final reg = await registry();
    reg[family] = dest;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(reg));
    _loaded.remove(family);
    await _load(family, dest);
    return family;
  }
}
