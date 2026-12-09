/// Speech engines that can be swapped at runtime (system voice vs Aura's own
/// voice, system recognizer vs offline model) without rebuilding the brain.
library;

import 'models.dart';
import 'ports.dart';

class SwitchableTextToSpeech implements PreparingTextToSpeech {
  SwitchableTextToSpeech(this._current);
  TextToSpeech _current;

  TextToSpeech get current => _current;

  /// Stops the old engine mid-sentence, then routes new speech to [next].
  Future<void> use(TextToSpeech next) async {
    if (identical(next, _current)) return;
    final old = _current;
    _current = next;
    await old.stop();
  }

  @override
  Future<void> speak(String sentence, {required OutputChannel channel}) =>
      _current.speak(sentence, channel: channel);

  @override
  void prepare(String sentence) {
    final c = _current;
    if (c is PreparingTextToSpeech) c.prepare(sentence);
  }

  @override
  Future<void> stop() => _current.stop();
}

class SwitchableSpeechToText implements SpeechToText {
  SwitchableSpeechToText(this._current);
  SpeechToText _current;

  SpeechToText get current => _current;

  Future<void> use(SpeechToText next) async {
    if (identical(next, _current)) return;
    final old = _current;
    _current = next;
    await old.cancel();
  }

  @override
  Stream<Transcript> listen({String locale = 'it-IT'}) =>
      _current.listen(locale: locale);

  @override
  Future<void> cancel() => _current.cancel();
}

/// The model that answers free-form questions, swappable at runtime
/// (cloud, on-device, or cloud with the on-device model as backup).
class SwitchableLlmClient implements LlmClient {
  SwitchableLlmClient(this._current);
  LlmClient _current;

  LlmClient get current => _current;

  void use(LlmClient next) => _current = next;

  @override
  Stream<LlmDelta> stream(LlmRequest request) => _current.stream(request);
}

/// Asks [primary] first; if it fails before saying anything (no network,
/// gateway down), the same request goes to [fallback]. A failure in the
/// middle of an answer is not retried, so the user never hears it twice.
class FallbackLlmClient implements LlmClient {
  const FallbackLlmClient(this.primary, this.fallback);
  final LlmClient primary;
  final LlmClient fallback;

  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    var started = false;
    try {
      await for (final d in primary.stream(request)) {
        if (d.text.isNotEmpty) started = true;
        yield d;
      }
    } catch (_) {
      if (started) rethrow;
      yield* fallback.stream(request);
    }
  }
}
