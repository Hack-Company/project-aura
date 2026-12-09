/// Aura's own voice: Kokoro (Apache 2.0) running on the device through
/// sherpa-onnx. The voice is a blend of two styles made for Aura, so no other
/// product sounds exactly like her. Text becomes IPA with [ItalianG2p].
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:aura_core/aura_core.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

import 'model_store.dart';

/// Aura's voice: Kokoro style ids and weights (if_sara 70%, bf_emma 30%).
const auraVoiceBlend = {35: 0.7, 21: 0.3};

/// Kokoro v1.0 voices.bin layout: speakers x 510 x 256 float32.
const _styleLen = 510 * 256;

/// Writes voices-aura.bin: same table, slot 0 replaced by the blend.
Future<String> ensureBlendedVoices(String voicesPath) async {
  final out = File(voicesPath.replaceFirst('voices.bin', 'voices-aura.bin'));
  if (out.existsSync()) return out.path;
  final bytes = await File(voicesPath).readAsBytes();
  final table = Float32List.view(
    bytes.buffer,
    bytes.offsetInBytes,
    bytes.length ~/ 4,
  );
  final blend = Float32List(_styleLen);
  for (final MapEntry(key: id, value: w) in auraVoiceBlend.entries) {
    final base = id * _styleLen;
    for (var i = 0; i < _styleLen; i++) {
      blend[i] += w * table[base + i];
    }
  }
  table.setRange(0, _styleLen, blend);
  await out.writeAsBytes(bytes, flush: true);
  return out.path;
}

class KokoroTextToSpeech implements TextToSpeech {
  KokoroTextToSpeech(this._store, {this.speed = 1.0});

  final ModelStore _store;
  final double speed;
  final _g2p = const ItalianG2p();
  final _player = AudioPlayer();
  KokoroWorker? _worker;
  Future<KokoroWorker>? _starting;
  int _generation = 0;
  Completer<void>? _playing;

  Future<bool> get isReady => _store.isReady(SpeechModel.auraVoice);

  Future<KokoroWorker> _ensureWorker() async {
    if (_worker != null) return _worker!;
    return _starting ??= () async {
      const m = SpeechModel.auraVoice;
      final voices = await ensureBlendedVoices(
        await _store.path(m, 'voices.bin'),
      );
      final w = await KokoroWorker.spawn(
        model: await _store.path(m, 'model.onnx'),
        voices: voices,
        tokens: await _store.path(m, 'tokens.txt'),
      );
      _worker = w;
      return w;
    }();
  }

  /// Loads the model ahead of the first sentence.
  Future<void> warmUp() async => _ensureWorker();

  @override
  Future<void> speak(String sentence, {required OutputChannel channel}) async {
    if (channel == OutputChannel.silent) return;
    final ipa = _g2p.toIpa(sentence);
    if (ipa.isEmpty) return;
    final gen = ++_generation;
    final worker = await _ensureWorker();
    final audio = await worker.generate(ipa.runes.toList(), speed);
    // stop() was called while generating: drop this sentence.
    if (gen != _generation || audio.samples.isEmpty) return;
    final dir = await getTemporaryDirectory();
    final file = '${dir.path}/aura-$gen.wav';
    // Pure Dart: sherpa's own writer needs its bindings initialized in this
    // isolate, which only the worker does (silent voice on Android).
    await File(file).writeAsBytes(wavBytes(audio.samples, audio.sampleRate));
    final done = _playing = Completer<void>();
    final sub = _player.onPlayerComplete.listen((_) {
      if (!done.isCompleted) done.complete();
    });
    try {
      await _player.play(DeviceFileSource(file));
      await done.future;
    } finally {
      await sub.cancel();
      unawaited(File(file).delete().catchError((_) => File(file)));
    }
  }

  @override
  Future<void> stop() async {
    _generation++;
    await _player.stop();
    final p = _playing;
    if (p != null && !p.isCompleted) p.complete();
  }

  Future<void> dispose() async {
    await stop();
    await _player.dispose();
    _worker?.close();
  }
}

class KokoroAudio {
  const KokoroAudio(this.samples, this.sampleRate);
  final Float32List samples;
  final int sampleRate;
}

