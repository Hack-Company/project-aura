/// Aura's own wake word, trained on Italian pronunciations of "Aura".
/// Audio features come from openWakeWord's open models (Apache 2.0); the
/// small classifier on top was trained for Aura. Runs fully on the device
/// in a background isolate, through the onnxruntime that sherpa-onnx ships.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'ort_lite.dart';
import 'sherpa_wake_word.dart';

/// Streaming detector: feed 16 kHz audio, get a score per 80 ms step.
class AuraWakeDetector {
  AuraWakeDetector(this._mel, this._emb, this._cls);

  final OrtSession _mel, _emb, _cls;

  static const step = 1280; // 80 ms
  static const melWindow = 12512; // samples giving exactly 76 mel frames
  static const frames = 76, bins = 32, history = 16, dims = 96;

  final _audio = Float32List(melWindow);
  var _filled = 0;
  var _pending = 0;
  final _embeddings = <Float32List>[];

  /// Loads the three models from bytes.
  static AuraWakeDetector load(
    OrtLite ort,
    Uint8List mel,
    Uint8List emb,
    Uint8List cls,
  ) => AuraWakeDetector(ort.load(mel), ort.load(emb), ort.load(cls));

  void reset() {
    _audio.fillRange(0, _audio.length, 0);
    _filled = 0;
    _pending = 0;
    _embeddings.clear();
  }

  /// Adds samples (-1..1); returns the scores of the steps completed.
  List<double> accept(Float32List samples) {
    final scores = <double>[];
    var off = 0;
    while (off < samples.length) {
      final take = min(step - _pending, samples.length - off);
      // Shift left and append: the buffer always holds the latest audio.
      _audio.setRange(0, melWindow - take, _audio, take);
      _audio.setRange(melWindow - take, melWindow, samples, off);
      _filled = min(melWindow, _filled + take);
      _pending += take;
      off += take;
      if (_pending == step) {
        _pending = 0;
        final s = _stepScore();
        if (s != null) scores.add(s);
      }
    }
    return scores;
  }

  double? _stepScore() {
    if (_filled < melWindow) return null;
    final pcm = Float32List(melWindow);
    for (var i = 0; i < melWindow; i++) {
      pcm[i] = _audio[i] * 32767;
    }
    final (mel, _) = _mel.run('input', pcm, [1, melWindow], 'output');
    final m = Float32List(frames * bins);
    final start = mel.length - frames * bins;
    for (var i = 0; i < m.length; i++) {
      m[i] = mel[start + i] / 10 + 2;
    }
    final (e, _) = _emb.run('input_1', m, [1, frames, bins, 1], 'conv2d_19');
    _embeddings.add(e);
    if (_embeddings.length > history) _embeddings.removeAt(0);
    if (_embeddings.length < history) return null;
    final x = Float32List(history * dims);
    for (var i = 0; i < history; i++) {
      x.setRange(i * dims, (i + 1) * dims, _embeddings[i]);
    }
    final (p, _) = _cls.run('input', x, [1, history, dims], 'output');
    return p[0];
  }
}

/// WakeWordEngine with Aura's detector; mic in the main isolate, models in
/// a background one.
class AuraWakeWord implements WakeWordEngine {
  AuraWakeWord({this.threshold = 0.95, this.consecutive = 2});

  /// Default score above which a step counts (until the user trains their
  /// voice), and how many steps in a row trigger.
  final double threshold;
  final int consecutive;

  final _activations = StreamController<ActivationSource>.broadcast();
  final _detections = StreamController<void>.broadcast();
  final _audio = StreamController<Float32List>.broadcast();
  var _detecting = false;

  /// When true, [stop] only pauses detection and keeps the microphone open,
  /// so the offline recognizer can listen from [audio] at once: reopening
  /// the microphone costs time after every "Aura".
  bool shareMic = false;

  List<Float32List>? _sinceWake;

  /// The audio heard since "Aura" was detected, once: the words said
  /// right after it, while the recognizer was starting, are not lost.
  List<Float32List> takeSinceWake() {
    final w = _sinceWake ?? const <Float32List>[];
    _sinceWake = null;
    return w;
  }

