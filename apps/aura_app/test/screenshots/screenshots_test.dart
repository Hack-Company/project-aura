// Renders the main screens at phone, tablet and desktop sizes with real
// fonts. Run on demand:
//   flutter test test/screenshots --update-goldens --run-skipped
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:aura_app/main.dart';
import 'package:aura_app/src/services.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _loadFonts() async {
  // flutter_tester lives in <root>/bin/cache/artifacts/engine/<os>/.
  final root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final dir = '$root/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      final bytes = File('$dir/$f').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await load('Roboto', [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
    'Roboto-Light.ttf',
  ]);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

const _devices = {
  'telefono': (Size(412, 892), 2.0),
  'tablet': (Size(1280, 800), 1.5),
  'pc': (Size(1440, 900), 1.0),
};

String _reply(LlmRequest r) =>
    'Ho controllato: domani a Milano 14 gradi e pioggia dal pomeriggio. '
    "L'ombrello è una scelta di stile, ma te lo consiglio comunque.";

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUpAll(_loadFonts);

  for (final MapEntry(key: name, value: (size, dpr)) in _devices.entries) {
    void sized(WidgetTester t) {
      t.view.physicalSize = size * dpr;
      t.view.devicePixelRatio = dpr;
      addTearDown(t.view.reset);
    }

    testWidgets('$name home', (t) async {
      sized(t);
      final s = AuraServices.create(
          llm: FakeLlm(delay: Duration.zero, reply: _reply),
          stt: ScriptedStt(const []));
      await t.pumpWidget(AuraApp(services: s));
      s.brain.estimator.set(s.brain.state.copyWith(earbudsConnected: true));
      Future<void> say(String text) async {
        await t.enterText(find.byType(TextField), text);
        await t.tap(find.byKey(const Key('send')));
        await _settle(t);
      }

      await say('che ore sono');
      await say('domani mi serve l\'ombrello?');
      await s.brain.onSignal(ContextSignal(
        kind: SignalKind.calendar,
        at: DateTime.now(),
        summary: 'Tra 10 minuti hai la call. Ti conviene partire ora.',
        urgency: 0.85,
        sensitivity: Sensitivity.low,
      ));
      await _settle(t);
      await expectLater(
          find.byType(AuraApp), matchesGoldenFile('out/$name-1-home.png'));
    });

    testWidgets('$name onboarding', (t) async {
      sized(t);
      final s = AuraServices.create(llm: FakeLlm(delay: Duration.zero));
      await t.pumpWidget(AuraApp(services: s, onboarded: false));
      await _settle(t);
      await expectLater(find.byType(AuraApp),
          matchesGoldenFile('out/$name-0-benvenuto.png'));
    });

    testWidgets('$name settings and privacy', (t) async {
      sized(t);
      final s = AuraServices.create(llm: FakeLlm(delay: Duration.zero));
      await s.brain.handleUtterance('ricordati che il parcheggio è al piano -2');
      await t.pumpWidget(AuraApp(services: s));
      await t.tap(find.byKey(const Key('settings')));
      await _settle(t);
      await expectLater(find.byType(AuraApp),
          matchesGoldenFile('out/$name-2-impostazioni.png'));
      await t.pageBack();
      await _settle(t);
      await t.tap(find.byKey(const Key('privacy')));
      await _settle(t);
      await expectLater(
          find.byType(AuraApp), matchesGoldenFile('out/$name-3-miei-dati.png'));
    });
  }
}