/// Keeps the model in a background isolate (public for the model tests) so synthesis never blocks the UI.
class KokoroWorker {
  KokoroWorker._(this._isolate, this._requests, this._responses);

  final Isolate _isolate;
  final SendPort _requests;
  final Stream<Object?> _responses;
  Future<void> _queue = Future.value();

  static Future<KokoroWorker> spawn({
    required String model,
    required String voices,
    required String tokens,
    String? libPath,
  }) async {
    final fromWorker = ReceivePort();
    final isolate = await Isolate.spawn(_main, (
      fromWorker.sendPort,
      model,
      voices,
      tokens,
      libPath,
    ), debugName: 'aura-tts');
    final responses = fromWorker.asBroadcastStream();
    final first = await responses.first;
    if (first is! SendPort) throw StateError('TTS non avviato: $first');
    return KokoroWorker._(isolate, first, responses);
  }

  Future<KokoroAudio> generate(List<int> codepoints, double speed) {
    final result = _queue.then((_) async {
      _requests.send((codepoints, speed));
      final r = await _responses.first;
      if (r is (Float32List, int)) return KokoroAudio(r.$1, r.$2);
      throw StateError('Sintesi fallita: $r');
    });
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  void close() => _isolate.kill(priority: Isolate.immediate);

  static void _main((SendPort, String, String, String, String?) args) {
    final (out, model, voices, tokens, libPath) = args;
    try {
      so.initBindings(libPath);
      final tts = so.OfflineTts(
        so.OfflineTtsConfig(
          model: so.OfflineTtsModelConfig(
            kokoro: so.OfflineTtsKokoroModelConfig(
              model: model,
              voices: voices,
              tokens: tokens,
            ),
            numThreads: Platform.isAndroid || Platform.isIOS
                ? 2
                : (Platform.numberOfProcessors >= 6 ? 4 : 2),
          ),
        ),
      );
      final inbox = ReceivePort();
      out.send(inbox.sendPort);
      inbox.listen((msg) {
        final (cps, speed) = msg as (List<int>, double);
        try {
          final a = tts.generateWithConfig(
            text: '',
            config: so.OfflineTtsGenerationConfig(
              sid: 0,
              speed: speed,
              phonemeCodepoints: [cps],
            ),
          );
          out.send((a.samples, a.sampleRate));
        } catch (e) {
          out.send('$e');
        }
      });
    } catch (e) {
      out.send('$e');
    }
  }
}

/// Speaks with [primary]; on an error or a stall, says the sentence with
/// [fallback] and reports why once.
class FallbackTextToSpeech implements TextToSpeech {
  FallbackTextToSpeech(
    this.primary,
    this.fallback, {
    this.onError,
    this.timeout = const Duration(seconds: 25),
  });
  final TextToSpeech primary;
  final TextToSpeech fallback;
  final void Function(Object error)? onError;
  final Duration timeout;
  bool _reported = false;

  @override
  Future<void> speak(String sentence, {required OutputChannel channel}) async {
    try {
      await primary.speak(sentence, channel: channel).timeout(timeout);
    } catch (e) {
      await primary.stop();
      if (!_reported) {
        _reported = true;
        onError?.call(e is TimeoutException ? 'troppo lenta' : e);
      }
      await fallback.speak(sentence, channel: channel);
    }
  }

  @override
  Future<void> stop() async {
    await primary.stop();
    await fallback.stop();
  }
}

/// 16-bit PCM mono WAV from float samples (-1..1).
Uint8List wavBytes(Float32List samples, int sampleRate) {
  final n = samples.length;
  final b = ByteData(44 + n * 2);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  b.setUint32(4, 36 + n * 2, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little); // PCM
  b.setUint16(22, 1, Endian.little); // mono
  b.setUint32(24, sampleRate, Endian.little);
  b.setUint32(28, sampleRate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  b.setUint32(40, n * 2, Endian.little);
  for (var i = 0; i < n; i++) {
    b.setInt16(
      44 + i * 2,
      (samples[i].clamp(-1.0, 1.0) * 32767).round(),
      Endian.little,
    );
  }
  return b.buffer.asUint8List();
}