  /// Raw 16 kHz microphone samples while the microphone is open.
  Stream<Float32List> get audio => _audio.stream;
  final _levels = StreamController<double>.broadcast();
  final _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _mic;
  Isolate? _isolate;
  SendPort? _toWorker;
  ReceivePort? _fromWorker;
  Completer<double?>? _capture;

  @override
  Stream<ActivationSource> get activations => _activations.stream;

  /// 0..1 every 80 ms while listening: how much this sounds like "Aura".
  Stream<double> get levels => _levels.stream;

  /// Every detection, also while [training] (for the voice training page).
  Stream<void> get detections => _detections.stream;

  /// While true detections do not wake Aura up (voice training page).
  bool training = false;

  /// Whether the microphone is open.
  bool get running => _mic != null;

  Future<File> _voiceFile() async => File(
    '${(await getApplicationSupportDirectory()).path}/wake/threshold.txt',
  );

  /// The threshold learned from the user's own voice, null if not trained.
  Future<double?> loadVoice() async {
    final f = await _voiceFile();
    if (!f.existsSync()) return null;
    return double.tryParse((await f.readAsString()).trim());
  }

  /// Learns the user's threshold from the scores of their takes (empty =
  /// forget it) and starts using it. Returns the threshold in use.
  Future<double> saveVoice(List<double> takes) async {
    final f = await _voiceFile();
    final t = takes.isEmpty ? threshold : personalThreshold(takes);
    if (takes.isEmpty) {
      if (f.existsSync()) await f.delete();
    } else {
      await f.parent.create(recursive: true);
      await f.writeAsString('$t', flush: true);
    }
    _toWorker?.send(('threshold', t));
    return t;
  }

  /// Listens for [time] and returns the moment that sounded most like
  /// "Aura": its score (null if the mic is off or nobody spoke).
  Future<double?> capture([
    Duration time = const Duration(milliseconds: 2500),
  ]) async {
    if (_toWorker == null || _mic == null) return null;
    final c = _capture = Completer<double?>();
    _toWorker!.send('capture');
    Future<void>.delayed(time, () => _toWorker?.send('captured'));
    return c.future;
  }

  Future<void> _ensureWorker() async {
    if (_toWorker != null) return;
    Future<Uint8List> asset(String n) async =>
        (await rootBundle.load('assets/wake/$n')).buffer.asUint8List();
    final models = (
      await asset('melspectrogram.onnx'),
      await asset('embedding_model.onnx'),
      await asset('aura_it.onnx'),
    );
    final personal = await loadVoice();
    final port = ReceivePort();
    _fromWorker = port;
    _isolate = await Isolate.spawn(_main, (
      port.sendPort,
      models,
      personal ?? threshold,
      consecutive,
    ), debugName: 'aura-wake');
    final ready = Completer<SendPort>();
    port.listen((m) {
      if (m is SendPort) {
        ready.complete(m);
      } else if (m == 'wake') {
        _sinceWake = [];
        _detections.add(null);
        if (!training) _activations.add(ActivationSource.wakeWord);
      } else if (m is double) {
        _levels.add(m);
      } else if (m is (double, double)) {
        // Too quiet: nobody spoke during the capture.
        _capture?.complete(m.$2 < _minSpeechRms ? null : m.$1);
        _capture = null;
      } else if (m is String && !ready.isCompleted) {
        ready.completeError(StateError(m));
      }
    });
    _toWorker = await ready.future;
  }

  @override
  Future<void> start() async {
    if (_mic != null) {
      if (!_detecting) {
        _toWorker?.send('reset');
        _detecting = true;
      }
      return;
    }
    if (!await _recorder.hasPermission()) return;
    await _ensureWorker();
    _toWorker!.send('reset');
    _detecting = true;
    // Raw microphone: noise suppression and echo cancelling reshape the
    // voice the model was trained on, and can hide a quiet "Aura".
    final audio = await _recorder.startStream(
      const RecordConfig(
        // Keep listening while Aura speaks or the earbuds change: the
        // default pauses on audio focus loss and never resumes by itself.
        audioInterruption: AudioInterruptionMode.none,
        audioRouteChange: AudioRouteChangeMode.follow,
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
      ),
    );
    _mic = audio.listen((b) {
      final x = SherpaWakeWord.pcm16ToFloat32(b);
      if (_audio.hasListener) _audio.add(x);
      final w = _sinceWake;
      if (w != null) {
        // Keep at most ~4 s: the recognizer takes it within a moment.
        if (w.length < 50) w.add(x);
      }
      if (_detecting) _toWorker?.send(x);
    });
  }

