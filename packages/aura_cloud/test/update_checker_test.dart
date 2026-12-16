import 'dart:convert';

import 'package:aura_cloud/aura_cloud.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

http.Client feed(Map<String, Object?> release) =>
    MockClient((_) async => http.Response(jsonEncode(release), 200));

final release = {
  'tag_name': 'v0.9.4',
  'name': '0.9.4 Lumen',
  'body': 'Novità',
  'html_url': 'https://github.com/x/y/releases/tag/v0.9.4',
  'assets': [
    {
      'name': 'auraos-0.9.4.apk',
      'browser_download_url': 'https://dl/apk',
      'size': 10,
    },
    {
      'name': 'auraos-windows-0.9.4.zip',
      'browser_download_url': 'https://dl/win',
      'size': 20,
    },
  ],
};

void main() {
  test('versions compare by number, not text', () {
    expect(UpdateChecker.compare('0.10.0', '0.9.9'), 1);
    expect(UpdateChecker.compare('v0.9.3', '0.9.3+15'), 0);
    expect(UpdateChecker.compare('0.9.2', '0.9.3'), -1);
  });

  test('finds the file for this platform', () async {
    final win = await UpdateChecker(
      current: '0.9.3',
      platform: 'windows',
      client: feed(release),
    ).check();
    expect(win!.version, '0.9.4');
    expect(win.downloadUrl, 'https://dl/win');
    final apk = await UpdateChecker(
      current: '0.9.3',
      platform: 'android',
      client: feed(release),
    ).check();
    expect(apk!.downloadUrl, 'https://dl/apk');
  });

  test('nothing when up to date, offline or a pre-release', () async {
    expect(
      await UpdateChecker(
        current: '0.9.4',
        platform: 'windows',
        client: feed(release),
      ).check(),
      isNull,
    );
    expect(
      await UpdateChecker(
        current: '0.9.3',
        platform: 'windows',
        client: feed({...release, 'prerelease': true}),
      ).check(),
      isNull,
    );
    expect(
      await UpdateChecker(
        current: '0.9.3',
        platform: 'windows',
        client: MockClient((_) async => throw Exception('offline')),
      ).check(),
      isNull,
    );
  });
}
