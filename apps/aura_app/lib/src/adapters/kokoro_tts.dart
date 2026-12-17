/// Aura's own voice: Kokoro (Apache 2.0) running on the device through
/// sherpa-onnx. The voice is a blend of two styles made for Aura, so no other
/// product sounds exactly like her. Text becomes IPA with [ItalianG2p].
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:aura_core/aura_core.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

import 'crash_guard.dart';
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

/// Supertonic 3 voice used for Aura: F3, chosen by the user (0-4 female
/// F1-F5, 5-9 male).
const neuralVoiceSid = 2;

class KokoroTextToSpeech implements PreparingTextToSpeech {
  KokoroTextToSpeech(
    this._store, {
    this.speed = 1.0,
    this.splitFirst = true,
    this.neural = false,
  });

  /// Supertonic 3 (reads Italian text itself) instead of Kokoro.
  final bool neural;

  /// The guarded step: a crash while the neural voice starts switches it
  /// off, and the classic voice speaks from the next start.
  static const neuralStep = 'voce neurale';

  /// Split a long first sentence at a comma to start speaking sooner.
  final bool splitFirst;

  final ModelStore _store;
  final double speed;

  /// Loudness of Aura's voice, 0-1, apart from the system volume.
  double volume = 1.0;

  /// The neural voice reads this language; the classic one only Italian.
  String get language => _language;
  String _language = 'it';
  set language(String code) {
    _language = code;
    _worker?.setLanguage(code);
  }

  final _g2p = const ItalianG2p();
  AudioPlayer _player = AudioPlayer();
  KokoroWorker? _worker;
  Future<KokoroWorker>? _starting;
  int _generation = 0;
  Completer<void>? _playing;
  int _played = 0;

  /// Synthesis started ahead of time by [prepare], by text.
  final _ready = <String, Future<String?>>{};

  SpeechModel get _model =>
      neural ? SpeechModel.neuralVoice : SpeechModel.auraVoice;

  Future<bool> get isReady => _store.isReady(_model);

