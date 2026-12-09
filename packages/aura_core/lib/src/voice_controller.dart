/// Hands-free loop: activation → listen → think → speak → back to standby.
/// Pure Dart, driven only by ports, so the same loop runs on phone, tablet,
/// desktop and web with different adapters.
library;

import 'dart:async';

import 'brain.dart';
import 'models.dart';
import 'ports.dart';

class VoiceController {
  VoiceController({
    required this.brain,
    required this.stt,
    this.wakeWord,
    this.buttons = const [],
    this.locale = 'it-IT',
  });

  final AuraBrain brain;
  final SpeechToText stt;
  final WakeWordEngine? wakeWord;
  final List<MediaButtonSource> buttons;
  final String locale;

  final _partials = StreamController<String>.broadcast();
  final _heard = StreamController<String>.broadcast();
  final _subs = <StreamSubscription<Object?>>[];
  bool _listening = false;
  bool _running = false;

  /// Live transcription for the UI.
  Stream<String> get partials => _partials.stream;

  /// What the user said, once per turn, for the chat.
  Stream<String> get heard => _heard.stream;
  bool get isListening => _listening;

  Future<void> start() async {
    if (_running) return;
    _running = true;
    final ww = wakeWord;
    if (ww != null) {
      _subs.add(ww.activations.listen(activate));
      await ww.start();
    }
    for (final b in buttons) {
      _subs.add(b.presses.listen(activate));
    }
  }

  /// Any activation: wake word, earbud button, screen, watch.
  /// While Aura talks, an activation means "stop and listen to me".
  Future<void> activate([
    ActivationSource source = ActivationSource.screen,
  ]) async {
    if (_listening) {
      // Second press while listening = cancel.
      await stt.cancel();
      return;
    }
    if (brain.phase == AuraPhase.speaking ||
        brain.phase == AuraPhase.thinking) {
      await brain.interrupt();
    }
    _listening = true;
    // The microphone is exclusive on most platforms: pause the spotter.
    await wakeWord?.stop();
    String finalText = '';
    String lastPartial = '';
    Object? error;
    try {
      brain.setListening(true);
      await for (final t in stt.listen(locale: locale)) {
        _partials.add(t.text);
        if (t.text.trim().isNotEmpty) lastPartial = t.text;
        if (t.isFinal) {
          finalText = t.text;
          break;
        }
      }
    } catch (e) {
      error = e;
    } finally {
      _listening = false;
      brain.setListening(false);
    }
    // Some recognizers end without a final result: the last partial is
    // what the user said.
    if (finalText.trim().isEmpty) finalText = lastPartial;
    // Some recognizers return just "…" for noise: that is not speech.
    if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(finalText)) {
      finalText = '';
    }
    if (finalText.trim().isNotEmpty) {
      _heard.add(finalText);
      await brain.handleUtterance(finalText);
    } else if (source != ActivationSource.wakeWord || error != null) {
      // Say on screen why nothing happened instead of failing silently.
      brain.notice(
        error == null
            ? 'Non ho sentito nulla. Riprova.'
            : 'Non ho capito: il riconoscimento vocale ha risposto "$error".',
      );
    }
    if (_running) await wakeWord?.start();
  }

  Future<void> stop() async {
    _running = false;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await wakeWord?.stop();
    await stt.cancel();
  }

  Future<void> dispose() async {
    await stop();
    await _partials.close();
    await _heard.close();
  }
}
