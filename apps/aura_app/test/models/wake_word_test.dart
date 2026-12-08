// Aura's wake word with the real models, through the app's own ONNX
// Runtime binding. AURA_WAKE_DIR holds pos.f32 / neg.f32 (raw float32,
// 16 kHz) made by the training scripts.
//   AURA_WAKE_DIR=/path SHERPA_LIB=<dir of libonnxruntime> \
//     flutter test test/models --run-skipped
@Tags(['models'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:aura_app/src/adapters/aura_wake_word.dart';
import 'package:aura_app/src/adapters/ort_lite.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final dir = Platform.environment['AURA_WAKE_DIR'] ?? '';
  final lib = Platform.environment['SHERPA_LIB'];

  Float32List read(String f) =>
      File('$dir/$f').readAsBytesSync().buffer.asFloat32List();

  test('fires on "Aura", stays quiet on a similar sentence', () {
    Uint8List asset(String n) => File('assets/wake/$n').readAsBytesSync();
    final d = AuraWakeDetector.load(OrtLite.open(libDir: lib),
        asset('melspectrogram.onnx'), asset('embedding_model.onnx'), asset('aura_it.onnx'));
    double maxScore(Float32List audio) {
      d.reset();
      var best = 0.0;
      for (var i = 0; i < audio.length; i += 1600) {
        for (final s in d.accept(Float32List.sublistView(audio, i, (i + 1600).clamp(0, audio.length)))) {
          if (s > best) best = s;
        }
      }
      return best;
    }

    expect(maxScore(read('pos.f32')), greaterThan(0.9));
    expect(maxScore(read('neg.f32')), lessThan(0.5));
  });
}
