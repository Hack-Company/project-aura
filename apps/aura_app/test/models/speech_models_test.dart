// End-to-end check of Aura's on-device voice and offline listening with the
// real models: Aura says a sentence, the recognizer must understand it.
//   AURA_MODELS_DIR=/path SHERPA_LIB=<dir of libsherpa-onnx-c-api> \
//     flutter test test/models --run-skipped
// The folder holds kokoro/ (model.onnx, voices.bin, tokens.txt) and
// parakeet/ (silero_vad.onnx, encoder/decoder/joiner .int8.onnx, tokens.txt).
@Tags(['models'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:aura_app/src/adapters/kokoro_tts.dart';
import 'package:aura_app/src/adapters/offline_stt.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final dir = Platform.environment['AURA_MODELS_DIR'] ?? '';
  final lib = Platform.environment['SHERPA_LIB'];

  test('Aura speaks, offline listening understands', () async {
    final k = '$dir/kokoro';
    final voices = await ensureBlendedVoices('$k/voices.bin');
    final tts = await KokoroWorker.spawn(
        model: '$k/model.onnx', voices: voices, tokens: '$k/tokens.txt', libPath: lib);
    const sentence = 'Tra dieci minuti hai la riunione: ti conviene partire adesso.';
    final ipa = const ItalianG2p().toIpa(sentence);
    final audio = await tts.generate(ipa.runes.toList(), 1.0);
    expect(audio.sampleRate, 24000);
    expect(audio.samples.length, greaterThan(24000));
    tts.close();

    // Naive 24k -> 16k resample, then 1 s of silence so the VAD closes.
    final n = audio.samples.length * 2 ~/ 3;
    final pcm = List<double>.generate(n, (i) => audio.samples[i * 3 ~/ 2]);
    pcm.addAll(List.filled(16000, 0.0));

    final p = '$dir/parakeet';
    final stt = await OfflineSttWorker.spawn([
      '$p/silero_vad.onnx',
      '$p/encoder.int8.onnx',
      '$p/decoder.int8.onnx',
      '$p/joiner.int8.onnx',
      '$p/tokens.txt',
    ], libPath: lib);
    stt.reset();
    for (var i = 0; i < pcm.length; i += 1600) {
      stt.feed(Float32List.fromList(pcm.sublist(i, (i + 1600).clamp(0, pcm.length))));
    }
    stt.flush();
    final text = (await stt.result).toLowerCase();
    stt.close();
    expect(text, contains('minuti hai la riunione'));
    expect(text, contains('partire'));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
