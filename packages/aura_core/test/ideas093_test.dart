import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  slotTests();
  planTests();
  groupTests();
  findFileTests();
  cookingTests();
  familyTests();
  mistakeTests();
  final now = DateTime(2026, 12, 16, 10);

  test('deadlines are found near a deadline word only', () {
    final a = DeadlineFinder.find(
      'Bolletta luce dicembre',
      'Gentile cliente, la bolletta è da pagare entro il 15/01/2027. Grazie.',
      now,
    );
    expect(a.single.due, DateTime(2027, 1, 15));
    expect(a.single.what, 'Bolletta luce dicembre');
    final b = DeadlineFinder.find(
      'Il tuo abbonamento',
      'Il tuo abbonamento scade il 3 febbraio.',
      now,
    );
    expect(b.single.due, DateTime(2027, 2, 3));
    // A date with no deadline word: nothing.
    expect(DeadlineFinder.find('Cena', 'Ci vediamo il 20/12', now), isEmpty);
    // Already past: nothing.
    expect(
      DeadlineFinder.find('Vecchia', 'scadenza 01/12/2026', now),
      isEmpty,
    );
  });

  test('a deadline email becomes one reminder the day before', () async {
    final store = InMemoryStore();
    final reminders = Reminders(store, clock: FixedClock(now));
    final f = DeadlineFinder(store, reminders, now: () => now);
    final say = await f.fromEmail(
      'Enel',
      'Bolletta',
      'Pagamento entro il 20/12/2026',
    );
    expect(say, contains('20/12'));
    expect(
      await f.fromEmail('Enel', 'Bolletta', 'Pagamento entro il 20/12/2026'),
      isNull,
    );
    final due = (await store.all()).keys.where(
      (k) => k.startsWith(Reminders.prefix),
    );
    expect(due, hasLength(1));
  });
}

void slotTests() {
  test('free slots skip meetings and weekends', () {
    final mon = DateTime(2026, 12, 14, 8); // Monday
    final busy = [
      (DateTime(2026, 12, 14, 9), DateTime(2026, 12, 14, 12)),
      (DateTime(2026, 12, 14, 13), DateTime(2026, 12, 14, 19)),
    ];
    final s = FreeSlots.find(busy, from: mon, days: 7, minutes: 60, max: 3);
    expect(s.first, (DateTime(2026, 12, 14, 12), DateTime(2026, 12, 14, 13)));
    expect(s[1].$1, DateTime(2026, 12, 15, 9));
    expect(FreeSlots.spoken(s.first), 'lunedì 14 dalle 12:00 alle 13:00');
    final sat = FreeSlots.find(const [], from: DateTime(2026, 12, 19, 8),
        days: 2);
    expect(sat, isEmpty);
  });
}

void planTests() {
  test('day planner gathers agenda, reminders and free time', () async {
    final store = InMemoryStore();
    final llm = FakeLlm(delay: Duration.zero);
    final brain = AuraBrain(
      llm: llm,
      tts: RecordingTts(),
      memory: store,
      clock: FixedClock(DateTime(2026, 12, 16, 8)),
    );
    await brain.init();
    brain.busyIn = (from, to) async => [
      (DateTime(2026, 12, 16, 10), DateTime(2026, 12, 16, 11), 'Dentista'),
    ];
    await brain.reminders!.add(DateTime(2026, 12, 16, 15), 'chiamare Anna');
    final tools = {for (final t in brain.availableTools) t.name: t};
    final plan = await tools['pianifica_giornata']!.run({'giorno': 'oggi'});
    expect(plan, contains('10:00-11:00 Dentista'));
    expect(plan, contains('15:00 chiamare Anna'));
    final gap = await tools['trova_buco']!.run({'minuti': 90, 'giorni': 1});
    expect(gap, contains('dalle 11:00'));
  });
}

void groupTests() {
  test('group chats are kept two days and summarized on request', () async {
    final store = InMemoryStore();
    var now = DateTime(2026, 12, 16, 10);
    final g = GroupDigest(store, now: () => now);
    expect(await g.add('WhatsApp', 'Marco', 'ci sei stasera?'), isFalse);
    expect(await g.add('WhatsApp', 'Calcetto', 'Luca: giovedì alle 21'), isTrue);
    await g.add('WhatsApp', 'Calcetto', 'Luca: giovedì alle 21');
    await g.add('WhatsApp', 'Calcetto', 'Anna: porto io il pallone');
    final text = await g.tools.single.run({'gruppo': 'calcetto'});
    expect(text, contains('Luca: giovedì alle 21'));
    expect('Luca:'.allMatches(text).length, 1);
    expect(text, contains('Riassumi'));
    now = now.add(const Duration(days: 3));
    expect(await g.messages(''), isEmpty);
  });
}

void findFileTests() {
  test('files are found by what they say', () async {
    final idx = DocIndex()
      ..addDocument('/doc/preventivo-rossi.txt', 'Preventivo per la cucina '
          'della signora Rossi: totale 4.500 euro.')
      ..addDocument('/doc/lista.txt', 'Latte, pane, uova.');
    final out = await DocIndex.findTool(() => idx)
        .run({'contenuto': 'preventivo cucina Rossi'});
    expect(out, startsWith('/doc/preventivo-rossi.txt'));
    expect(out, isNot(contains('lista.txt')));
  });
}

