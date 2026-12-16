import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  guestTests();
  weekTests();
  tapTests();
  replyTests();
  exportTests();
  travelTests();
  test('urgent alerts tap the wrist hard, normal ones gently', () async {
    final brain = AuraBrain(llm: FakeLlm(), tts: RecordingTts());
    await brain.init();
    brain.estimator.set(brain.state.copyWith(earbudsConnected: true));
    final outs = <AuraOutput>[];
    final sub = brain.outputs.listen(outs.add);
    await brain.onSignal(
      ContextSignal(
        kind: SignalKind.message,
        at: DateTime.now(),
        summary: 'Mamma: chiamami subito',
        urgency: 0.95,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(outs.where((o) => o.urgent), isNotEmpty);
    final msg = WatchMessage.say(outs.firstWhere((o) => o.urgent));
    expect(msg.data['urgent'], isTrue);
    expect(
      WatchMessage.say(const AuraOutput('ciao', OutputChannel.silent)).data,
      isNot(contains('urgent')),
    );
    await sub.cancel();
  });
}

class _Spy implements AuraTool {
  _Spy(this.name);
  @override
  final String name;
  @override
  String get description => name;
  @override
  Map<String, Object?> get inputSchema => const {'type': 'object'};
  @override
  Future<String> run(Map<String, Object?> input) async => 'ok';
}

void guestTests() {
  test('guest mode hides personal tools and context, holds alerts', () async {
    final llm = FakeLlm();
    final brain = AuraBrain(
      llm: llm,
      tts: RecordingTts(),
      memory: InMemoryStore(),
      tools: [_Spy('leggi_email'), _Spy('meteo')],
    );
    await brain.init();
    brain.estimator.set(brain.state.copyWith(earbudsConnected: true));
    brain.setGuestMode(true);
    expect(brain.guestMode, isTrue);
    await brain.handleUtterance('che tempo fa?');
    final names = llm.lastRequest!.tools.map((t) => t.name).toSet();
    expect(names, containsAll(['meteo', 'modalita_ospite']));
    expect(names, isNot(contains('leggi_email')));
    expect(names, isNot(contains('lista_aggiungi')));
    expect(llm.lastRequest!.notes, contains('ospite'));
    final d = await brain.onSignal(
      ContextSignal(
        kind: SignalKind.email,
        at: DateTime.now(),
        summary: 'Email dalla banca',
        urgency: 0.6,
      ),
    );
    expect(d.action, InterventionAction.hold);
    brain.setGuestMode(false);
    await brain.tick();
    expect(brain.held, isEmpty);
  });
}

void weekTests() {
  test('Sunday evening brings the weekly summary, with real data', () async {
    final llm = FakeLlm(reply: (_) => 'Bella settimana.');
    // 2026-12-20 is a Sunday.
    final clock = FixedClock(DateTime(2026, 12, 20, 21, 5));
    final brain = AuraBrain(
      llm: llm,
      tts: RecordingTts(),
      memory: InMemoryStore(),
      clock: clock,
    );
    await brain.init();
    brain.estimator.set(brain.state.copyWith(earbudsConnected: true));
    brain.briefings = true;
    await brain.diary!.write('giornata lunga ma ho chiuso il progetto');
    await brain.life!.addExpense(42, 'cena', 'ristoranti');
    await brain.tick();
    final asked = llm.lastRequest!.turns.map((t) => t.text).join(' ');
    expect(asked, contains('domenica sera'));
    expect(asked, contains('chiuso il progetto'));
    expect(asked, contains('ristoranti'));
  });
}

void tapTests() {
  test('double tap: quiet while talking, repeats when idle', () async {
    final tts = RecordingTts();
    final brain = AuraBrain(
      llm: FakeLlm(reply: (_) => 'Sono le dieci. Piove.'),
      tts: tts,
    );
    await brain.init();
    brain.estimator.set(brain.state.copyWith(earbudsConnected: true));
    await brain.handleUtterance('raccontami qualcosa sul tempo di domani');
    final before = tts.spoken.length;
    await brain.silenceOrRepeat();
    final again = tts.spoken.skip(before).map((s) => s.$1).join(' ');
    expect(again, contains('Sono le dieci.'));
    expect(again, contains('Piove.'));
    expect(brain.phase, AuraPhase.idle);
  });
}

void replyTests() {
  test('Aura suggests a short reply in the user\'s name', () async {
    final llm = FakeLlm(reply: (_) => '"Arrivo tra poco!"\nSpero vada bene.');
    final brain = AuraBrain(llm: llm, tts: RecordingTts());
    await brain.init();
    final s = await brain.suggestReply('Marco', 'dove sei?');
    expect(s, 'Arrivo tra poco!');
    expect(llm.lastRequest!.toolsDisabled, isTrue);
    expect(llm.lastRequest!.turns.last.text, contains('Marco'));
  });

  test('reply clean-up and watch message', () {
    expect(AuraBrain.cleanReply('Risposta: «Ok, a dopo»'), 'Ok, a dopo');
    expect(AuraBrain.cleanReply('<think>hmm</think>\n\n Ci sono!'), 'Ci sono!');
    expect(AuraBrain.cleanReply('   '), isNull);
    final m = WatchMessage.reply(
      id: 'com.whatsapp|Marco',
      from: 'Marco',
      app: 'WhatsApp',
      text: 'dove sei?',
      suggestion: 'Arrivo!',
    );
    expect(m.path, WatchPaths.reply);
    expect(WatchMessage.decode(m.path, m.json)!.data['suggestion'], 'Arrivo!');
  });
}

void exportTests() {
  test('GDPR export groups everything in one readable file', () {
    final out = DataExport.build(
      {
        'fact:nome': 'Luca',
        'adapt:style': '{"length":-1}',
        'setting:vision': 'true',
        'qualcosa': 'x',
      },
      version: '0.9.3',
      at: DateTime(2026, 12, 16),
    );
    expect(out, contains('"Cosa so di te"'));
    expect(out, contains('"length": -1'));
    expect(out, contains('"Altro"'));
    expect(out, contains('"voci": 4'));
    expect(DataExport.fileName(DateTime(2026, 1, 5)),
        'aura-i-miei-dati-2026-01-05.json');
  });
}

void travelTests() {
  test('travel mode: abroad, local time and currency, back home', () async {
    final store = InMemoryStore();
    var now = DateTime(2026, 12, 20, 15, 0);
    final t = TravelKit(store, now: () => now)
      ..rate = (from, to) async => from == 'GBP' && to == 'EUR' ? 1.2 : null;
    expect(await t.update('Europe/Rome', const Duration(hours: 1)), isNull);
    expect(t.abroad, isFalse);
    // Paris: same country group? No, but same time and currency.
    final paris = await t.update('Europe/Paris', const Duration(hours: 1));
    expect(paris, contains('Francia'));
    expect(paris, isNot(contains('si paga')));
    now = DateTime(2026, 12, 21, 14, 0);
    final london = await t.update('Europe/London', Duration.zero);
    expect(london, contains('Regno Unito'));
    expect(london, contains('un\'ora indietro'));
    expect(london, contains('GBP'));
    expect(t.notes(), contains('a casa sono le 15:00'));
    expect(t.notes(), contains('inglese'));
    final conv = await t.tools.first.run({'importo': 10});
    expect(conv, '10 GBP = 12 EUR (cambio BCE di oggi)');
    // Same country again: nothing new to say.
    expect(await t.update('Europe/London', Duration.zero), isNull);
    expect(await t.update('Europe/Rome', const Duration(hours: 1)),
        contains('casa'));
    expect(t.notes(), isEmpty);
  });
}
