import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  lifeTests();
  test('after an action the reply is a short confirmation', () async {
    final llm = FakeLlm(
      reply: (r) {
        final timer = r.tools.firstWhere((t) => t.name == 'timer');
        timer.run({'secondi': 720, 'etichetta': 'tempo'});
        return 'Ho avviato il timer per dodici minuti. Spero tu abbia una '
            'scusa. Nota: ho interpretato odd come oddi. Che sono 720 '
            'secondi. Timer impostato.';
      },
      delay: Duration.zero,
    );
    final tts = RecordingTts();
    final mem = InMemoryStore();
    final b = AuraBrain(
      llm: llm,
      tts: tts,
      memory: mem,
      clock: FixedClock(DateTime(2026, 12, 15, 11, 45)),
    );
    b.estimator.set(const UserState(earbudsConnected: true));
    await b.init();
    await b.handleUtterance('aiutami con la cena');
    expect(tts.spoken, hasLength(2));
    final pending = await b.reminders!.pending();
    // A filler label is dropped: the widget shows just "Timer".
    expect(pending.single.text, 'Il timer è finito.');
  });

  test('the timer tool says when it ends', () async {
    final b = AuraBrain(
      llm: FakeLlm(delay: Duration.zero),
      tts: RecordingTts(),
      memory: InMemoryStore(),
      clock: FixedClock(DateTime(2026, 12, 15, 11, 45)),
    );
    final timer = b.reminders!.tools.firstWhere((t) => t.name == 'timer');
    expect(
      await timer.run({'secondi': 720}),
      startsWith('fatto: timer di 12 minuti avviato, scade alle 11:57'),
    );
  });
}

class _End implements LinkChannel {
  _End(this._in, this._out);
  final StreamController<String> _in, _out;
  @override
  Stream<String> get incoming => _in.stream;
  @override
  void send(String frame) => _out.add(frame);
  @override
  Future<void> close() async => _out.close();
}

class _Echo implements LlmClient {
  @override
  Stream<LlmDelta> stream(LlmRequest r) async* {
    yield const LlmDelta('Ecco la risposta.');
  }
}

