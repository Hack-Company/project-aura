import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('pomodoro knows the phase, the block and the time left', () async {
    var now = DateTime(2026, 12, 17, 9);
    final m = InMemoryStore();
    final p = Pomodoro(Reminders(m), now: () => now);
    expect(await p.current(), isNull);
    await p.start(work: 25, rest: 5, rounds: 2);
    now = now.add(const Duration(minutes: 10));
    var c = (await p.current())!;
    expect((c.rest, c.round, c.left.inMinutes), (false, 1, 15));
    now = now.add(const Duration(minutes: 17));
    c = (await p.current())!;
    expect((c.rest, c.round, c.left.inMinutes), (true, 1, 3));
    now = now.add(const Duration(minutes: 40));
    expect(await p.current(), isNull);
    await p.start();
    await p.stop();
    expect(await p.current(), isNull);
  });
}
