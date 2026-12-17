import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('add, pin, search without accents, remove, tool', () async {
    var t = DateTime(2026, 12, 17, 9);
    final n = QuickNotes(
      InMemoryStore(),
      now: () => t = t.add(const Duration(minutes: 1)),
    );
    await n.add('Chiamare la banca per il mutuo');
    final b = (await n.add('Comprare il regalo a Giulia'))!;
    await n.add('   ');
    expect(
      (await n.all()).map((x) => x.text).first,
      'Comprare il regalo a Giulia',
    );
    final first = (await n.all()).last;
    await n.update(first.id, pinned: true);
    expect((await n.all()).first.text, contains('mutuo'));
    expect((await n.search('MUTUO banca')).length, 1);
    expect(await n.search('città'), isEmpty);
    await n.remove(b.id);
    expect(await n.all(), hasLength(1));
    final tool = n.tools.single as FunctionTool;
    expect(
      await tool.run({'azione': 'aggiungi', 'testo': 'Città di Lucca'}),
      'annotato',
    );
    expect(
      await tool.run({'azione': 'cerca', 'testo': 'citta'}),
      contains('Lucca'),
    );
  });
}
