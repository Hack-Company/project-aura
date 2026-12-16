import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

class _Clock implements Clock {
  DateTime t = DateTime(2026, 12, 12, 9);
  @override
  DateTime now() => t;
}

void main() {
  test('a timer set by the model is said by Aura when it is due', () async {
    final clock = _Clock();
    final tts = RecordingTts();
    final brain = AuraBrain(
      llm: FakeLlm(delay: Duration.zero),
      tts: tts,
      memory: InMemoryStore(),
      clock: clock,
    );
    brain.estimator.set(const UserState(earbudsConnected: true));
    final timer = brain.reminders!.tools.firstWhere((t) => t.name == 'timer');
    expect(
      await timer.run({'secondi': 300, 'etichetta': 'della pasta'}),
      startsWith('fatto: timer'),
    );
    await brain.tick();
    expect(tts.spoken, isEmpty);
    clock.t = clock.t.add(const Duration(minutes: 5));
    await brain.tick();
    expect(tts.spoken.single.$1, 'Il timer della pasta è finito.');
    await brain.tick();
    expect(tts.spoken, hasLength(1), reason: 'said once');
  });

  test('reminders at a time, listed and validated', () async {
    final clock = _Clock();
    final r = Reminders(InMemoryStore(), clock: clock);
    final tool = r.tools.firstWhere((t) => t.name == 'promemoria');
    expect(
      await tool.run({'quando': '2026-12-12T08:00', 'testo': 'x'}),
      'quel momento è già passato',
    );
    expect(
      await tool.run({'quando': '2026-12-12T18:30', 'testo': 'chiama Marco'}),
      'promemoria salvato',
    );
    final list = r.tools.firstWhere((t) => t.name == 'elenca_promemoria');
    expect(await list.run({}), '2026-12-12T18:30 chiama Marco');
  });

  test('the model can save what it learns about the user', () async {
    final brain = AuraBrain(
      llm: FakeLlm(delay: Duration.zero),
      tts: RecordingTts(),
      memory: InMemoryStore(),
    );
    await brain.rememberFact('Sua sorella si chiama Giulia');
    await brain.rememberFact('sua sorella si chiama giulia');
    final all = await brain.memory!.all();
    expect(all.keys.where((k) => k.startsWith(AuraBrain.factPrefix)), hasLength(1));
  });

  test('morning summary once a day, on her own initiative', () async {
    final clock = _Clock()..t = DateTime(2026, 12, 12, 8, 1);
    final tts = RecordingTts();
    final brain = AuraBrain(
      llm: FakeLlm(reply: (_) => 'Buongiorno, oggi hai la cena.', delay: Duration.zero),
      tts: tts,
      memory: InMemoryStore(),
      clock: clock,
    )..briefings = true;
    brain.estimator.set(const UserState(earbudsConnected: true));
    await brain.tick();
    await brain.tick();
    expect(tts.spoken.map((e) => e.$1), ['Buongiorno, oggi hai la cena.']);
  });
}
