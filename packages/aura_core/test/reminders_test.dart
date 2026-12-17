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
      startsWith('fatto: promemoria oggi alle 18:30'),
    );
    final list = r.tools.firstWhere((t) => t.name == 'elenca_promemoria');
    expect(await list.run({}), 'oggi alle 18:30 promemoria: chiama Marco');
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
    expect(
      all.keys.where((k) => k.startsWith(AuraBrain.factPrefix)),
      hasLength(1),
    );
  });

  test('morning summary once a day, on her own initiative', () async {
    final clock = _Clock()..t = DateTime(2026, 12, 12, 8, 1);
    final tts = RecordingTts();
    final brain = AuraBrain(
      llm: FakeLlm(
        reply: (_) => 'Buongiorno, oggi hai la cena.',
        delay: Duration.zero,
      ),
      tts: tts,
      memory: InMemoryStore(),
      clock: clock,
    )..briefings = true;
    brain.estimator.set(const UserState(earbudsConnected: true));
    await brain.tick();
    await brain.tick();
    expect(tts.spoken.map((e) => e.$1), ['Buongiorno, oggi hai la cena.']);
  });
  test('"timer alle 7", a note added to, moved, removed, listed', () async {
    final clock = _Clock()..t = DateTime(2026, 12, 17, 6, 36);
    final r = Reminders(InMemoryStore(), clock: clock);
    AuraTool tool(String n) => r.tools.firstWhere((t) => t.name == n);
    expect(
      await tool('timer').run({'alle': '7', 'etichetta': 'Test 001'}),
      contains('scade alle 07:00'),
    );
    expect(
      await tool('promemoria').run({'quando': '07:37', 'testo': 'caffè'}),
      contains('oggi alle 07:37'),
    );
    expect(
      await tool(
        'modifica_promemoria',
      ).run({'cerca': 'caffè', 'aggiungi': 'quello buono'}),
      contains('"caffè. quello buono"'),
    );
    await tool(
      'modifica_promemoria',
    ).run({'cerca': 'caffè', 'quando': '06:00'});
    final list = await tool('elenca_promemoria').run({});
    expect(list, contains('oggi alle 07:00 timer'));
    expect(list, contains('domani alle 06:00 promemoria: caffè. quello buono'));
    expect(
      await tool('cancella_promemoria').run({'cerca': 'CAFFÈ'}),
      startsWith('tolto'),
    );
    expect((await r.pending()).single.timer, isTrue);
  });

  test('asked about reminders: the real list goes to the model', () async {
    final llm = FakeLlm(delay: Duration.zero);
    final brain = AuraBrain(
      llm: llm,
      tts: RecordingTts(),
      memory: InMemoryStore(),
      clock: _Clock(),
    );
    await brain.reminders!.add(DateTime(2026, 12, 12, 10), 'chiamare Anna');
    await brain.handleUtterance('che promemoria ho?');
    expect(
      llm.lastRequest!.notes,
      contains('oggi alle 10:00 promemoria: chiamare Anna'),
    );
    await brain.handleUtterance('fammi il briefing');
    expect(llm.lastRequest!.notes, contains('non inventare mai impegni'));
  });
}
