import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

class _Llm implements LlmClient {
  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    if (request.system.contains('modulo memoria')) {
      final said = request.turns.single.text;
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
    final facts = (await memory.all()).values.toList();
    expect(
      facts,
      containsAll(['Si chiama Marco', 'Sua sorella si chiama Giulia']),
    );

    // Nothing new: nothing saved, nothing repeated.
    await brain.handleUtterance('Che tempo fa?');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect((await memory.all()).length, 2);
  });
}
