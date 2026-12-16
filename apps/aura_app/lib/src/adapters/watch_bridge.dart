/// Phone side of the watch link. Android: Wear OS Data Layer through
/// MainActivity.kt. iOS: WatchConnectivity (same channel names, M5b).
library;

import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';

class WatchBridge implements MediaButtonSource {
  static const _method = MethodChannel('aura/watch');
  static const _events = EventChannel('aura/watch/events');

  final _subs = <StreamSubscription<Object?>>[];

  late final Stream<WatchMessage> messages = _events
      .receiveBroadcastStream()
      .map(
        (e) => e is Map
            ? WatchMessage.decode('${e['path']}', '${e['data']}')
            : null,
      )
      .where((m) => m != null)
      .cast<WatchMessage>()
      .asBroadcastStream();

  /// Watch tap = activation, like the earbud button.
  @override
  Stream<ActivationSource> get presses => messages
      .where((m) => m.path == WatchPaths.activate)
      .map((_) => ActivationSource.watch);

  /// Is a watch with Aura connected? (No watch: no reply suggestions.)
  Future<bool> connected() async {
    try {
      return (await _method.invokeMethod<int>('connected') ?? 0) > 0;
    } catch (_) {
      return false;
    }
  }

  /// Mirrors what Aura says and does onto the watch.
  void attach(AuraBrain brain) {
    _subs
      ..add(brain.outputs.listen((o) => send(WatchMessage.say(o))))
      ..add(brain.phases.listen((p) => send(WatchMessage.phase(p))));
  }

  Future<void> send(WatchMessage m) async {
    try {
      await _method.invokeMethod<int>('send', {'path': m.path, 'data': m.json});
    } catch (_) {
      // No watch, no Play services, or platform not wired yet: ignore.
    }
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
  }
}
