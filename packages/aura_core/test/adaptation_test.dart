import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  hoursTests();
  test('style is learned from what the user says', () async {
    final a = Adaptation(InMemoryStore());
    await a.observe('troppo lunga, sii più breve');
    expect(a.style.length, -1);
    await a.observe('dammi del lei per favore');
    await a.observe('niente battute oggi');
    await a.observe('chiamami ale');
    final n = a.notesFor('che tempo fa');
    expect(n, contains('brevi'));
    expect(n, contains('lei'));
    expect(n, contains('niente battute'));
    expect(n, contains('Ale'));
    expect(a.style.maxSentences, 3);
  });

  test('being cut off three times makes her shorter by herself', () async {
    final a = Adaptation(InMemoryStore());
    for (var i = 0; i < 3; i++) {
      await a.observe('aspetta', cutOff: true);
    }
    expect(a.style.length, lessThan(0));
  });

  test('corrections become lessons for similar questions only', () async {
    final a = Adaptation(InMemoryStore());
    final got = await a.observe(
      'no, intendevo la farmacia di turno',
      prevQuestion: 'trovami una farmacia aperta',
      prevAnswer: 'La farmacia più vicina è in via Roma.',
    );
    expect(got.single.kind, 'correction');
    expect(a.notesFor('cerca una farmacia aperta adesso'), contains('turno'));
    expect(a.notesFor('che ore sono a Tokyo'), isNot(contains('turno')));
  });

  test('rules apply always, repeat makes them stronger, praise too', () async {
    final store = InMemoryStore();
    final a = Adaptation(store);
    await a.observe("d'ora in poi dimmi la temperatura in gradi");
    await a.observe("d'ora in poi dimmi la temperatura in gradi");
    expect(a.lessons, hasLength(1));
    expect(a.lessons.single.weight, greaterThan(2));
    expect(a.notesFor('qualsiasi cosa'), contains('regola imparata'));
    // Saved and read back.
    final b = Adaptation(store);
    await b.load();
    expect(b.lessons.single.rule, contains('temperatura'));
    final praise = await b.observe('perfetto, grazie', prevQuestion: 'meteo');
    expect(praise.single.kind, 'praise');
  });

  test('unused lessons fade and disappear', () async {
    var now = DateTime(2026, 1, 1);
    final a = Adaptation(InMemoryStore(), now: () => now);
    await a.learnLesson('come sta il traffico', 'cita sempre la strada');
    now = now.add(const Duration(days: 60));
    await a.decay();
    expect(a.lessons, isEmpty);
  });

  test('the brain uses what it learned in the next request', () async {
    final llm = FakeLlm(reply: (_) => 'Va bene. Domani sole. Massime 12.');
    final brain = AuraBrain(
      llm: llm,
      tts: RecordingTts(),
      memory: InMemoryStore(),
    );
    await brain.init();
    brain.estimator.set(brain.state.copyWith(earbudsConnected: true));
    await brain.handleUtterance('sii più breve, parli troppo');
    expect(llm.lastRequest!.notes, contains('hai appena imparato'));
    await brain.handleUtterance('raccontami il tempo di domani');
    expect(llm.lastRequest!.notes, contains('brevi'));
    final names = llm.lastRequest!.tools.map((t) => t.name);
    expect(names, contains('cosa_hai_imparato'));
  });
}

void hoursTests() {
  test('briefing hours follow the real day', () async {
    final a = Adaptation(InMemoryStore());
    for (var d = 1; d <= 6; d++) {
      await a.noteActivity(DateTime(2026, 12, d, 9, 40));
      await a.noteActivity(DateTime(2026, 12, d, 13));
      await a.noteActivity(DateTime(2026, 12, d + 1, 0, 30)); // after midnight
    }
    expect(a.morningHour, 9);
    expect(a.eveningHour, 23);
    expect(Adaptation(InMemoryStore()).morningHour, isNull);
  });
}
