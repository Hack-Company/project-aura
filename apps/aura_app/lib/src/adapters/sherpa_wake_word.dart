/// On-device wake word ("Aura") with sherpa-onnx keyword spotting.
/// No audio ever leaves the phone; no per-user licence fee.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

class SherpaWakeWord implements WakeWordEngine {
  SherpaWakeWord({this.threshold = 0.25, this.score = 1.5});

  /// Lower = more sensitive (more false triggers).
  final double threshold;
  final double score;

  static const _sampleRate = 16000;
  static const _files = [
    'encoder.int8.onnx',
    'decoder.int8.onnx',
    'joiner.int8.onnx',
    'tokens.txt',
    'keywords.txt',
  ];

  final _activations = StreamController<ActivationSource>.broadcast();
  final _recorder = AudioRecorder();
  so.KeywordSpotter? _spotter;
  so.OnlineStream? _stream;
  StreamSubscription<Uint8List>? _mic;

  @override
  Stream<ActivationSource> get activations => _activations.stream;

  Future<void> _ensureLoaded() async {
    if (_spotter != null) return;
    so.initBindings();
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/kws');
    await dir.create(recursive: true);
    for (final f in _files) {
      final out = File('${dir.path}/$f');
      final data = await rootBundle.load('assets/kws/$f');
      if (!out.existsSync() || out.lengthSync() != data.lengthInBytes) {
        await out.writeAsBytes(data.buffer.asUint8List(), flush: true);
      }
    }
    String p(String f) => '${dir.path}/$f';
    _spotter = so.KeywordSpotter(so.KeywordSpotterConfig(
      model: so.OnlineModelConfig(
        transducer: so.OnlineTransducerModelConfig(
          encoder: p('encoder.int8.onnx'),
          decoder: p('decoder.int8.onnx'),
          joiner: p('joiner.int8.onnx'),
        ),
        tokens: p('tokens.txt'),
        numThreads: 1,
        debug: false,
      ),
      keywordsFile: p('keywords.txt'),
      keywordsThreshold: threshold,
      keywordsScore: score,
    ));
  }

  @override
  Future<void> start() async {
    if (_mic != null) return;
    if (!await _recorder.hasPermission()) return;
    await _ensureLoaded();
    final spotter = _spotter!;
    _stream = spotter.createStream();
    final audio = await _recorder.startStream(const RecordConfig(
        // Keep listening while Aura speaks or the earbuds change: the
        // default pauses on audio focus loss and never resumes by itself.
        audioInterruption: AudioInterruptionMode.none,
        audioRouteChange: AudioRouteChangeMode.follow,
      encoder: AudioEncoder.pcm16bits,
      sampleRate: _sampleRate,
      numChannels: 1,
      echoCancel: true,
      noiseSuppress: true,
    ));
    _mic = audio.listen((bytes) {
      final stream = _stream;
      if (stream == null) return;
      stream.acceptWaveform(samples: pcm16ToFloat32(bytes), sampleRate: _sampleRate);
      while (spotter.isReady(stream)) {
        spotter.decode(stream);
        if (spotter.getResult(stream).keyword.isNotEmpty) {
          spotter.reset(stream);
          _activations.add(ActivationSource.wakeWord);
        }
      }
    });
  }

  @override
  Future<void> stop() async {
    await _mic?.cancel();
    _mic = null;
    if (await _recorder.isRecording()) await _recorder.stop();
    _stream?.free();
    _stream = null;
  }

  static Float32List pcm16ToFloat32(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final out = Float32List(bytes.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }
}
