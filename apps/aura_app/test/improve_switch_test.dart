import 'package:aura_app/src/adapters/model_store.dart';
import 'package:aura_app/src/settings_page.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Busy implements IdleGate {
  @override
  Future<bool> free() async => false;
}

void main() {
  testWidgets('self-improvement can be switched off and on', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SettingsSection.openAll = true;
    addTearDown(() => SettingsSection.openAll = false);
    final store = InMemoryStore();
    final imp = SelfImprover(store: store, gate: _Busy(), jobs: const []);
    await store.remember(SelfImprover.statsKey, '{"Risposte riviste":7}');
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          brain: AuraBrain(
            llm: FakeLlm(delay: Duration.zero),
            tts: RecordingTts(),
            memory: store,
          ),
          store: store,
          models: ModelStore(),
          improver: imp,
          idleReason: () => 'stai usando il PC',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final sw = find.byKey(const Key('improve-switch'));
    expect(sw, findsOneWidget);
    expect(find.textContaining('Ora in pausa: stai usando il PC'), findsOne);
    expect(find.textContaining('Risposte riviste: 7'), findsOne);
    await Scrollable.ensureVisible(tester.element(sw), alignment: 0.5);
    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(await imp.enabled, isFalse);
    expect(find.textContaining('Spento'), findsOne);
    await Scrollable.ensureVisible(tester.element(sw), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(await imp.enabled, isTrue);
  });
}
