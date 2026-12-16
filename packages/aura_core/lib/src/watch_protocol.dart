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

  /// phone -> watch: a message that can be answered from the wrist,
  /// {id, from, app, text, suggestion}.
  static const reply = '/aura/reply';

  /// watch -> phone: send this answer, {id, text}.
  static const replySend = '/aura/reply/send';

  /// watch -> phone: ring the phone loudly, even in silent mode, {}.
  static const findPhone = '/aura/find-phone';

  /// watch -> phone: stop ringing, {}.
  static const findPhoneStop = '/aura/find-phone/stop';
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

  static WatchMessage reply({
    required String id,
    required String from,
    required String app,
    required String text,
    required String suggestion,
  }) => WatchMessage(WatchPaths.reply, {
    'id': id,
    'from': from,
    'app': app,
    'text': text,
    'suggestion': suggestion,
  });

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
