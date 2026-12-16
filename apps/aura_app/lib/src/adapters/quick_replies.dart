/// Quick replies from the wrist (Android phone): a chat message arrives,
/// Aura writes a short answer, the watch shows it with "Invia" / "Cambia",
/// and the phone sends it through the notification's own reply box.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:aura_core/aura_core.dart';
import 'package:notification_listener_service/notification_event.dart';
import 'package:notification_listener_service/notification_listener_service.dart';

import 'watch_bridge.dart';

class QuickReplies {
  QuickReplies(this.brain, this.watch);

  final AuraBrain brain;
  final WatchBridge watch;

  /// Messages that can still be answered, newest last (max [_keep]).
  final _open = <String, ServiceNotificationEvent>{};
  final _lastAt = <String, DateTime>{};
  static const _keep = 20;
  final _subs = <StreamSubscription<Object?>>[];

  void start() {
    if (!Platform.isAndroid) return;
    _subs
      ..add(
        NotificationListenerService.notificationsStream.listen(_onNotification),
      )
      ..add(
        watch.messages
            .where((m) => m.path == WatchPaths.replySend)
            .listen((m) => send('${m.data['id']}', '${m.data['text']}')),
      );
  }

  Future<void> _onNotification(ServiceNotificationEvent e) async {
    final app = NotificationAdvisor.messagingApps[e.packageName];
    if (app == null || e.hasRemoved) return;
    final from = e.title.trim();
    final text = e.content.trim();
    if (from.isEmpty || text.isEmpty) return;
    // Group chats are kept two days for "riassumimi i gruppi"; a group
    // message gets no suggested reply.
    if (await brain.groups?.add(app, from, text) ?? false) return;
    if (!e.canReply) return;
    // Guests do not see the user's messages; one suggestion per chat
    // every 20 s (a burst of messages gets one answer).
    if (brain.guestMode) return;
    final now = DateTime.now();
    final last = _lastAt[from];
    if (last != null && now.difference(last) < const Duration(seconds: 20)) {
      _remember(from, e);
      return;
    }
    if (!await watch.connected()) return;
    _lastAt[from] = now;
    final id = _remember(from, e);
    final suggestion = await brain.suggestReply(from, text);
    await watch.send(
      WatchMessage.reply(
        id: id,
        from: from,
        app: app,
        text: text.length > 300 ? '${text.substring(0, 297)}...' : text,
        suggestion: suggestion,
      ),
    );
  }

  /// Keyed by chat, so the newest notification of a chat is the one
  /// answered.
  String _remember(String from, ServiceNotificationEvent e) {
    final id = '${e.packageName}|$from';
    _open.remove(id);
    _open[id] = e;
    while (_open.length > _keep) {
      _open.remove(_open.keys.first);
    }
    return id;
  }

  /// Sends [text] as the answer to message [id]; tells the watch how it
  /// went.
  Future<bool> send(String id, String text) async {
    final e = _open[id];
    final to = id.split('|').last;
    var ok = false;
    if (e != null && text.trim().isNotEmpty) {
      try {
        ok = await e.sendReply(text.trim());
      } catch (_) {}
    }
    if (ok) _open.remove(id);
    await watch.send(
      WatchMessage(WatchPaths.say, {
        'text': ok
            ? 'Inviato a $to.'
            : 'Non sono riuscita a rispondere a $to: aprilo dal telefono.',
        'proactive': false,
      }),
    );
    return ok;
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
  }
}