  Future<KokoroWorker> _ensureWorker() async {
    if (_worker != null) return _worker!;
    return _starting ??= () async {
      if (neural) {
        const m = SpeechModel.neuralVoice;
        final w = await CrashGuard.guard(
          neuralStep,
          () async => KokoroWorker.spawn(
            model: await _store.path(m, 'vocoder.int8.onnx'),
            voices: '',
            tokens: '',
            supertonicDir: (await _store.path(
              m,
              'tts.json',
            )).replaceFirst(RegExp(r'[\\/]tts\.json$'), ''),
          ),
        );
        if (_language != 'it') w.setLanguage(_language);
        _worker = w;
        return w;
      }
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

  /// Synthesizes [text] into a WAV file, written by the worker so the UI
  /// thread never handles the samples. Null when there is nothing to say.
  Future<String?> _synth(String text) async {
    // Supertonic reads Italian itself; Kokoro needs it as IPA.
    final input = neural ? cleanForSpeech(text) : _g2p.toIpa(text);
    if (input.isEmpty) return null;
    final worker = await _ensureWorker();
    final dir = await getTemporaryDirectory();
    final file = '${dir.path}/aura-${_played++}.wav';
    final bool ok;
    try {
      ok = await worker
          .generateFile(
            input.runes.toList(),
            speed,
            file,
            pause: pauseAfter(text),
          )
          .timeout(const Duration(seconds: 45));
    } on TimeoutException {
      // The voice worker hung: drop it, the next sentence starts a new one.
      voiceTrace.mark('voce bloccata: riparto');
      if (identical(_worker, worker)) {
        _worker = null;
        _starting = null;
        worker.close();
      }
      rethrow;
    }
    voiceTrace.mark('voce pronta: "${_short(text)}"');
    return ok ? file : null;
  }

  static String _short(String t) =>
      t.length > 24 ? '${t.substring(0, 24)}…' : t;

  /// Starts synthesizing every part of [sentence] now (in order, one at a
  /// time in the worker), so each plays right after the previous one.
  @override
  void prepare(String sentence) {
    for (final part in splitForSpeech(sentence, splitFirst: splitFirst)) {
      _ready.putIfAbsent(part, () => _synth(part)..ignore());
    }
  }

  @override
  Future<void> speak(String sentence, {required OutputChannel channel}) async {
    if (channel == OutputChannel.silent) return;
    final gen = _generation;
    prepare(sentence);
    for (final part in splitForSpeech(sentence, splitFirst: splitFirst)) {
      final file = await (_ready.remove(part) ?? _synth(part));
      // stop() was called while generating: drop the rest.
      if (gen != _generation) return;
      if (file != null) await _play(file);
    }
  }

  Future<void> _play(String file) async {
    final done = _playing = Completer<void>();
    final sub = _player.onPlayerComplete.listen((_) {
      if (!done.isCompleted) done.complete();
    });
    try {
      try {
        await _player
            .play(DeviceFileSource(file), volume: volume)
            .timeout(const Duration(seconds: 5));
      } on TimeoutException {
        // The audio device stopped answering (sleep, headset swap): start
        // over with a new player so the next sentence is heard.
        voiceTrace.mark('audio bloccato: riparto');
        await _resetPlayer();
        await _player
            .play(DeviceFileSource(file), volume: volume)
            .timeout(const Duration(seconds: 5));
      }
      voiceTrace.mark('audio parte');
      // No audio device (or a driver that never reports the end): never
      // hang the conversation, move on once the sound would have ended.
      final head = await File(file).openRead(24, 28).first;
      final rate = ByteData.sublistView(
        Uint8List.fromList(head),
      ).getUint32(0, Endian.little);
      final seconds = (await File(file).length() - 44) / (rate * 2);
      await done.future.timeout(
        Duration(milliseconds: (seconds * 1000).round() + 3000),
        onTimeout: () {},
      );
      voiceTrace.mark('audio finito');
    } finally {
      await sub.cancel();
      unawaited(File(file).delete().catchError((_) => File(file)));
    }
  }

  Future<void> _resetPlayer() async {
    final old = _player;
    _player = AudioPlayer();
    unawaited(
      old.dispose().timeout(const Duration(seconds: 2)).catchError((_) {}),
    );
  }

  @override
  Future<void> stop() async {
    _generation++;
    _ready.clear();
    try {
      await _player.stop().timeout(const Duration(seconds: 2));
    } catch (_) {
      await _resetPlayer();
    }
    final p = _playing;
    if (p != null && !p.isCompleted) p.complete();
  }

  Future<void> dispose() async {
    await stop();
    await _player.dispose();
    _worker?.close();
  }
}

/// Text as a voice should read it: no symbols it would spell out.
String cleanForSpeech(String text) => text
    .replaceAll(RegExp(r'[*_#`~<>\[\]{}|]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Splits text into the pieces synthesized one by one: sentences, with a
/// long first sentence cut at a comma so the voice starts sooner.
List<String> splitForSpeech(String text, {bool splitFirst = true}) {
  final parts = [
    for (final m in RegExp(r'[^.!?…]+[.!?…]*').allMatches(text))
      if (m[0]!.trim().isNotEmpty) m[0]!.trim(),
  ];
  if (parts.isEmpty) return const [];
  final first = parts.first;
  final comma = splitFirst && first.length > 70 ? first.indexOf(',', 20) : -1;
  if (comma > 0 && comma < first.length - 15) {
    parts
      ..removeAt(0)
      ..insertAll(0, [
        first.substring(0, comma + 1).trim(),
        first.substring(comma + 1).trim(),
      ]);
  }
  return parts;
}

/// The pause a speaker leaves after [text]: short after a comma, longer at
/// the end of a sentence. Kokoro's own silences vary from clip to clip,
/// which is what made Aura sound choppy.
double pauseAfter(String text) {
  final t = text.trimRight();
  if (t.endsWith(',') || t.endsWith(':') || t.endsWith(';')) return 0.09;
  if (t.endsWith('?') || t.endsWith('!')) return 0.2;
  if (t.endsWith('.') || t.endsWith('…')) return 0.18;
  return 0.06;
}

/// Trims the clip's leading and trailing silence and ends it with exactly
/// [pause] seconds of quiet, so clips join like one continuous voice.
Float32List withNaturalPause(
  Float32List x,
  int rate,
  double pause, {
  double leadIn = 0.15,
}) {
  const quiet = 0.008;
  var start = 0, end = x.length;
  while (start < end && x[start].abs() < quiet) {
    start++;
  }
  while (end > start && x[end - 1].abs() < quiet) {
    end--;
  }
  // Keep a breath of the original edges: cut consonants sound clipped.
  start = (start - rate * 0.02).floor().clamp(0, x.length);
  end = (end + rate * 0.04).ceil().clamp(0, x.length);
  // Windows opens the audio device as a clip starts and drops its first
  // tenth of a second: lead in with quiet so no word is eaten, and take
  // that quiet off the tail so clips still join at the same pace.
  final lead = (rate * leadIn).round();
  final tail = (rate * math.max(0.03, pause - leadIn)).round();
  final out = Float32List(lead + end - start + tail)
    ..setRange(lead, lead + end - start, x, start);
  final fade = math.min((rate * 0.008).round(), end - start);
  for (var i = 0; i < fade; i++) {
    out[lead + i] *= i / fade;
  }
  return out;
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
    String? supertonicDir,
  }) async {
    final fromWorker = ReceivePort();
    final isolate = await Isolate.spawn(_main, (
      fromWorker.sendPort,
      model,
      voices,
      tokens,
      libPath,
      supertonicDir,
    ), debugName: 'aura-tts');
    final responses = fromWorker.asBroadcastStream();
    final first = await responses.first;
    if (first is! SendPort) throw StateError('TTS non avviato: $first');
    return KokoroWorker._(isolate, first, responses);
  }

  /// Supertonic only: the language it reads in ('it', 'en', ...).
  void setLanguage(String code) => _requests.send(('lang', code));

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

  /// Like [generate], but the worker writes a WAV file at [path] (pure
  /// Dart writer: sherpa's own needs bindings in the calling isolate).
  /// False when there was no audio.
  Future<bool> generateFile(
    List<int> codepoints,
    double speed,
    String path, {
    double pause = 0.12,
  }) {
    final result = _queue.then((_) async {
      _requests.send((codepoints, speed, path, pause));
      final r = await _responses.first;
      if (r is bool) return r;
      throw StateError('Sintesi fallita: $r');
    });
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  void close() => _isolate.kill(priority: Isolate.immediate);

  static void _main((SendPort, String, String, String, String?, String?) args) {
    final (out, model, voices, tokens, libPath, st) = args;
    try {
      so.initBindings(libPath);
      final tts = so.OfflineTts(
        so.OfflineTtsConfig(
          model: so.OfflineTtsModelConfig(
            kokoro: st != null
                ? const so.OfflineTtsKokoroModelConfig()
                : so.OfflineTtsKokoroModelConfig(
                    model: model,
                    voices: voices,
                    tokens: tokens,
                  ),
            supertonic: st == null
                ? const so.OfflineTtsSupertonicModelConfig()
                : so.OfflineTtsSupertonicModelConfig(
                    durationPredictor: '$st/duration_predictor.int8.onnx',
                    textEncoder: '$st/text_encoder.int8.onnx',
                    vectorEstimator: '$st/vector_estimator.int8.onnx',
                    vocoder: '$st/vocoder.int8.onnx',
                    ttsJson: '$st/tts.json',
                    unicodeIndexer: '$st/unicode_indexer.bin',
                    voiceStyle: '$st/voice.bin',
                  ),
            // Phones with 8 cores have room next to the brain (3 threads);
            // on smaller ones more threads just fight with it.
            numThreads: Platform.isAndroid || Platform.isIOS
                ? (Platform.numberOfProcessors >= 8 ? 3 : 2)
                // PC: next to the brain's half of the cores, a quarter
                // at most, so the two never fill the processor together.
                : (Platform.numberOfProcessors ~/ 4).clamp(1, 3),
          ),
        ),
      );
      final inbox = ReceivePort();
      out.send(inbox.sendPort);
      var lang = 'it';
      inbox.listen((msg) {
        if (msg is (String, String) && msg.$1 == 'lang') {
          lang = msg.$2;
          return;
        }
        final (
          List<int> cps,
          double speed,
          String? path,
          double pause,
        ) = switch (msg) {
          (List<int> c, double s, String p, double z) => (c, s, p, z),
          (List<int> c, double s, String p) => (c, s, p, 0.12),
          (List<int> c, double s) => (c, s, null, 0.0),
          _ => throw ArgumentError('$msg'),
        };
        try {
          final a = st != null
              // Supertonic: plain Italian text, Aura's voice, 5 steps.
              ? tts.generateWithConfig(
                  text: String.fromCharCodes(cps),
                  config: so.OfflineTtsGenerationConfig(
                    sid: neuralVoiceSid,
                    speed: speed,
                    extra: {'lang': lang},
                  ),
                )
              : tts.generateWithConfig(
                  text: '',
                  config: so.OfflineTtsGenerationConfig(
                    sid: 0,
                    speed: speed,
                    phonemeCodepoints: [cps],
                  ),
                );
          final loud = louder(a.samples);
          if (path == null) {
            out.send((loud, a.sampleRate));
          } else if (a.samples.isEmpty) {
            out.send(false);
          } else {
            final shaped = withNaturalPause(loud, a.sampleRate, pause);
            File(
              path,
            ).writeAsBytesSync(wavBytes(shaped, a.sampleRate), flush: true);
            out.send(true);
          }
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
class FallbackTextToSpeech implements PreparingTextToSpeech {
  FallbackTextToSpeech(
    this.primary,
    this.fallback, {
    this.onError,
    this.timeout = const Duration(seconds: 90),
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
  void prepare(String sentence) {
    final p = primary;
    if (p is PreparingTextToSpeech) p.prepare(sentence);
  }

  @override
  Future<void> stop() async {
    await primary.stop();
    await fallback.stop();
  }
}

/// Brings a synthesized sentence to a clear speaking level. The voice
/// models come out quiet (the neural one well below -20 dBFS), so even at
/// full volume Aura was hard to hear: the level is raised to about
/// -15 dBFS (at most 8x), and the rare peaks above 0.9 are rounded off
/// softly instead of clipping.
Float32List louder(Float32List samples, {double target = 0.18}) {
  if (samples.isEmpty) return samples;
  var sum = 0.0;
  for (final x in samples) {
    sum += x * x;
  }
  final rms = math.sqrt(sum / samples.length);
  if (rms < 1e-4) return samples;
  final gain = (target / rms).clamp(1.0, 8.0);
  if (gain == 1.0) return samples;
  final out = Float32List(samples.length);
  const knee = 0.9;
  for (var i = 0; i < samples.length; i++) {
    final x = samples[i] * gain;
    final a = x.abs();
    out[i] = a <= knee
        ? x
        : x.sign * (knee + (1 - knee) * _tanh((a - knee) / (1 - knee)));
  }
  return out;
}

double _tanh(double x) {
  final e = math.exp(2 * x);
  return (e - 1) / (e + 1);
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
