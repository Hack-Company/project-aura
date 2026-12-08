// End-to-end check of the on-device brain with the real model: Aura's
// persona prompt in, short Italian answers out, timed.
//   AURA_BRAIN_DIR=/path flutter test test/models/offline_brain_test.dart --run-skipped
// The folder holds models/qwen3.5-2b-q4km/model.gguf (as the app stores it).
@Tags(['models'])
library;

import 'dart:io';

import 'package:aura_app/src/adapters/local_llm.dart';
import 'package:aura_app/src/adapters/model_store.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final dir = Platform.environment['AURA_BRAIN_DIR'] ?? '';

  test('Aura answers in Italian with her persona, on the device', () async {
    final lite = Platform.environment['AURA_BRAIN_LITE'] == '1';
    final llm = LocalLlmClient(
      ModelStore(root: () async => Directory(dir)),
      model: lite ? SpeechModel.offlineBrainLite : SpeechModel.offlineBrain,
      mobile: lite,
    );
    final watch = Stopwatch()..start();
    await llm.warmUp();
    stdout.writeln('Caricamento: ${watch.elapsedMilliseconds} ms');
    addTearDown(llm.dispose);

    final tts = RecordingTts();
    final brain = AuraBrain(llm: llm, tts: tts);
    const questions = [
      'Ciao Aura, come stai?',
      'Spiegami in breve perché il cielo è blu.',
      'Ho un colloquio di lavoro domani e sono agitato, un consiglio?',
      'Quanto fa 17 per 23?',
    ];
    for (final q in questions) {
      watch.reset();
      Duration? first;
      final sub = brain.outputs.listen((_) => first ??= watch.elapsed);
      await brain.handleUtterance(q);
      await sub.cancel();
      final answer = brain.history.last.text;
      stdout.writeln(
        'D: $q\nR: $answer\n(prima frase ${first?.inMilliseconds} ms, '
        'totale ${watch.elapsedMilliseconds} ms)\n',
      );
      expect(brain.history.last.role, TurnRole.aura);
      expect(answer, isNot(contains('<think>')));
      expect(llm.lastError, isNull, reason: '${llm.lastError}');
      expect(answer.length, greaterThan(2));
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
