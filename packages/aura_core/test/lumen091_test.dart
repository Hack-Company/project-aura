import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  AuraBrain make(FakeLlm llm, RecordingTts tts, InMemoryStore mem) {
    final b = AuraBrain(
      llm: llm,
      tts: tts,
      memory: mem,
      clock: FixedClock(DateTime(2026, 12, 15, 9)),
    );
    b.estimator.set(const UserState(earbudsConnected: true));
    return b;
  }

  test('router: notes, mood, topics to drop, stop words', () {
    const r = IntentRouter();
    LocalRoute local(String s) => r.route(s) as LocalRoute;
    expect(local('annota comprare il latte').intent, LocalIntent.note);
    expect(local('annota comprare il latte').args['text'], 'comprare il latte');
    expect(local('leggimi le note').intent, LocalIntent.readNotes);
    expect(local('sii più seria').intent, LocalIntent.moreSerious);
    expect(local('sei troppo seria').intent, LocalIntent.moreIronic);
    expect(local('sii più ironica').intent, LocalIntent.moreIronic);
    expect(local('sei troppo ironica').intent, LocalIntent.moreSerious);
    expect(local('dimenticati le sciure').intent, LocalIntent.avoidTopic);
    expect(local('non parlare più delle sciure').args['topic'], 'sciure');
    expect(local('dimentica tutto').intent, LocalIntent.forgetEverything);
    expect(local('smettila').intent, LocalIntent.stop);
  });

  test('a dropped topic is forgotten and never said again', () async {
    final mem = InMemoryStore();
    final llm = FakeLlm(
      reply: (_) => 'Le sciure del bar sono tornate. Il tempo è bello.',
      delay: Duration.zero,
    );
    final tts = RecordingTts();
    final b = make(llm, tts, mem);
    await mem.remember('fact:1', 'ama le sciure del quartiere');
    await mem.remember('fact:2', 'si chiama Marco');
    await mem.remember('chat:log', '["parlami delle sciure","ciao"]');
    await b.init();
    await b.handleUtterance('non parlare più delle sciure');
    expect(await mem.recall('fact:1'), isNull);
    expect(await mem.recall('fact:2'), 'si chiama Marco');
    expect(await mem.recall('chat:log'), '["ciao"]');
    tts.spoken.clear();
    await b.handleUtterance('raccontami qualcosa');
    expect(tts.spoken.map((e) => e.$1), ['Il tempo è bello.']);
    // Not named to the model: naming it makes small models say it.
    expect(llm.lastRequest!.system, isNot(contains('sciur')));
  });

  test('"dimentica la parola sciure" and old broken entries work', () async {
    const r = IntentRouter();
    LocalRoute local(String s) => r.route(s) as LocalRoute;
    for (final q in [
      'dimentica la parola sciure',
      'non dire più la parola "sciure"',
      'non dire mai sciure',
      'smetti di dire sciure',
    ]) {
      final r = local(q);
      expect(r.intent, LocalIntent.avoidTopic, reason: q);
      expect(AuraBrain.topicStem(r.args['topic']!), 'sciur', reason: q);
    }
    expect(AuraBrain.topicStem("l'argomento calcio"), 'calci');
    // A list saved by 0.9.3 with the broken entry is repaired at start.
    final mem = InMemoryStore();
    await mem.remember(AuraBrain.avoidKey, 'parola sciure');
    await mem.remember('fact:1', 'le sciure del bar');
    final tts = RecordingTts();
    final b = make(
      FakeLlm(reply: (_) => 'Ciao sciure. Tutto bene.', delay: Duration.zero),
      tts,
      mem,
    );
    await b.init();
    expect(b.avoidedTopics, ['sciur']);
    expect(await mem.recall('fact:1'), isNull);
    await b.handleUtterance('come va?');
    expect(tts.spoken.map((e) => e.$1), ['Tutto bene.']);
  });

  test('answers stop at the sentence limit', () async {
    final llm = FakeLlm(
      reply: (_) => List.generate(12, (i) => 'Frase numero $i.').join(' '),
      delay: Duration.zero,
    );
    final tts = RecordingTts();
    final b = make(llm, tts, InMemoryStore())..maxSentences = 4;
    await b.handleUtterance('parlami di tutto');
    expect(tts.spoken.length, 4);
  });

  test('quick notes are kept and read back', () async {
    final tts = RecordingTts();
    final b = make(FakeLlm(delay: Duration.zero), tts, InMemoryStore());
    await b.handleUtterance('annota chiamare il dentista');
    await b.handleUtterance('leggimi le note');
    expect(tts.spoken.last.$1, contains('chiamare il dentista'));
  });
}
