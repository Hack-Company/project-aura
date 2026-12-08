/// Speech in/out with the OS engines (on-device where available).
/// Zero download, good Italian quality. sherpa-onnx STT/TTS with Aura's own
/// voice can replace these later behind the same ports.
library;

import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

class NativeSpeechToText implements SpeechToText {
  final _engine = stt.SpeechToText();
  bool _ready = false;

  @override
  Stream<Transcript> listen({String locale = 'it-IT'}) {
    final out = StreamController<Transcript>();
    Future<void> run() async {
      _ready = _ready ||
          await _engine.initialize(
            onError: (_) => out.isClosed ? null : out.close(),
            onStatus: (s) {
              if ((s == 'done' || s == 'notListening') && !out.isClosed) {
                // Let a pending final result arrive first.
                Future<void>.delayed(const Duration(milliseconds: 300), () {
                  if (!out.isClosed) out.close();
                });
              }
            },
          );
      if (!_ready) {
        await out.close();
        return;
      }
      await _engine.listen(
        onResult: (r) {
          if (out.isClosed) return;
          out.add(Transcript(r.recognizedWords, isFinal: r.finalResult));
          if (r.finalResult) out.close();
        },
        listenOptions: stt.SpeechListenOptions(
          localeId: locale.replaceAll('-', '_'),
          partialResults: true,
          onDevice: false,
          listenMode: stt.ListenMode.confirmation,
          pauseFor: const Duration(milliseconds: 1200),
          listenFor: const Duration(seconds: 30),
        ),
      );
    }

    run();
    return out.stream;
  }

  @override
  Future<void> cancel() => _engine.cancel();
}

class NativeTextToSpeech implements TextToSpeech {
  NativeTextToSpeech({this.language = 'it-IT'});
  final String language;
  final _tts = FlutterTts();
  bool _ready = false;

  Future<void> _init() async {
    if (_ready) return;
    await _tts.setLanguage(language);
    await _tts.setSpeechRate(0.52);
    await _tts.setPitch(1.0);
    await _tts.awaitSpeakCompletion(true);
    _ready = true;
  }

  @override
  Future<void> speak(String sentence, {required OutputChannel channel}) async {
    // The brain never asks for audio on the silent channel; speaker vs
    // earbuds routing follows the OS (earbuds win when connected).
    if (channel == OutputChannel.silent) return;
    await _init();
    await _tts.speak(sentence);
  }

  @override
  Future<void> stop() async => _tts.stop();
}

/// Placeholder where the OS has no recognizer (Linux): ends at once, so the
/// loop goes back to standby; the offline model replaces it when installed.
class NoSpeechToText implements SpeechToText {
  const NoSpeechToText();

  @override
  Stream<Transcript> listen({String locale = 'it-IT'}) => const Stream.empty();

  @override
  Future<void> cancel() async {}
}
