import 'dart:io';

import 'package:aura_app/src/features/auto_backup.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('automatic backup: due, sealed, thinned, restored', () async {
    final dir = await Directory.systemTemp.createTemp('aura_bk');
    addTearDown(() => dir.delete(recursive: true));
    String? pw;
    var now = DateTime(2026, 12, 1, 9);
    final store = InMemoryStore();
    await store.remember('fact:1', 'ama il caffè');
    var restored = 0;
    final b = AutoBackup(
      store,
      dir: () async => dir,
      readPassword: () async => pw,
      writePassword: (p) async => pw = p,
      now: () => now,
    )..onRestored = () async => restored++;
    expect(await b.tick(), isFalse, reason: 'no password yet');
    await b.setPassword('segreta1');
    expect(await b.tick(), isTrue);
    expect(await b.tick(), isFalse, reason: 'not due again');
    for (var i = 0; i < 5; i++) {
      now = now.add(const Duration(days: 8));
      await b.runNow();
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
    expect(await b.list(), hasLength(AutoBackup.keep));
    final f = (await b.list()).first;
    expect(await f.readAsString(), isNot(contains('caffè')));
    await store.forget('fact:1');
    expect(await b.restore(f), greaterThan(0));
    expect(await store.recall('fact:1'), 'ama il caffè');
    expect(restored, 1);
    await expectLater(
      b.restore(f, password: 'sbagliata'),
      throwsA(isA<FormatException>()),
    );
  });
}
