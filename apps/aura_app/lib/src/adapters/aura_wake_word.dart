/// Aura's own wake word, trained on Italian pronunciations of "Aura".
/// Audio features come from openWakeWord's open models (Apache 2.0); the
/// small classifier on top was trained for Aura. Runs fully on the device
/// in a background isolate, through the onnxruntime that sherpa-onnx ships.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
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
  static AuraWakeDetector load(OrtLite ort, Uint8List mel, Uint8List emb, Uint8List cls) =>
      AuraWakeDetector(ort.load(mel), ort.load(emb), ort.load(cls));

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

  /// Score above which a step counts, and how many steps in a row trigger.
  final double threshold;
  final int consecutive;

  final _activations = StreamController<ActivationSource>.broadcast();
  final _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _mic;
  Isolate? _isolate;
  SendPort? _toWorker;
  ReceivePort? _fromWorker;

  @override
  Stream<ActivationSource> get activations => _activations.stream;

  Future<void> _ensureWorker() async {
    if (_toWorker != null) return;
    Future<Uint8List> asset(String n) async =>
        (await rootBundle.load('assets/wake/$n')).buffer.asUint8List();
    final models = (
      await asset('melspectrogram.onnx'),
      await asset('embedding_model.onnx'),
      await asset('aura_it.onnx'),
    );
    final port = ReceivePort();
    _fromWorker = port;
    _isolate = await Isolate.spawn(_main, (port.sendPort, models, threshold, consecutive),
        debugName: 'aura-wake');
    final ready = Completer<SendPort>();
    port.listen((m) {
      if (m is SendPort) {
        ready.complete(m);
      } else if (m == 'wake') {
        _activations.add(ActivationSource.wakeWord);
      } else if (m is String && !ready.isCompleted) {
        ready.completeError(StateError(m));
      }
    });
    _toWorker = await ready.future;
  }

  @override
  Future<void> start() async {
    if (_mic != null) return;
    if (!await _recorder.hasPermission()) return;
    await _ensureWorker();
    _toWorker!.send('reset');
    final audio = await _recorder.startStream(const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: 16000,
      numChannels: 1,
      echoCancel: true,
      noiseSuppress: true,
    ));
    _mic = audio.listen((b) => _toWorker?.send(SherpaWakeWord.pcm16ToFloat32(b)));
  }

  @override
  Future<void> stop() async {
    await _mic?.cancel();
    _mic = null;
    if (await _recorder.isRecording()) await _recorder.stop();
  }

  Future<void> dispose() async {
    await stop();
    _isolate?.kill(priority: Isolate.immediate);
    _fromWorker?.close();
  }

  static void _main((SendPort, (Uint8List, Uint8List, Uint8List), double, int) args) {
    final (out, (mel, emb, cls), threshold, consecutive) = args;
    try {
      final d = AuraWakeDetector.load(OrtLite.open(), mel, emb, cls);
      var run = 0;
      var cooldown = 0;
      final inbox = ReceivePort();
      out.send(inbox.sendPort);
      inbox.listen((m) {
        if (m == 'reset') {
          d.reset();
          run = 0;
          return;
        }
        for (final s in d.accept(m as Float32List)) {
          if (cooldown > 0) {
            cooldown--;
            continue;
          }
          run = s >= threshold ? run + 1 : 0;
          if (run >= consecutive) {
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
