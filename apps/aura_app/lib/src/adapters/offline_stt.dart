/// Fully offline listening: Silero VAD finds where the sentence ends, then
/// Parakeet (CC-BY-4.0) transcribes it on the device. No audio leaves it.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

import 'aura_wake_word.dart'
    if (dart.library.js_interop) 'aura_wake_word_web.dart';
import 'model_store.dart';
import 'sherpa_wake_word.dart';
import 'speaker_id.dart';

class OfflineSpeechToText implements SpeechToText {
  OfflineSpeechToText(
    this._store, {
    this.maxListen = const Duration(seconds: 30),
    this.shared,
  });

  final ModelStore _store;

  /// The wake word's open microphone, used instead of opening a new one.
  final AuraWakeWord? shared;
  var _ownMic = false;
  final Duration maxListen;
  static const _sampleRate = 16000;

  final _recorder = AudioRecorder();
  OfflineSttWorker? _worker;
  Future<OfflineSttWorker>? _starting;
  StreamController<Transcript>? _out;
  StreamSubscription<Object?>? _mic;

  Future<bool> get isReady => _store.isReady(SpeechModel.offlineListening);

  Future<OfflineSttWorker> _ensureWorker() async {
    if (_worker != null) return _worker!;
    return _starting ??= () async {
      const m = SpeechModel.offlineListening;
      final w = await OfflineSttWorker.spawn([
        await _store.path(m, 'silero_vad.onnx'),
        await _store.path(m, 'encoder.int8.onnx'),
        await _store.path(m, 'decoder.int8.onnx'),
        await _store.path(m, 'joiner.int8.onnx'),
        await _store.path(m, 'tokens.txt'),
      ]);
      _worker = w;
      return w;
    }();
  }

  Future<void> warmUp() async => _ensureWorker();

  /// A second recognizer of its own, for live subtitles: it hears every
  /// voice. Close it when done (it holds the model in memory).
  Future<OfflineSttWorker> spawnWorker() async {
    const m = SpeechModel.offlineListening;
    return OfflineSttWorker.spawn([
      await _store.path(m, 'silero_vad.onnx'),
      await _store.path(m, 'encoder.int8.onnx'),
      await _store.path(m, 'decoder.int8.onnx'),
      await _store.path(m, 'joiner.int8.onnx'),
      await _store.path(m, 'tokens.txt'),
    ]);
  }

  /// How much the last phrase sounded like the user (null: not checked).
  double? get lastSpeakerScore => _worker?.lastScore;

  /// "Solo la mia voce": hands the user's voice print to the worker when
  /// it was recorded or forgotten since the last turn.
  Future<void> _syncSpeaker(OfflineSttWorker worker) async {
    final profile = await SpeakerId.load();
    final family = await SpeakerId.loadFamily();
    // A cheap signature: re-send (and rebuild the extractor) only on change.
    final sig = [
      profile?.threshold,
      profile?.print.take(4).join(','),
      for (final e in family.entries) '${e.key}:${e.value.threshold}',
    ].join('|');
    if (sig == _sentSig) return;
    if (profile == null && family.isEmpty) {
      worker.setSpeaker(null, null);
      _sentSig = sig;
      return;
    }
    if (!await _store.isReady(SpeechModel.speakerId)) return;
    worker.setSpeaker(
      await _store.path(SpeechModel.speakerId, 'speaker.onnx'),
      profile,
      family: family,
    );
    _sentSig = sig;
  }

  String? _sentSig;

  /// Who said the phrase just heard (a family name, or null for the user);
  /// read once by the brain.
  String? takeSpeaker() {
    final w = _worker?.lastWho;
    _worker?.lastWho = null;
    return w;
  }

