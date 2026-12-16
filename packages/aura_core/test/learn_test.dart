import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

class _Llm implements LlmClient {
  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    final last = request.turns.last.text;
    if (last.contains('modulo memoria')) {
      // Same start as an answer, tools described but not to be used.
      expect(request.toolsDisabled, isTrue);
      final said = last.substring(last.indexOf("Frasi dell'utente"));
      yield LlmDelta(
        said.contains('Giulia')
            ? '- Si chiama Marco\n- Sua sorella si chiama Giulia\n'
            : 'NIENTE',
      );
    } else {
      yield const LlmDelta('Piacere, Marco.');
    }
    yield const LlmDelta('', done: true);
  }
}

void main() {
  test('the on-device brain learns facts without "ricordami"', () async {
    final memory = InMemoryStore();
    final brain = AuraBrain(llm: _Llm(), tts: RecordingTts(), memory: memory)
      ..autoLearn = true
      ..learnDelay = Duration.zero;
    await brain.init();
    await brain.handleUtterance('Mi chiamo Marco e mia sorella è Giulia');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    Future<Map<String, String>> facts0() async => {
      for (final e in (await memory.all()).entries)
        if (e.key.startsWith(AuraBrain.factPrefix)) e.key: e.value,
    };
    final facts = (await facts0()).values.toList();
    expect(
      facts,
      containsAll(['Si chiama Marco', 'Sua sorella si chiama Giulia']),
    );

    // Nothing new: nothing saved, nothing repeated.
    await brain.handleUtterance('Che tempo fa?');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect((await facts0()).length, 2);
  });
}
