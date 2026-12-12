/// The user's own Anthropic API key, typed in settings, kept in the
/// platform keystore (never in the repo, never in plain files).
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class ClaudeKey {
  static const _storage = FlutterSecureStorage();
  static const _name = 'aura_claude_key';
  static String? _cached;

  static Future<String?> read() async {
    if (_cached != null) return _cached;
    try {
      final v = await _storage.read(key: _name);
      _cached = (v == null || v.isEmpty) ? null : v;
    } catch (_) {
      _cached = null;
    }
    return _cached;
  }

  static Future<void> write(String? key) async {
    final k = key?.trim() ?? '';
    _cached = k.isEmpty ? null : k;
    if (k.isEmpty) {
      await _storage.delete(key: _name);
    } else {
      await _storage.write(key: _name, value: k);
    }
  }
}
