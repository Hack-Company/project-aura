import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('interview coach: question by question, then the summary', () async {
    final llm = FakeLlm(reply: (_) => 'Va bene.', delay: Duration.zero);
    final brain = AuraBrain(
      llm: llm,
      tts: RecordingTts(),
      memory: InMemoryStore(),
    );
    final tool = brain.availableTools.firstWhere(
      (t) => t.name == 'allenamento_colloquio',
    );
    expect(
      await tool.run({'ruolo': 'tecnico IT da Hi-Net', 'domande': 3}),
      contains('3 domande'),
    );
    await brain.handleUtterance('mi chiamo Luca e lavoro con le reti da anni');
    expect(llm.lastRequest!.notes, contains('domanda 1 di 3'));
    await brain.handleUtterance('il mio punto forte è la pazienza');
    expect(llm.lastRequest!.notes, contains('domanda 2 di 3'));
    await brain.handleUtterance('tra cinque anni mi vedo capo progetto');
    expect(llm.lastRequest!.notes, contains('bilancio finale'));
    await brain.handleUtterance('che tempo fa domani?');
    expect(brain.coachFor, isNull);
    expect(llm.lastRequest!.notes, isNot(contains('selezionatore')));
  });
}
