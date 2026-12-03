/// Remote config: templates, headline styles, branding/text,
/// announcements and photo/asset URLs from JSON, bina build update.
/// Bundled defaults + last-good cache; har value validate/clamp hoti hai.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'text_style_presets.dart';

const remoteConfigUrl =
    'https://nigraantv.xyz/apps/newspaper-studio-config.json';
const _cacheKey = 'nigraan_remote_config_v1';

String _s(Object? v, String f, [int max = 300]) {
  final s = v == null ? f : '$v'.trim();
  final out = s.isEmpty ? f : s;
  return out.length > max ? out.substring(0, max) : out;
}

double _d(Object? v, double f, double lo, double hi) {
  final n = v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? f;
  return n.isFinite ? n.clamp(lo, hi).toDouble() : f;
}

int _i(Object? v, int f, int lo, int hi) =>
    (v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? f).clamp(lo, hi);

bool _b(Object? v, bool f) => v is bool ? v : f;

bool _https(Object? v) {
  final u = Uri.tryParse('${v ?? ''}');
  return u != null && u.scheme == 'https' && u.host.isNotEmpty;
}

class RemoteTemplate {
  const RemoteTemplate({
    required this.name,
    this.description = '',
    this.columns = 6,
    this.a3 = true,
    this.pageSize = '',
    this.landscape = false,
    this.masthead = 'روزنامہ نگراں',
    this.banner = 'عوام کی آواز',
    this.headline = '',
    this.accentValue = 0xFF111111,
    this.variant = 4,
    this.elements = const [],
  });
  final String name, description, masthead, banner, headline;
  final int columns, accentValue, variant;
  final bool a3, landscape;

  /// Optional preset id ('broadsheet'|'tabloid'|'berliner'|'a3'|'a4');
  /// empty = legacy [a3] flag decides. Unknown ids are ignored by
  /// the templates screen (falls back to [a3]).
  final String pageSize;
  final List<Map<String, dynamic>> elements;

  factory RemoteTemplate.fromJson(Map<String, dynamic> j) => RemoteTemplate(
    name: _s(j['name'], 'Remote Template', 80),
    description: _s(j['description'], '', 300),
    columns: _i(j['columns'], 6, 1, 8),
    a3: _b(j['a3'], true),
    pageSize: _s(j['pageSize'] ?? j['size'], '', 20),
    landscape: _b(j['landscape'], false),
    masthead: _s(j['masthead'], 'روزنامہ نگراں', 80),
    banner: _s(j['banner'], 'عوام کی آواز', 80),
    headline: _s(j['headline'], '', 200),
    accentValue: _i(j['accentValue'], 0xFF111111, 0, 0xFFFFFFFF),
    variant: _i(j['variant'], 4, 0, 5),
    elements: (j['elements'] as List? ?? const [])
        .whereType<Map>()
        .take(300)
        .map((e) => Map<String, dynamic>.from(e))
        .toList(),
  );
}

class RemoteAsset {
  const RemoteAsset({
    required this.name,
    required this.url,
    this.type = 'image',
  });
  final String name, url, type;
}

class RemoteConfig {
  const RemoteConfig({
    this.version = 1,
    this.branding = const {},
    this.texts = const {},
    this.announcement = '',
    this.announcementUrl = '',
    this.templates = const [],
    this.headlineStyles = const [],
    this.assets = const [],
  });
  final int version;
  final Map<String, String> branding;
  final Map<String, String> texts;
  final String announcement;
  final String announcementUrl;
  final List<RemoteTemplate> templates;
  final List<NewspaperTextStyle> headlineStyles;
  final List<RemoteAsset> assets;

  static const defaults = RemoteConfig(
    branding: {
      'newspaperName': 'روزنامہ نگراں',
      'tagline': 'عوام کی آواز',
      'publisher': 'Nigraan TV',
      'website': 'nigraantv.xyz',
    },
    texts: {'homeSubtitle': 'Professional Newspaper Publishing Made Easy'},
  );

  String text(String key, String fallback) => texts[key] ?? fallback;
  String brand(String key, String fallback) => branding[key] ?? fallback;

  factory RemoteConfig.fromJson(Map<String, dynamic> j) {
    Map<String, String> strMap(Object? v) => v is Map
        ? v.map((k, val) => MapEntry('$k', _s(val, '', 300)))
        : const {};
    NewspaperTextStyle style(Map<String, dynamic> m) {
      final s = NewspaperTextStyle.fromJson(m);
      return s.copyWith(
        name: _s(s.name, 'Remote Style', 80),
        fontSize: _d(s.fontSize, 48, 8, 160),
        fontWeight: _i(s.fontWeight, 800, 100, 900),
        lineHeight: _d(s.lineHeight, 1.5, 0.8, 3),
        letterSpacing: _d(s.letterSpacing, 0, -5, 20),
        strokeWidth: _d(s.strokeWidth, 0, 0, 8),
        shadowBlur: _d(s.shadowBlur, 0, 0, 30),
        shadowDx: _d(s.shadowDx, 0, -30, 30),
        shadowDy: _d(s.shadowDy, 0, -30, 30),
      );
    }

    return RemoteConfig(
      version: _i(j['version'], 1, 1, 100000),
      branding: {...defaults.branding, ...strMap(j['branding'])},
      texts: {...defaults.texts, ...strMap(j['texts'])},
      announcement: _s(
        (j['announcement'] as Map?)?['text'] ?? j['announcement'],
        '',
        500,
      ),
      announcementUrl: _https((j['announcement'] as Map?)?['url'])
          ? '${(j['announcement'] as Map)['url']}'
          : '',
      templates: (j['templates'] as List? ?? const [])
          .whereType<Map>()
          .take(50)
          .map((e) => RemoteTemplate.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      headlineStyles: (j['headlineStyles'] as List? ?? const [])
          .whereType<Map>()
          .take(50)
          .map((e) => style(Map<String, dynamic>.from(e)))
          .toList(),
      assets: (j['assets'] as List? ?? const [])
          .whereType<Map>()
          .where((e) => _https(e['url']))
          .take(100)
          .map(
            (e) => RemoteAsset(
              name: _s(e['name'], 'Asset', 80),
              url: '${e['url']}',
              type: _s(e['type'], 'image', 30),
            ),
          )
          .toList(),
    );
  }
}

abstract final class RemoteConfigService {
  static RemoteConfig current = RemoteConfig.defaults;

  static Future<RemoteConfig> loadCached() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw != null && raw.isNotEmpty) {
        current = RemoteConfig.fromJson(
          Map<String, dynamic>.from(jsonDecode(raw) as Map),
        );
      }
    } catch (_) {
      current = RemoteConfig.defaults;
    }
    return current;
  }

  /// Fetch fresh config; fail ho to last-good cache/defaults rehte hain.
  static Future<RemoteConfig> refresh() async {
    try {
      final uri = Uri.parse(
        '$remoteConfigUrl?t=${DateTime.now().millisecondsSinceEpoch}',
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200 || res.body.length > 2 * 1024 * 1024) {
        return await loadCached();
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) return await loadCached();
      current = RemoteConfig.fromJson(Map<String, dynamic>.from(decoded));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, res.body);
    } catch (_) {
      return await loadCached();
    }
    return current;
  }
}