  @override
  Future<void> stop() async {
    _detecting = false;
    if (shareMic) return;
    await close();
  }

  /// Closes the microphone, also when it is shared.
  Future<void> close() async {
    _detecting = false;
    await _mic?.cancel();
    _mic = null;
    if (await _recorder.isRecording()) await _recorder.stop();
  }

  Future<void> dispose() async {
    await close();
    _isolate?.kill(priority: Isolate.immediate);
    _fromWorker?.close();
  }

  static void _main(
    (SendPort, (Uint8List, Uint8List, Uint8List), double, int) args,
  ) {
    final (out, (mel, emb, cls), threshold0, consecutive) = args;
    try {
      final d = AuraWakeDetector.load(OrtLite.open(), mel, emb, cls);
      var threshold = threshold0;
      var run = 0;
      var cooldown = 0;
      var capturing = false;
      var bestScore = 0.0;
      var peak = 0.0;
      final inbox = ReceivePort();
      out.send(inbox.sendPort);
      inbox.listen((m) {
        if (m == 'reset') {
          d.reset();
          run = 0;
          return;
        }
        if (m == 'capture') {
          capturing = true;
          bestScore = 0;
          peak = 0;
          return;
        }
        if (m == 'captured') {
          capturing = false;
          out.send((bestScore, peak));
          return;
        }
        if (m is (String, double)) {
          threshold = m.$2;
          return;
        }
        final chunk = m as Float32List;
        if (capturing) {
          var e = 0.0;
          for (final v in chunk) {
            e += v * v;
          }
          final rms = sqrt(e / max(1, chunk.length));
          if (rms > peak) peak = rms;
        }
        for (final s in d.accept(chunk)) {
          if (capturing && s > bestScore) bestScore = s;
          out.send(s);
          if (cooldown > 0) {
            cooldown--;
            continue;
          }
          run = s >= threshold ? run + 1 : 0;
          if (run >= consecutive && !capturing) {
            run = 0;
            cooldown = 12; // ~1 s before the next trigger
            out.send('wake');
          }
        }
      });
    } catch (e) {
      out.send('$e');
    }
  }
}

const _minSpeechRms = 0.01;

/// Threshold for a user whose "Aura" scores [takes]: a bit under their
/// second weakest take, never below 0.3 nor above the default 0.95. On the
/// tools/wake_word test set, going from 0.95 to 0.4 only moves false
/// alarms on near words ("Paura", "Aula"...) from 1.8% to 3.4%.
double personalThreshold(List<double> takes) {
  final s = [...takes]..sort();
  final ref = s.length > 1 ? s[1] : s.first;
  return (ref * 0.8).clamp(0.3, 0.95);
}

/// Tries [primary]; if it cannot start (e.g. no onnxruntime symbols on this
/// platform), uses [fallback] for the rest of the session.
class FallbackWakeWord implements WakeWordEngine {
  FallbackWakeWord(this.primary, this.fallback);
  final WakeWordEngine primary;
  final WakeWordEngine fallback;
  WakeWordEngine? _active;
  final _out = StreamController<ActivationSource>.broadcast();
  StreamSubscription<ActivationSource>? _sub;

  @override
  Stream<ActivationSource> get activations => _out.stream;

  @override
  Future<void> start() async {
    if (_active == null) {
      try {
        await primary.start();
        _active = primary;
      } catch (_) {
        _active = fallback;
        await fallback.start();
      }
      _sub = _active!.activations.listen(_out.add);
    } else {
      await _active!.start();
    }
  }

  @override
  Future<void> stop() async => _active?.stop();

  Future<void> dispose() async => _sub?.cancel();
}
