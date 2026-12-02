import 'package:flutter_test/flutter_test.dart';
import 'package:nigraan_newspaper_studio/services/remote_config.dart';
import 'package:nigraan_newspaper_studio/services/update_service.dart';

void main() {
  test('remote config validates and clamps', () {
    final c = RemoteConfig.fromJson({
      'version': 999999999,
      'announcement': {'text': 'Salam', 'url': 'http://bad.example'},
      'templates': [
        {'name': 'T', 'columns': 99, 'variant': 99},
      ],
      'headlineStyles': [
        {'name': 'S', 'fontSize': 9999, 'fontWeight': 9999},
      ],
      'assets': [
        {'name': 'bad', 'url': 'http://x.example/a.png'},
        {'name': 'ok', 'url': 'https://nigraantv.xyz/a.png'},
      ],
    });
    expect(c.announcement, 'Salam');
    expect(c.announcementUrl, '');
    expect(c.templates.first.columns, 8);
    expect(c.templates.first.variant, 5);
    expect(c.headlineStyles.first.fontSize, 160);
    expect(c.assets.length, 1);
  });

  test('update manifest parses force and min version', () {
    final u = UpdateInfo.fromJson({
      'versionCode': 5,
      'versionName': '1.1.0',
      'updateUrl': 'https://nigraantv.xyz/apps/',
      'forceUpdate': true,
      'minVersionCode': 3,
    });
    expect(u.versionCode, 5);
    expect(u.forceUpdate, isTrue);
    expect(u.minVersionCode, 3);
  });
}
