/// The user's own accounts on the PC (Home Assistant, email, calendar,
/// weather place), typed in settings and kept encrypted by the OS
/// keystore: never in the repo, never in plain files.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class Connections {
  static const _storage = FlutterSecureStorage();
  static final _cache = <String, Map<String, String>?>{};

  /// Test hook: values used instead of the keystore.
  static Map<String, Map<String, String>>? override;

  static Future<Map<String, String>?> read(String name) async {
    final o = override;
    if (o != null) return o[name];
    if (_cache.containsKey(name)) return _cache[name];
    try {
      final raw = await _storage.read(key: 'aura_conn_$name');
      _cache[name] = raw == null
          ? null
          : (jsonDecode(raw) as Map).map((k, v) => MapEntry('$k', '$v'));
    } catch (_) {
      _cache[name] = null;
    }
    return _cache[name];
  }

  static Future<void> write(String name, Map<String, String>? values) async {
    final o = override;
    if (o != null) {
      values == null ? o.remove(name) : o[name] = values;
      return;
    }
    _cache[name] = values;
    if (values == null) {
      await _storage.delete(key: 'aura_conn_$name');
    } else {
      await _storage.write(key: 'aura_conn_$name', value: jsonEncode(values));
    }
  }
}