void lifeTests() {
  final day = DateTime(2026, 12, 15, 10);
  LifeKit kit(InMemoryStore m, [DateTime? at]) =>
      LifeKit(m, Reminders(m), now: () => at ?? day);

  test('shopping list: add, no doubles, remove, empty', () async {
    final k = kit(InMemoryStore());
    await k.addToList('', ['latte', 'pane']);
    await k.addToList('spesa', ['Latte', 'uova']);
    expect(await k.listItems('spesa'), ['latte', 'pane', 'uova']);
    expect(await k.removeFromList('', ['pane']), 'restano: latte, uova');
    expect(await k.removeFromList('', ['tutto']), 'lista spesa vuota');
  });

  test('expenses and subscriptions with a renewal reminder', () async {
    final m = InMemoryStore();
    final k = kit(m);
    await k.addExpense(12.5, 'pizza', 'cibo');
    await k.addExpense(40, 'benzina', 'trasporti');
    final out = await k.addSubscription(
      'Netflix',
      13.99,
      DateTime(2026, 12, 20),
      false,
    );
    expect(out, contains('20/12'));
    final sum = await k.expenseSummary();
    expect(sum, contains('52,50 euro'));
    expect(sum, contains('trasporti'));
    expect(sum, contains('abbonamenti: circa 13,99 euro al mese'));
    final r = await Reminders(m).pending();
    expect(r.single.at, DateTime(2026, 12, 18, 9));
    expect(r.single.text, contains('Netflix'));
    // Scheduling again does not double it.
    await k.scheduleRenewals();
    expect(await Reminders(m).pending(), hasLength(1));
  });

  test('habits and goals: gentle, only when well behind', () async {
    final k = kit(InMemoryStore());
    await k.setGoal('acqua', 8);
    expect(await k.habitsBehind(), contains('acqua'));
    expect(await k.logHabit('acqua', 5), 'fatto: acqua 5 su 8 oggi');
    expect(await k.habitsBehind(), isNull);
    expect(await k.habitsToday(), 'acqua 5 su 8');
  });

  test('reminder tied to a place fires on arrival', () async {
    final m = InMemoryStore();
    var here = (43.90, 12.60);
    final k = kit(m)
      ..findPlace = ((_) async => (43.964, 12.744))
      ..whereAmI = (() async => here);
    await k.addPlaceReminder('casa', 'ritira il pacco', false);
    expect(await k.checkPlaces(), isEmpty); // first look: away
    here = (43.9641, 12.7441);
    expect(await k.checkPlaces(), ['ritira il pacco']);
    expect(await k.checkPlaces(), isEmpty); // said once
  });

  test('on the PC a place is its Wi-Fi network', () async {
    final m = InMemoryStore();
    String? net = 'Ufficio-5G';
    final k = kit(m)..currentWifi = (() async => net);
    expect(
      await k.addPlaceReminder('casa', 'innaffia', false),
      contains('questa rete è casa'),
    );
    net = 'FRITZ!Box casa';
    expect(await k.setWifiPlace('Casa'), contains('FRITZ!Box casa'));
    net = 'Ufficio-5G';
    expect(
      await k.addPlaceReminder('casa', 'innaffia le piante', false),
      contains('FRITZ!Box casa'),
    );
    expect((await k.placeReminders()).single.text, 'innaffia le piante');
    expect(await k.checkPlaces(), isEmpty); // first look: away
    net = 'FRITZ!Box casa';
    expect(await k.checkPlaces(), ['innaffia le piante']);
    expect(await k.placeReminders(), isEmpty);
  });

  test('courier emails become parcel news', () {
    expect(
      LifeKit.parcelNews('BRT', 'Il tuo pacco è in consegna oggi'),
      startsWith('Pacco in consegna oggi'),
    );
    expect(
      LifeKit.parcelNews('Amazon.it', 'Consegnato: cuffie'),
      startsWith('Il pacco è arrivato'),
    );
    expect(LifeKit.parcelNews('Mamma', 'cena stasera'), isNull);
  });

  test('memory search finds what someone said, with the date', () async {
    final m = InMemoryStore();
    final us = DateTime(2026, 12, 8).microsecondsSinceEpoch;
    await m.remember(
      'fact:${'$us'.padLeft(20, '0')}-0',
      'Marco ha detto che il progetto slitta a gennaio',
    );
    await m.remember('diary:2026-12-10', '[18:00] cena con Giulia');
    final k = kit(m);
    final r = await k.searchMemory('cosa mi ha detto Marco?');
    expect(r, contains('08/12'));
    expect(r, contains('gennaio'));
    expect(await k.searchMemory('Giulia'), contains('diario 2026-12-10'));
  });

  test('shared documents: the newer copy wins on both devices', () async {
    final pc = InMemoryStore(), phone = InMemoryStore();
    await kit(pc, DateTime(2026, 12, 15, 9)).addToList('', ['latte']);
    await kit(phone, DateTime(2026, 12, 15, 11)).addToList('', ['pane']);
    final merged = await SharedSync.merge(pc, await SharedSync.mine(phone));
    await SharedSync.merge(phone, merged);
    expect(await kit(pc).listItems('spesa'), ['pane']);
    expect(await kit(phone).listItems('spesa'), ['pane']);
  });

  test('home link: the phone conversation goes on on the PC', () async {
    final a = StreamController<String>(), b = StreamController<String>();
    final phone = _End(a, b), pc = _End(b, a);
    final code = LinkCipher.newCode();
    final pcStore = InMemoryStore();
    await kit(pcStore).addToList('', ['caffè']);
    final got = <(String, String)>[];
    final host = HomeLinkHost(
      brain: () => _Echo(),
      name: 'PC',
      onPhoneTurn: (q, r) => got.add((q, r)),
      recent: () => [Turn(TurnRole.user, 'parlavamo di Roma')],
      syncShared: (p) => SharedSync.merge(pcStore, p),
    );
    unawaited(host.serve(pc, await LinkCipher.fromCode(code)));
    final client = HomeLinkClient(
      connect: () async => phone,
      code: () async => code,
    );
    await client
        .stream(
          LlmRequest(system: '', turns: [Turn(TurnRole.user, 'che tempo fa?')]),
        )
        .drain<void>();
    expect(got, [('che tempo fa?', 'Ecco la risposta.')]);
    expect((await client.recent()).single.text, 'parlavamo di Roma');
    final shared = await client.sync({});
    expect(shared.keys.single, 'shared:list:spesa');
  });

  test('driving: one short sentence, non-urgent things wait', () async {
    final tts = RecordingTts();
    final b = AuraBrain(
      llm: FakeLlm(
        reply: (_) => 'Prima frase. Seconda frase. Terza frase.',
        delay: Duration.zero,
      ),
      tts: tts,
      memory: InMemoryStore(),
      clock: FixedClock(day),
    );
    b.estimator.set(const UserState(earbudsConnected: true));
    final drive = b.life!.tools.firstWhere((t) => t.name == 'modalita_guida');
    await drive.run({'attiva': true});
    expect(b.state.driving, isTrue);
    await b.handleUtterance('raccontami qualcosa');
    expect(tts.spoken, hasLength(1));
    final d = const InterventionPolicy().evaluate(
      ContextSignal(
        kind: SignalKind.email,
        at: day,
        summary: 'x',
        urgency: 0.6,
      ),
      b.state,
      now: day,
    );
    expect(d.action, InterventionAction.hold);
  });

  test('a short night: fewer interruptions', () {
    final e = StateEstimator()
      ..update(
        ContextSignal(
          kind: SignalKind.sleep,
          at: day,
          summary: '',
          data: {'asleep': false, 'sleptHours': 4.5},
        ),
      );
    expect(e.state.energy, lessThan(0.4));
    final tired = const InterventionPolicy().evaluate(
      ContextSignal(
        kind: SignalKind.custom,
        at: day,
        summary: 'x',
        urgency: 0.7,
      ),
      e.state,
      now: day,
    );
    final rested = const InterventionPolicy().evaluate(
      ContextSignal(
        kind: SignalKind.custom,
        at: day,
        summary: 'x',
        urgency: 0.7,
      ),
      const UserState(earbudsConnected: true),
      now: day,
    );
    expect(tired.score, lessThan(rested.score));
  });
}
