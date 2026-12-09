import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

class _Clock implements Clock {
  DateTime t;
  _Clock(this.t);
  @override
  DateTime now() => t;
}

void main() {
  final monday = DateTime(2026, 12, 7, 22, 30);

  test('day words become dates', () {
    expect(absolutize('domani devo scrivere al medico', monday),
        'martedì 8 dicembre devo scrivere al medico');
    expect(mentionedDays('dopodomani dentista', monday),
        {DateTime(2026, 12, 9)});
    expect(mentionedDays('il 3 gennaio cena', monday), {DateTime(2027, 1, 3)});
    expect(withoutDayWords('domani devo scrivere al medico'),
        'devo scrivere al medico');
  });

  test('remembered "domani" answers "cosa devo fare oggi" the next day, '
      'and every answer sees the memory', () async {
    final clock = _Clock(monday);
    String? system;
    String? notes;
    final brain = AuraBrain(
      llm: FakeLlm(delay: Duration.zero, reply: (r) {
        system = r.system;
        notes = r.notes;
        return 'Ok.';
      }),
      tts: RecordingTts(),
      memory: InMemoryStore(),
      clock: clock,
    );
    await brain.init();
    await brain.handleUtterance('ricordami che domani devo scrivere al medico');
    expect(brain.history.last.text, 'Fatto, me lo ricordo.');

    clock.t = DateTime(2026, 12, 8, 7, 5);
    await brain.handleUtterance('cosa devo fare oggi?');
    expect(brain.history.last.text, contains('devo scrivere al medico'));
    await brain.handleUtterance('e domani cosa devo fare?');
    expect(brain.history.last.text, contains('non mi hai chiesto'));

    await brain.handleUtterance('a chi devo scrivere?');
    expect(brain.history.last.text,
        'Mi avevi chiesto di ricordarti: martedì 8 dicembre devo scrivere al medico.');
    await brain.handleUtterance('quali sono i miei programmi per scrivere oggi');
    expect(system, contains('martedì 8 dicembre devo scrivere al medico'));
    expect(system, contains('Oggi è martedì 8 dicembre 2026, ore 07:05'));
    expect(notes, contains('devo scrivere al medico'));
    await brain.handleUtterance('ciao, come stai?');
    expect(notes, isEmpty);
  });
}
