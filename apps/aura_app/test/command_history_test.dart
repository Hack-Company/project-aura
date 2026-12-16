import 'package:aura_app/src/command_history.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('newest first, no duplicates, no fillers, kept', () async {
    final mem = InMemoryStore();
    final h = CommandHistory(mem);
    await h.add('Che tempo fa?');
    await h.add('Mm-hmm');
    await h.add('Alza il volume');
    await h.add('che tempo fa?');
    expect(h.items.value, ['che tempo fa?', 'Alza il volume']);
    final again = CommandHistory(mem);
    await again.load();
    expect(again.items.value, h.items.value);
    await again.clear();
    expect(await mem.recall(CommandHistory.key), isNull);
  });
}