  @override
  Stream<Transcript> listen({String locale = 'it-IT'}) {
    final out = _out = StreamController<Transcript>();
    Future<void> run() async {
      if (!await _recorder.hasPermission()) return out.close();
      final worker = await _ensureWorker();
      await _syncSpeaker(worker);
      worker.reset();
      final timeout = Timer(maxListen, () => worker.flush());
      // Safety net: a recognizer that never answers must not leave Aura
      // deaf (the wake word stays paused while she listens).
      final hard = Timer(maxListen + const Duration(seconds: 15), () async {
        worker.reset();
        await _stopMic();
        if (!out.isClosed) await out.close();
      });
      out.onCancel = () {
        timeout.cancel();
        hard.cancel();
      };
      final mic = shared;
      if (mic != null && mic.running) {
        _ownMic = false;
        _mic = mic.audio.listen(worker.feed);
        // What was said between "Aura" and now goes in first.
        for (final x in mic.takeSinceWake()) {
          worker.feed(x);
        }
      } else {
        _ownMic = true;
        final audio = await _recorder.startStream(
          const RecordConfig(
            // Keep listening while Aura speaks or the earbuds change: the
            // default pauses on audio focus loss and never resumes by itself.
            audioInterruption: AudioInterruptionMode.none,
            audioRouteChange: AudioRouteChangeMode.follow,
            encoder: AudioEncoder.pcm16bits,
            sampleRate: _sampleRate,
            numChannels: 1,
            echoCancel: true,
            noiseSuppress: true,
          ),
        );
        _mic = audio.listen(
          (bytes) => worker.feed(SherpaWakeWord.pcm16ToFloat32(bytes)),
        );
      }
      // Show something while the user speaks; the text arrives at the end.
      out.add(const Transcript('…', isFinal: false));
      final text = await worker.result;
      timeout.cancel();
      hard.cancel();
      await _stopMic();
      if (!out.isClosed) {
        if (text.trim().isNotEmpty) {
          out.add(Transcript(text.trim(), isFinal: true));
        }
        await out.close();
      }
    }

    run().catchError((Object _) async {
      await _stopMic();
      if (!out.isClosed) await out.close();
    });
    return out.stream;
  }

  Future<void> _stopMic() async {
    await _mic?.cancel();
    _mic = null;
    if (_ownMic && await _recorder.isRecording()) await _recorder.stop();
  }

  @override
  Future<void> cancel() async {
    _worker?.reset();
    await _stopMic();
    final out = _out;
    if (out != null && !out.isClosed) await out.close();
  }
}

/// VAD + recognizer in a background isolate. Audio goes in as it arrives;
/// one transcript comes out when the speaker stops.
class OfflineSttWorker {
  OfflineSttWorker._(this._isolate, this._requests);

  final Isolate _isolate;
  final SendPort _requests;
  Completer<String> _result = Completer();

  /// [paths]: vad, encoder, decoder, joiner, tokens.
  static Future<OfflineSttWorker> spawn(
    List<String> paths, {
    String? libPath,
  }) async {
    final port = ReceivePort();
    final isolate = await Isolate.spawn(_main, (
      port.sendPort,
      paths,
      libPath,
    ), debugName: 'aura-stt');
    final responses = port.asBroadcastStream();
    final first = await responses.first;
    if (first is! SendPort) throw StateError('STT non avviato: $first');
    final w = OfflineSttWorker._(isolate, first);
    responses.listen((m) {
      if (m is String && !w._result.isCompleted) w._result.complete(m);
      if (m is (String, String?) && m.$1 == 'who') w.lastWho = m.$2;
      if (m is double) {
        w.lastScore = m;
        // ignore: avoid_print
        print('Somiglianza con la tua voce: ${m.toStringAsFixed(2)}');
      }
    });
    return w;
  }

  Future<String> get result => _result.future;
  double? lastScore;

  /// Only phrases spoken by this voice get through (null: everyone).
  void setSpeaker(
    String? model,
    SpeakerProfile? profile, {
    Map<String, SpeakerProfile> family = const {},
  }) => _requests.send((
    'speaker',
    model,
    profile?.print,
    profile?.threshold,
    family.keys.toList(),
    [for (final p in family.values) p.print],
    [for (final p in family.values) p.threshold],
  ));

  /// Who said the last phrase: a family member's name, or null (the user).
  String? lastWho;

  void reset() {
    if (!_result.isCompleted) _result.complete('');
    _result = Completer();
    _requests.send('reset');
  }

  void feed(Float32List samples) => _requests.send(samples);
  void flush() => _requests.send('flush');
  void close() => _isolate.kill(priority: Isolate.immediate);