void cookingTests() {
  test('cooking: steps on command, timers from the steps', () async {
    final tts = RecordingTts();
    final llm = FakeLlm(delay: Duration.zero, reply: (_) => 'Ecco.');
    final store = InMemoryStore();
    final brain = AuraBrain(llm: llm, tts: tts, memory: store);
    await brain.init();
    brain.estimator.set(brain.state.copyWith(earbudsConnected: true));
    await brain.cooking.tool.run({
      'piatto': 'pasta al pomodoro',
      'ingredienti': ['pasta 320 g', 'passata 400 g'],
      'passi': ['Metti a bollire l\'acqua.', 'Cuoci la pasta per 10 minuti.'],
    });
    llm.lastRequest = null;
    await brain.handleUtterance('avanti');
    expect(tts.spoken.last.$1, contains('Passo 1 di 2'));
    await brain.handleUtterance('Aura, avanti');
    expect(tts.spoken.map((s) => s.$1).join(' '), contains('Timer di 10'));
    expect(
      (await brain.reminders!.pending()).single.text,
      contains('pasta al pomodoro'),
    );
    await brain.handleUtterance('ripeti');
    expect(tts.spoken.map((s) => s.$1).join(' '), contains('Passo 2 di 2'));
    await brain.handleUtterance('ingredienti');
    expect(tts.spoken.map((s) => s.$1).join(' '), contains('passata 400 g'));
    expect(llm.lastRequest, isNull);
    await brain.handleUtterance('avanti');
    expect(brain.cooking.active, isFalse);
  });
}

void familyTests() {
  test('family: each voice keeps its own memories, private stays private',
      () async {
    final store = InMemoryStore();
    final llm = FakeLlm(delay: Duration.zero, reply: (_) => 'Ok.');
    final brain = AuraBrain(llm: llm, tts: RecordingTts(), memory: store);
    await brain.init();
    String? who;
    brain.takeSpeaker = () => who;
    await brain.rememberFact('Ama il sushi');
    who = 'giulia';
    await brain.handleUtterance('ciao, che tempo fa?');
    expect(brain.speaker, 'giulia');
    await brain.rememberFact('Ha la verifica di matematica venerdì');
    await brain.handleUtterance('consigliami come organizzare lo studio');
    final ctx = llm.lastRequest!.system;
    expect(ctx, contains('verifica di matematica'));
    expect(ctx, isNot(contains('sushi')));
    expect(llm.lastRequest!.notes, contains('giulia'));
    final names = llm.lastRequest!.tools.map((t) => t.name).toSet();
    expect(names, isNot(contains('cosa_hai_imparato')));
    who = null;
    await brain.handleUtterance('consigliami una cena');
    expect(brain.speaker, isNull);
    expect(llm.lastRequest!.system, contains('sushi'));
    expect(llm.lastRequest!.system, isNot(contains('matematica')));
  });
}

class _Step implements LlmClient {
  _Step(this.plan);
  final Future<String> Function(LlmRequest r) plan;
  LlmRequest? last;
  @override
  Stream<LlmDelta> stream(LlmRequest r) async* {
    last = r;
    yield LlmDelta(await plan(r));
  }
}

void mistakeTests() {
  test('a tool failing twice becomes a lesson; choices can be explained',
      () async {
    final store = InMemoryStore();
    final tools = <String, AuraTool>{};
    late AuraBrain brain;
    final llm = _Step((r) async {
      for (final t in r.tools) {
        tools[t.name] = t;
      }
      final q = r.turns.last.text;
      if (q.contains('luce')) {
        await tools['casa']!.run({'cosa': 'luce'});
        return 'Non ci riesco.';
      }
      if (q.contains('perché')) {
        return await tools['spiega_scelta']!.run({});
      }
      return 'Ok.';
    });
    brain = AuraBrain(llm: llm, tts: RecordingTts(), memory: store);
    brain.tools.add(FunctionTool(
      name: 'casa',
      description: 'domotica',
      inputSchema: const {'type': 'object'},
      run: (_) async => 'non disponibile: Home Assistant non collegato',
    ));
    await brain.init();
    await brain.handleUtterance('accendi la luce del salotto');
    final why = await (() async {
      await brain.handleUtterance('perché non l\'hai fatto?');
      return llm.last!;
    })();
    expect(why.tools.map((t) => t.name), contains('spiega_scelta'));
    final explained = await tools['spiega_scelta']!.run({});
    expect(explained, contains('accendi la luce'));
    expect(explained, contains('casa('));
    await brain.handleUtterance('accendi la luce della cucina');
    await brain.adapt!.load();
    expect(brain.adapt!.describe(), contains('casa'));
  });

  test('several actions in one sentence: do them all, in order', () async {
    final llm = FakeLlm(delay: Duration.zero, reply: (_) => 'Ok.');
    final brain = AuraBrain(llm: llm, tts: RecordingTts());
    await brain.init();
    await brain.handleUtterance(
        'metti un timer di dieci minuti e poi aggiungi il latte alla spesa');
    expect(llm.lastRequest!.notes, contains('più azioni'));
  });
}
