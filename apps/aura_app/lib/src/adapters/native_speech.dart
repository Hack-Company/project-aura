/// Speech in/out with the OS engines (on-device where available).
/// Zero download, good Italian quality. sherpa-onnx STT/TTS with Aura's own
/// voice can replace these later behind the same ports.
library;

import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

class NativeSpeechToText implements SpeechToText {
  final _engine = stt.SpeechToText();
  bool _ready = false;
  StreamController<Transcript>? _out;

  @override
  Stream<Transcript> listen({String locale = 'it-IT'}) {
    final out = StreamController<Transcript>();
    Future<void> run() async {
      // The plugin keeps the first callbacks it was initialized with, so
      // they forward to whichever listen() is current.
      _out = out;
      _ready =
          _ready ||
          await _engine.initialize(
            onError: (e) {
              final o = _out;
              if (o == null || o.isClosed) return;
              o.addError(e.errorMsg);
              o.close();
            },
            onStatus: (s) {
              final o = _out;
              if (o == null || o.isClosed) return;
              if (s == 'done') {
                o.close();
              } else if (s == 'notListening') {
                // On some phones (Samsung) the final result arrives well
                // after the mic closes: wait for it, 'done' usually ends
                // this earlier.
                Future<void>.delayed(const Duration(seconds: 3), () {
                  if (!o.isClosed) o.close();
                });
              }
            },
          );
      if (!_ready) {
        out.addError(
          'riconoscimento vocale non disponibile su questo telefono',
        );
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
  NativeTextToSpeech({String language = 'it-IT'}) : _language = language;
  String _language;
  String get language => _language;

  /// Switches the voice's language (applied before the next sentence).
  set language(String v) {
    if (v == _language) return;
    _language = v;
    _ready = false;
  }

  final _tts = FlutterTts();
  bool _ready = false;

  /// Loudness of this voice, 0-1 (Aura's own volume setting).
  double volume = 1.0;
  static const _googleTts = 'com.google.android.tts';

  Future<void> _init() async {
    if (_ready) return;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      // Samsung phones default to their own engine, often without Italian:
      // prefer Google's when installed.
      try {
        final engines = await _tts.getEngines;
        if (engines is List && engines.contains(_googleTts)) {
          await _tts.setEngine(_googleTts);
        }
      } catch (_) {}
    }
    await _tts.setLanguage(_language);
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
    try {
      await _tts.setVolume(volume);
    } catch (_) {}
    // Without an audio device the end is never reported: do not hang.
    await Future<void>.value(_tts.speak(sentence)).timeout(
      Duration(milliseconds: 5000 + sentence.length * 120),
      onTimeout: () {},
    );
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