  static void _main((SendPort, List<String>, String?) args) {
    final (out, p, libPath) = args;
    try {
      so.initBindings(libPath);
      final vadConfig = so.VadModelConfig(
        sileroVad: so.SileroVadModelConfig(
          model: p[0],
          // Breaths and rustle through the earbuds are not speech.
          threshold: 0.6,
          minSpeechDuration: 0.3,
          minSilenceDuration: 0.6,
          maxSpeechDuration: 30,
        ),
        numThreads: 1,
        debug: false,
      );
      var vad = so.VoiceActivityDetector(
        config: vadConfig,
        bufferSizeInSeconds: 40,
      );
      final recognizer = so.OfflineRecognizer(
        so.OfflineRecognizerConfig(
          model: so.OfflineModelConfig(
            transducer: so.OfflineTransducerModelConfig(
              encoder: p[1],
              decoder: p[2],
              joiner: p[3],
            ),
            tokens: p[4],
            modelType: 'nemo_transducer',
            // Decoding runs while nothing else does: use the big cores.
            numThreads: 4,
            debug: false,
          ),
        ),
      );
      so.SpeakerEmbeddingExtractor? speaker;
      Float32List? voicePrint;
      var voiceThreshold = 0.0;
      var family = <String, SpeakerProfile>{};
      var done = false;
      var heard = 0; // samples received in this turn
      var spoke = false;

      String transcribe(Float32List samples) {
        final s = recognizer.createStream();
        s.acceptWaveform(samples: samples, sampleRate: 16000);
        recognizer.decode(s);
        final text = recognizer.getResult(s).text;
        s.free();
        return text;
      }

      void finish() {
        if (done) return;
        final parts = <String>[];
        final audio = <double>[];
        while (!vad.isEmpty()) {
          final seg = vad.front().samples;
          audio.addAll(seg);
          parts.add(transcribe(seg));
          vad.pop();
        }
        done = true;
        final ex = speaker, vp = voicePrint;
        if (ex != null &&
            (vp != null || family.isNotEmpty) &&
            audio.length > 8000) {
          final emb = SpeakerId.embed(ex, Float32List.fromList(audio));
          if (vp != null) out.send(SpeakerId.cosine(emb, vp));
          final (ok, who) = SpeakerId.identify(
            emb,
            vp == null ? null : SpeakerProfile(vp, voiceThreshold),
            family,
          );
          out.send(('who', who));
          // Someone else (TV, other people): as if nobody spoke.
          if (!ok) {
            out.send('');
            return;
          }
        } else {
          out.send(('who', null));
        }
        out.send(parts.join(' '));
      }

      final inbox = ReceivePort();
      out.send(inbox.sendPort);
      inbox.listen((msg) {
        if (msg == 'reset') {
          vad.free();
          vad = so.VoiceActivityDetector(
            config: vadConfig,
            bufferSizeInSeconds: 40,
          );
          done = false;
          heard = 0;
          spoke = false;
        } else if (msg
            is (
              String,
              String?,
              Float32List?,
              double?,
              List<String>,
              List<Float32List>,
              List<double>,
            )) {
          speaker?.free();
          speaker = null;
          voicePrint = msg.$3;
          voiceThreshold = msg.$4 ?? 0;
          family = {
            for (var i = 0; i < msg.$5.length; i++)
              msg.$5[i]: SpeakerProfile(msg.$6[i], msg.$7[i]),
          };
          final model = msg.$2;
          if (model != null && (voicePrint != null || family.isNotEmpty)) {
            speaker = SpeakerId.extractor(model);
          }
        } else if (msg == 'flush') {
          vad.flush();
          finish();
        } else if (msg is Float32List && !done) {
          vad.acceptWaveform(msg);
          heard += msg.length;
          spoke = spoke || vad.isDetected();
          // A full segment means the speaker paused long enough: done.
          // Nobody spoke within 6 s: give up quietly.
          if (!vad.isEmpty() || (!spoke && heard > 16000 * 6)) finish();
        }
      });
    } catch (e) {
      out.send(StateError('$e'));
    }
  }
}
