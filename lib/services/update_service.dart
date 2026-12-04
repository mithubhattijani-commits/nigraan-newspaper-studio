/// Jaani-style in-app update: manifest check, prompt pehle,
/// Later = session snooze, force/min version par Later nahi.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

const updateManifestUrl =
    'https://nigraantv.xyz/apps/newspaper-studio-version.json';

class UpdateInfo {
  const UpdateInfo({
    required this.versionCode,
    required this.versionName,
    required this.updateUrl,
    this.notes = '',
    this.forceUpdate = false,
    this.minVersionCode = 0,
  });
  final int versionCode;
  final String versionName, updateUrl, notes;
  final bool forceUpdate;
  final int minVersionCode;

  factory UpdateInfo.fromJson(Map<String, dynamic> j) {
    int i(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
    final url = '${j['updateUrl'] ?? j['url'] ?? j['downloadUrl'] ?? ''}';
    return UpdateInfo(
      versionCode: i(j['versionCode']),
      versionName: '${j['versionName'] ?? ''}',
      updateUrl: url,
      notes: '${j['notes'] ?? j['releaseNotes'] ?? ''}',
      forceUpdate: j['forceUpdate'] == true || j['force'] == true,
      minVersionCode: i(j['minVersionCode'] ?? j['minSupportedVersionCode']),
    );
  }
}

abstract final class UpdateService {
  static bool _snoozedThisSession = false;
  static bool _checkedThisSession = false;

  static Future<UpdateInfo?> check() async {
    try {
      final uri = Uri.parse(
        '$updateManifestUrl?t=${DateTime.now().millisecondsSinceEpoch}',
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) return null;
      final info = UpdateInfo.fromJson(Map<String, dynamic>.from(decoded));
      final pkg = await PackageInfo.fromPlatform();
      final current = int.tryParse(pkg.buildNumber) ?? 0;
      final forced =
          info.forceUpdate ||
          (info.minVersionCode > 0 && current < info.minVersionCode);
      if (info.versionCode <= current && !forced) return null;
      if (!forced && _snoozedThisSession) return null;
      final u = Uri.tryParse(info.updateUrl);
      if (u == null || u.scheme != 'https') return null;
      return UpdateInfo(
        versionCode: info.versionCode,
        versionName: info.versionName,
        updateUrl: info.updateUrl,
        notes: info.notes,
        forceUpdate: forced,
        minVersionCode: info.minVersionCode,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> showIfNeeded(
    BuildContext context, {
    bool manual = false,
  }) async {
    if (!manual && _checkedThisSession) return;
    _checkedThisSession = true;
    final info = await check();
    if (info == null) {
      if (manual && context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('The app is up to date.')));
      }
      return;
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: !info.forceUpdate,
      builder: (ctx) => PopScope(
        canPop: !info.forceUpdate,
        child: AlertDialog(
          title: const Text('Update Available'),
          content: Text(
            'Nigraan Newspaper Studio ${info.versionName} is available.'
            '${info.notes.isEmpty ? '' : '\n\n${info.notes}'}',
          ),
          actions: [
            if (!info.forceUpdate)
              TextButton(
                onPressed: () {
                  _snoozedThisSession = true;
                  Navigator.pop(ctx);
                },
                child: const Text('Later'),
              ),
            FilledButton(
              onPressed: () async {
                await launchUrl(
                  Uri.parse(info.updateUrl),
                  mode: LaunchMode.externalApplication,
                );
                if (!info.forceUpdate && ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('UPDATE NOW'),
            ),
          ],
        ),
      ),
    );
  }
}
