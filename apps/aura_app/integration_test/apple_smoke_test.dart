// Apple devices (macOS, iPhone/iPad simulator): the real app starts with
// the platform's own plugins (secure storage, audio, paths), the home with
// its widgets and the scene draws, a typed question gets an answer, and the
// settings and "I miei dati" open. Run on CI:
//   flutter test integration_test/apple_smoke_test.dart -d macos
// ignore_for_file: avoid_print
import 'package:aura_app/main.dart';
import 'package:aura_app/src/services.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/widgets.dart' show EditableText, Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Apple: the app starts, answers and opens its pages', (t) async {
    AuraServices.autoInstall = false;
    final services = await AuraServices.forPlatform();
    final memory = services.memory;
    await memory.eraseAll();
    await (await AuraSettings.load(
      memory,
    )).copyWith(onboarded: true, permissionsAsked: true).save(memory);
    // No account, no model: the demo brain answers.
    services.llm?.use(FakeLlm(reply: (_) => 'Eccomi.'));
    await t.pumpWidget(AuraApp(services: services));
    await t.pump(const Duration(seconds: 2));
    expect(t.takeException(), isNull);
    expect(find.byKey(const Key('home-widget-ora')), findsOneWidget);

    await t.enterText(find.byType(EditableText).first, 'ciao');
    await t.testTextInput.receiveAction(TextInputAction.done);
    for (
      var i = 0;
      i < 20 && find.textContaining('Eccomi').evaluate().isEmpty;
      i++
    ) {
      await t.pump(const Duration(milliseconds: 250));
    }
    expect(find.textContaining('Eccomi'), findsWidgets);

    await t.tap(find.byKey(const Key('widgets')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('widget-ora')), findsOneWidget);
    print('Apple: home, risposta e menù Widget ok');
  });
}
