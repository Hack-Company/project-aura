import 'package:aura_app/src/adapters/app_lock.dart';
import 'package:aura_app/src/lock_gate.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late InMemoryStore store;
  var answer = false;
  var asked = 0;

  setUp(() {
    store = InMemoryStore();
    answer = false;
    asked = 0;
    AppLock.instance
      ..expire()
      ..prompt = (_) async {
        asked++;
        return answer;
      };
  });

  Widget app() => MaterialApp(
    home: LockGate(memory: store, child: const Text('segreto')),
  );

  testWidgets('without the setting nothing is covered', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lock-screen')), findsNothing);
    expect(asked, 0);
  });

  testWidgets('locked app opens only after unlocking', (tester) async {
    await store.remember(AppLock.appKey, 'true');
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lock-screen')), findsOneWidget);
    answer = true;
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lock-screen')), findsNothing);
  });

  test('memory pages ask only when protected', () async {
    expect(await AppLock.instance.guardMemory(store), isTrue);
    expect(asked, 0);
    await store.remember(AppLock.memoryKey, 'true');
    expect(await AppLock.instance.guardMemory(store), isFalse);
    answer = true;
    expect(await AppLock.instance.guardMemory(store), isTrue);
    // Unlocked a moment ago: no second prompt.
    expect(await AppLock.instance.guardMemory(store), isTrue);
    expect(asked, 2);
  });
}
