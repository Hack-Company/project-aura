import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test(
    '"chi sei" and "cosa sai fare" are answered from what Aura has',
    () async {
      final llm = FakeLlm(reply: (_) => 'inventato');
      final tts = RecordingTts();
      final brain = AuraBrain(
        llm: llm,
        tts: tts,
        tools: [
          FunctionTool(
            name: 'meteo',
            description: '',
            inputSchema: const {'type': 'object', 'properties': {}},
            run: (_) async => '',
          ),
        ],
      );
      await brain.init();
      brain.estimator.set(brain.state.copyWith(earbudsConnected: true));
      await brain.handleUtterance('chi sei?');
      await brain.handleUtterance('cosa sei in grado di fare?');
      await brain.handleUtterance('tu cosa puoi fare e cosa non puoi');
      final said = tts.spoken.map((s) => s.$1).toList();
      expect(said[0], startsWith('Sono Aura'));
      expect(said[1], contains('che tempo fa'));
      expect(said[1], isNot(contains('casa')));
      expect(said[2], contains('se una cosa non la so'));
      expect(llm.lastRequest, isNull);
    },
  );

  test('a question cut off by another is not sent again', () async {
    final llm = FakeLlm(reply: (_) => 'Ok.');
    final brain = AuraBrain(llm: llm, tts: RecordingTts());
    await brain.init();
    // The first answer is interrupted before any word.
    final first = brain.handleUtterance('cerca le ultime news tech');
    await brain.handleUtterance('ciao come va');
    await first;
    final users = llm.lastRequest!.turns
        .where((t) => t.role == TurnRole.user)
        .map((t) => t.text)
        .toList();
    expect(users, ['ciao come va']);
  });

  test('alerts already given stay out of the next answers', () async {
    final llm = FakeLlm(reply: (_) => 'Ok.');
    final brain = AuraBrain(llm: llm, tts: RecordingTts());
    await brain.init();
    await brain.onSignal(
      ContextSignal(
        kind: SignalKind.custom,
        at: DateTime.now(),
        summary: 'Teams è bloccato da qualche minuto.',
        data: const {'alertOnly': true},
        urgency: 0.6,
      ),
    );
    await brain.handleUtterance('come va');
    expect(llm.lastRequest!.system, isNot(contains('Teams')));
  });
}
