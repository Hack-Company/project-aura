import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('backup: round trip with the right password only', () async {
    final a = InMemoryStore();
    await a.remember('fact:1', 'si chiama Marco');
    final file = await MemoryBackup.export(a, 'segreta');
    expect(file, isNot(contains('Marco')));
    final b = InMemoryStore();
    expect(
      () => MemoryBackup.restore(b, file, 'sbagliata'),
      throwsFormatException,
    );
    expect(await MemoryBackup.restore(b, file, 'segreta'), 1);
    expect(await b.recall('fact:1'), 'si chiama Marco');
  });
}
