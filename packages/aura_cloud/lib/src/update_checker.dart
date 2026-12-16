/// Finds a newer Aura on the releases page (GitHub Releases API shape) and
/// picks the file for this platform. Pure Dart: downloading and installing
/// are the app's job.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.name,
    required this.notes,
    required this.downloadUrl,
    required this.pageUrl,
    required this.sizeBytes,
  });

  final String version;
  final String name;
  final String notes;

  /// The file for this platform; empty when the release has none.
  final String downloadUrl;
  final String pageUrl;
  final int sizeBytes;
}

class UpdateChecker {
  UpdateChecker({
    required this.current,
    required this.platform,
    this.feed = defaultFeed,
    http.Client? client,
  }) : _client = client ?? http.Client();

  static const defaultFeed =
      'https://api.github.com/repos/Hack-Company/project-aura/releases/latest';

  /// This build's version, like 0.9.3.
  final String current;

  /// windows, macos, linux, android, ios.
  final String platform;
  final String feed;
  final http.Client _client;

  /// 1 when [a] is newer than [b], -1 when older, 0 when equal.
  static int compare(String a, String b) {
    List<int> parts(String v) => [
      for (final p
          in v.replaceFirst(RegExp('^v'), '').split('+').first.split('.'))
        int.tryParse(RegExp(r'^\d+').stringMatch(p) ?? '') ?? 0,
    ];
    final x = parts(a), y = parts(b);
    for (var i = 0; i < 3; i++) {
      final p = i < x.length ? x[i] : 0, q = i < y.length ? y[i] : 0;
      if (p != q) return p > q ? 1 : -1;
    }
    return 0;
  }

  static final _assetFor = {
    'windows': RegExp(r'windows.*\.zip$', caseSensitive: false),
    'macos': RegExp(r'mac.*\.(zip|dmg)$', caseSensitive: false),
    'linux': RegExp(r'linux.*\.(tar\.gz|zip|appimage)$', caseSensitive: false),
    'android': RegExp(r'\.apk$', caseSensitive: false),
    'ios': RegExp(r'\.ipa$', caseSensitive: false),
  };

  /// The newer release, or null when up to date or unreachable.
  Future<UpdateInfo?> check() async {
    final http.Response res;
    try {
      res = await _client
          .get(
            Uri.parse(feed),
            headers: {
              'accept': 'application/vnd.github+json',
              'user-agent': 'AuraOS-updater',
            },
          )
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      return null;
    }
    if (res.statusCode != 200) return null;
    final Object? j;
    try {
      j = jsonDecode(res.body);
    } catch (_) {
      return null;
    }
    if (j is! Map || j['draft'] == true || j['prerelease'] == true) {
      return null;
    }
    final tag = '${j['tag_name'] ?? ''}';
    if (tag.isEmpty || compare(tag, current) <= 0) return null;
    final want = _assetFor[platform];
    var url = '';
    var size = 0;
    for (final a in (j['assets'] as List? ?? const [])) {
      if (a is! Map) continue;
      final name = '${a['name'] ?? ''}';
      if (want != null && want.hasMatch(name)) {
        url = '${a['browser_download_url'] ?? ''}';
        size = (a['size'] as num?)?.toInt() ?? 0;
        break;
      }
    }
    return UpdateInfo(
      version: tag.replaceFirst(RegExp('^v'), ''),
      name: '${j['name'] ?? tag}',
      notes: '${j['body'] ?? ''}',
      downloadUrl: url,
      pageUrl: '${j['html_url'] ?? ''}',
      sizeBytes: size,
    );
  }

  void close() => _client.close();
}
