// The on-device brain inside the real desktop app (same folder layout,
// sandbox and native libraries as the shipped build), with the real model,
// downloaded by the app itself like a user would:
//   flutter test integration_test/offline_brain_test.dart -d windows
import 'package:aura_app/src/adapters/local_llm.dart';
import 'package:aura_app/src/adapters/model_store.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Aura answers with the on-device brain in the app', (_) async {
    final models = ModelStore();
    if (!await models.isReady(SpeechModel.offlineBrain)) {
      await models.install(SpeechModel.offlineBrain).drain<void>();
    }
    // ignore: avoid_print
    print(
      'Modello: ${await models.path(SpeechModel.offlineBrain, 'model.gguf')}',
    );
    final llm = LocalLlmClient(models);
    final watch = Stopwatch()..start();
    await llm.warmUp();
    // ignore: avoid_print
    print('Caricamento: ${watch.elapsedMilliseconds} ms');
    final brain = AuraBrain(llm: llm, tts: RecordingTts());
    for (final q in ['Ciao Aura, come stai?', 'Quanto fa 17 per 23?']) {
      watch.reset();
      await brain.handleUtterance(q);
      // ignore: avoid_print
      print(
        'D: $q\nR: ${brain.history.last.text}\n'
        '(${watch.elapsedMilliseconds} ms)',
      );
      expect(llm.lastError, isNull, reason: '${llm.lastError}');
    }
    await llm.dispose();
  }, timeout: const Timeout(Duration(minutes: 20)));
}
