// Aura's neural voice (Supertonic 3) with the real model:
//   AURA_SUPERTONIC_DIR=/path SHERPA_LIB=<dir of libsherpa-onnx-c-api> \
//     flutter test test/models/neural_voice_test.dart --run-skipped
@Tags(['models'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:aura_app/src/adapters/kokoro_tts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final dir = Platform.environment['AURA_SUPERTONIC_DIR'] ?? '';
  final lib = Platform.environment['SHERPA_LIB'];

  test('the neural voice reads Italian text into a clean WAV', () async {
    final tts = await KokoroWorker.spawn(
      model: '',
      voices: '',
      tokens: '',
      libPath: lib,
      supertonicDir: dir,
    );
    final out = '${Directory.systemTemp.path}/aura-neural-test.wav';
    final w = Stopwatch()..start();
    final ok = await tts.generateFile(
      cleanForSpeech(
        'Fatto: la **riunione** è alle nove, porta l\'ombrello.',
      ).runes.toList(),
      1.0,
      out,
      pause: 0.18,
    );
    tts.close();
    expect(ok, isTrue);
    final bytes = await File(out).readAsBytes();
    final rate = bytes.buffer.asByteData().getUint32(24, Endian.little);
    final seconds = (bytes.length - 44) / (rate * 2);
    // ignore: avoid_print
    print(
      'neurale: ${seconds.toStringAsFixed(1)} s in ${w.elapsedMilliseconds} ms',
    );
    expect(rate, 44100);
    expect(seconds, inInclusiveRange(2.0, 8.0));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
