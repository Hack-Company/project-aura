import 'dart:io';

/// The Wi-Fi network the PC is on (Windows), read from `netsh` at most
/// every 30 seconds.
class WifiName {
  static String? _last;
  static DateTime _at = DateTime(2000);

  static Future<String?> current() async {
    if (!Platform.isWindows) return null;
    final now = DateTime.now();
    if (now.difference(_at).inSeconds < 30) return _last;
    _at = now;
    try {
      final r = await Process.run('netsh', [
        'wlan',
        'show',
        'interfaces',
      ]).timeout(const Duration(seconds: 5));
      _last = parse('${r.stdout}');
    } catch (_) {
      _last = null;
    }
    return _last;
  }

  /// The SSID line of `netsh wlan show interfaces` (not the BSSID one);
  /// null when disconnected.
  static String? parse(String out) {
    for (final line in out.split('\n')) {
      final m = RegExp(r'^\s*SSID\s*:\s*(.+?)\s*$').firstMatch(line);
      if (m != null && m.group(1)!.isNotEmpty) return m.group(1);
    }
    return null;
  }
}
