import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('bills: reminded before and on the day, paid by name', () async {
    final m = InMemoryStore();
    final r = Reminders(m);
    final now = DateTime(2026, 12, 17, 10);
    final life = LifeKit(m, r, now: () => now);
    final out = await life.addBill('Luce', 84.5, DateTime(2026, 12, 28));
    expect(out, contains('28'));
    final due = (await r.pending()).map((x) => x.at).toList();
    expect(
      due,
      containsAll([DateTime(2026, 12, 25, 9), DateTime(2026, 12, 28, 9)]),
    );
    expect(await life.payBill('luce'), 'fatto: Luce pagata');
    expect((await life.bills()).single.paid, isTrue);
    expect(await life.payBill('gas'), startsWith('non trovo'));
  });

  test('expenses of the month, newest first; one can be removed', () async {
    final m = InMemoryStore();
    var now = DateTime(2026, 12, 3, 9);
    final life = LifeKit(m, Reminders(m), now: () => now);
    await life.addExpense(12, 'pizza', 'cibo');
    now = DateTime(2026, 12, 5, 9);
    await life.addExpense(40, 'benzina', 'auto');
    final l = await life.expenses();
    expect(l.map((e) => e.what), ['benzina', 'pizza']);
    await life.removeExpense(l.first.at);
    expect((await life.expenses()).single.what, 'pizza');
  });
}
