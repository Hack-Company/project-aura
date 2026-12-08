/// In-memory adapters for tests, demos and platforms not yet implemented.
library;

import 'dart:async';
import 'dart:convert';

import 'models.dart';
import 'ports.dart';

/// Streams a canned answer word by word, like a real model.
class FakeLlm implements LlmClient {
  FakeLlm({this.reply, this.delay = const Duration(milliseconds: 15)});
  final String Function(LlmRequest)? reply;
  final Duration delay;
  LlmRequest? lastRequest;

  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    lastRequest = request;
    final text = reply?.call(request) ??
        'Modalità dimostrativa: il mio cervello in cloud non è ancora collegato. '
            'Però ti ho sentito benissimo.';
    for (final word in text.split(' ')) {
      await Future<void>.delayed(delay);
      yield LlmDelta('$word ');
    }
    yield const LlmDelta('', done: true);
  }
}

class RecordingTts implements TextToSpeech {
  final spoken = <(String, OutputChannel)>[];
  @override
  Future<void> speak(String sentence, {required OutputChannel channel}) async =>
      spoken.add((sentence, channel));
  @override
  Future<void> stop() async {}
}

class InMemoryStore implements MemoryStore {
  final _data = <String, String>{};
  @override
  Future<Map<String, String>> all() async => Map.of(_data);
  @override
  Future<void> eraseAll() async => _data.clear();
  @override
  Future<void> forget(String key) async => _data.remove(key);
  @override
  Future<String> exportJson() async => jsonEncode(_data);
  @override
  Future<String?> recall(String key) async => _data[key];
  @override
  Future<void> remember(String key, String value) async => _data[key] = value;
}

class FixedClock implements Clock {
  FixedClock(this.value);
  DateTime value;
  @override
  DateTime now() => value;
}

/// Wake word / button source driven by tests or the UI.
class ManualActivation implements WakeWordEngine, MediaButtonSource {
  final _c = StreamController<ActivationSource>.broadcast();
  bool running = false;
  void fire([ActivationSource s = ActivationSource.wakeWord]) => _c.add(s);
  @override
  Stream<ActivationSource> get activations => _c.stream;
  @override
  Stream<ActivationSource> get presses => _c.stream;
  @override
  Future<void> start() async => running = true;
  @override
  Future<void> stop() async => running = false;
}

/// Speech recognizer that "hears" scripted phrases.
class ScriptedStt implements SpeechToText {
  ScriptedStt(this.phrases);
  final List<String> phrases;
  var _i = 0;
  @override
  Stream<Transcript> listen({String locale = 'it-IT'}) async* {
    if (_i >= phrases.length) return;
    final text = phrases[_i++];
    final words = text.split(' ');
    for (var n = 1; n < words.length; n++) {
      yield Transcript(words.take(n).join(' '), isFinal: false);
    }
    yield Transcript(text, isFinal: true);
  }

  @override
  Future<void> cancel() async {}
}
