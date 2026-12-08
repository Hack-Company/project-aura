import 'package:aura_app/main.dart';
import 'package:aura_app/src/services.dart';
import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('typed question gets a local answer', (tester) async {
    final services =
        AuraServices.create(llm: FakeLlm(delay: Duration.zero));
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
        llm: FakeLlm(delay: Duration.zero), stt: ScriptedStt(['che ore sono']));
    await tester.pumpWidget(AuraApp(services: services));
    await tester.tap(find.byKey(const Key('mic')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.textContaining('Sono le'), findsOneWidget);
  });
}
