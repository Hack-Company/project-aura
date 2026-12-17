import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('clipboard: pins stay, remove, off clears', () async {
    final c = ClipboardHistory(InMemoryStore(), copy: (_) async {}, max: 2);
    await c.add('uno');
    await c.pin('uno');
    await c.add('due');
    await c.add('tre');
    expect(await c.items(), ['tre', 'due']);
    expect(await c.pinned(), ['uno']);
    await c.remove('uno');
    expect(await c.pinned(), isEmpty);
    await c.setEnabled(false);
    expect(await c.items(), isEmpty);
    await c.add('quattro');
    expect(await c.items(), isEmpty);
    await c.setEnabled(true);
    await c.add('cinque');
    expect(await c.items(), ['cinque']);
  });
}
