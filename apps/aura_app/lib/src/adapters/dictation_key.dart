import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// "Dettatura ovunque": hold a key (right Ctrl by default) in any program,
/// speak, let go: Aura writes what was said there, with the punctuation
/// said aloud ("virgola", "a capo").
class DictationService {
  DictationService({
    required this.memory,
    required this.voice,
    required this.type,
    MethodChannel? channel,
  }) : _ch = channel ?? const MethodChannel('aura/dictation');

  final MemoryStore memory;
  final VoiceController? Function() voice;
  final Future<String> Function(String text) type;
  final MethodChannel _ch;

  static const onKey = 'dictation:on', keyKey = 'dictation:key';

  /// Keys the user can hold (runner names → labels).
  static const keys = {
    'rctrl': 'Ctrl destro',
    'ralt': 'Alt Gr',
    'rshift': 'Maiusc destro',
    'f8': 'F8',
    'f9': 'F9',
    'pause': 'Pausa',
  };

  /// Listening right now (for the panel and the orb).
  final active = ValueNotifier<bool>(false);

  /// The last texts written, newest first.
  final written = ValueNotifier<List<String>>(const []);

  bool _held = false;
  Timer? _hold;
  final _parts = <String>[];
  Completer<void>? _done;

  Future<bool> get enabled async => await memory.recall(onKey) == 'true';
  Future<String> get key async => await memory.recall(keyKey) ?? 'rctrl';

  Future<void> start() async {
    _ch.setMethodCallHandler((c) async {
      switch (c.method) {
        case 'down':
          _down();
        case 'up':
          await _up();
        case 'cancel':
          await _cancel();
      }
      return null;
    });
    await _apply();
  }

  Future<void> configure({bool? on, String? key}) async {
    if (on != null) await memory.remember(onKey, '$on');
    if (key != null && keys.containsKey(key)) {
      await memory.remember(keyKey, key);
    }
    await _apply();
  }

  Future<void> _apply() async {
    try {
      await _ch.invokeMethod<bool>('enable', {
        'on': await enabled,
        'key': await key,
      });
    } on MissingPluginException {
      // Runner without the hook (older build).
    }
  }

  /// Held for a quarter of a second: a tap or a shortcut is not dictation.
  void _down() {
    _held = true;
    _hold?.cancel();
    _hold = Timer(const Duration(milliseconds: 250), () {
      if (_held) unawaited(_listen());
    });
  }

  Future<void> _listen() async {
    final v = voice();
    if (v == null || active.value) return;
    active.value = true;
    _parts.clear();
    _done = Completer<void>();
    try {
      await v.transcribe(keepGoing: () => _held, onText: _parts.add);
    } finally {
      if (!(_done?.isCompleted ?? true)) _done!.complete();
    }
  }

  Future<void> _up() async {
    _held = false;
    _hold?.cancel();
    if (!active.value) return;
    // The phrase being spoken when the key is released still counts.
    await _done?.future.timeout(
      const Duration(milliseconds: 2500),
      onTimeout: () => voice()?.endConversation(),
    );
    active.value = false;
    final text = Dictation.punctuate(_parts.join(' '));
    _parts.clear();
    if (text.isEmpty) return;
    await type('$text ');
    written.value = [text, ...written.value.take(9)];
  }

  Future<void> _cancel() async {
    _held = false;
    _hold?.cancel();
    if (!active.value) return;
    await voice()?.endConversation();
    _parts.clear();
    active.value = false;
  }

  /// Types what the panel's test box got (same path as real dictation).
  @visibleForTesting
  Future<void> simulate(List<String> heard) async {
    _parts
      ..clear()
      ..addAll(heard);
    active.value = true;
    await _up();
  }
}
