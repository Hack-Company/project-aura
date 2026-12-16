/// Messages between the phone and Aura's watch apps (Wear OS, Apple Watch).
/// Same paths and JSON on every platform; mirrored in
/// native/wearos/.../AuraLink.kt and native/watchos/.
library;

import 'dart:convert';

import 'brain.dart';
import 'models.dart';

abstract final class WatchPaths {
  static const activate = '/aura/activate';
  static const say = '/aura/say';
  static const phase = '/aura/phase';
}

class WatchMessage {
  const WatchMessage(this.path, this.data);
  final String path;
  final Map<String, Object?> data;

  String get json => jsonEncode(data);

  static WatchMessage say(AuraOutput o) => WatchMessage(WatchPaths.say, {
    'text': o.text,
    'proactive': o.proactive,
    if (o.urgent) 'urgent': true,
  });

  static WatchMessage phase(AuraPhase p) =>
      WatchMessage(WatchPaths.phase, {'phase': p.name});

  static WatchMessage? decode(String path, String raw) {
    try {
      final d = raw.isEmpty ? <String, Object?>{} : jsonDecode(raw);
      if (d is! Map) return null;
      return WatchMessage(path, d.cast<String, Object?>());
    } catch (_) {
      return null;
    }
  }
}
