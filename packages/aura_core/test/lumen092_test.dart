import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('after an action the reply is a short confirmation', () async {
    final llm = FakeLlm(
      reply: (r) {
        final timer = r.tools.firstWhere((t) => t.name == 'timer');
        timer.run({'secondi': 720, 'etichetta': 'tempo'});
        return 'Ho avviato il timer per dodici minuti. Spero tu abbia una '
            'scusa. Nota: ho interpretato odd come oddi. Che sono 720 '
            'secondi. Timer impostato.';
      },
      delay: Duration.zero,
    );
    final tts = RecordingTts();
    final mem = InMemoryStore();
    final b = AuraBrain(
      llm: llm,
      tts: tts,
      memory: mem,
      clock: FixedClock(DateTime(2026, 12, 15, 11, 45)),
    );
    b.estimator.set(const UserState(earbudsConnected: true));
    await b.init();
    await b.handleUtterance('aiutami con la cena');
    expect(tts.spoken, hasLength(2));
    final pending = await b.reminders!.pending();
    // A filler label is dropped: the widget shows just "Timer".
    expect(pending.single.text, 'Il timer è finito.');
  });

  test('the timer tool says when it ends', () async {
    final b = AuraBrain(
      llm: FakeLlm(delay: Duration.zero),
      tts: RecordingTts(),
      memory: InMemoryStore(),
      clock: FixedClock(DateTime(2026, 12, 15, 11, 45)),
    );
    final timer = b.reminders!.tools.firstWhere((t) => t.name == 'timer');
    expect(
      await timer.run({'secondi': 720}),
      startsWith('fatto: timer di 12 minuti avviato, scade alle 11:57'),
    );
  });
}
