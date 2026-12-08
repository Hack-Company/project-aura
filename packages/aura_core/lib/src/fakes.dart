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
