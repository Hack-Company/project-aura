import 'package:aura_app/main.dart';
import 'package:aura_app/src/services.dart';
import 'package:aura_app/src/settings_page.dart';
import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('typed question gets a local answer', (tester) async {
    final services = AuraServices.create(llm: FakeLlm(delay: Duration.zero));
    await tester.pumpWidget(AuraApp(services: services));
    await tester.enterText(find.byType(TextField), 'che giorno è');
    await tester.tap(find.byKey(const Key('send')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.textContaining('Oggi è'), findsOneWidget);
  });

  testWidgets('mic button runs the voice loop', (tester) async {
    final services = AuraServices.create(
      llm: FakeLlm(delay: Duration.zero),
      stt: ScriptedStt(['che ore sono']),
    );
    await tester.pumpWidget(AuraApp(services: services));
    await tester.tap(find.byKey(const Key('mic')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.textContaining('Sono le'), findsOneWidget);
    expect(find.text('che ore sono'), findsOneWidget, reason: 'heard text');
  });

  testWidgets('settings: notification categories and build version', (
    tester,
  ) async {
    final services = AuraServices.create(llm: FakeLlm(delay: Duration.zero));
    await tester.pumpWidget(AuraApp(services: services));
    expect(find.byTooltip('Simula un evento'), findsNothing);
    await tester.tap(find.byKey(const Key('settings')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('build-version')),
      200,
    );
    expect(find.text('AuraOS 0.7.1 “Aurora”\nsviluppo'), findsOneWidget);
    await tester.tap(find.byKey(const Key('notify-categories')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notify-battery')));
    await tester.pumpAndSettle();
    final s = await AuraSettings.load(services.memory);
    expect(s.muted, {NotifyCategory.battery});
    expect(services.brain.mutedKinds, contains(SignalKind.battery));
  });

  testWidgets('settings full screen: sections side by side', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final services = AuraServices.create(llm: FakeLlm(delay: Duration.zero));
    await tester.pumpWidget(AuraApp(services: services));
    await tester.tap(find.byKey(const Key('settings')));
    await tester.pumpAndSettle();
    final xs = {
      for (final k in ['section-character', 'section-system'])
        tester.getTopLeft(find.byKey(Key(k))).dx,
    };
    expect(xs.length, 2, reason: 'two columns, not one long list');
    expect(SettingsColumns.columnsFor(1920), 3);
    expect(SettingsColumns.columnsFor(800), 1);
  });

  testWidgets('onboarding walks through and lands on home', (tester) async {
    final services = AuraServices.create(llm: FakeLlm(delay: Duration.zero));
    await tester.pumpWidget(AuraApp(services: services, onboarded: false));
    expect(find.text('Piacere, sono Aura.'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byKey(const Key('onboarding-next')));
      for (var k = 0; k < 5; k++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
    expect(find.text('AURA'), findsOneWidget);
    expect((await AuraSettings.load(services.memory)).onboarded, isTrue);
  });
}
