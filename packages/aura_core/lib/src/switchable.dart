/// Speech engines that can be swapped at runtime (system voice vs Aura's own
/// voice, system recognizer vs offline model) without rebuilding the brain.
library;

import 'models.dart';
import 'ports.dart';

class SwitchableTextToSpeech implements TextToSpeech {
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
