/// Turns a token stream into speakable sentences, so text-to-speech starts
/// on the first sentence while the model is still writing the rest.
/// This is the main trick for perceived latency under one second.
library;

import 'dart:async';

class SentenceChunker extends StreamTransformerBase<String, String> {
  const SentenceChunker({this.minChars = 12});

  /// Avoid emitting tiny fragments like "Ok." as separate audio clips.
  final int minChars;

  static final _boundary = RegExp(r'[.!?;:…]+["»)]*\s');

  @override
  Stream<String> bind(Stream<String> stream) async* {
    final buffer = StringBuffer();
    await for (final chunk in stream) {
      buffer.write(chunk);
      var text = buffer.toString();
      while (true) {
        final match = _boundary
            .allMatches(text)
            .where((m) => m.end >= minChars)
            .firstOrNull;
        if (match == null) break;
        final sentence = text.substring(0, match.end).trim();
        if (sentence.isNotEmpty) yield sentence;
        text = text.substring(match.end);
      }
      buffer
        ..clear()
        ..write(text);
    }
    final rest = buffer.toString().trim();
    if (rest.isNotEmpty) yield rest;
  }
}
