import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  group('SentenceChunker', () {
    test('emits sentences as soon as they end', () async {
      final out = await Stream.fromIterable(
              ['Ciao, sono ', 'Aura. Oggi pi', 'ove molto! Prendi', ' l\'ombrello'])
          .transform(const SentenceChunker())
          .toList();
      expect(out, ['Ciao, sono Aura.', 'Oggi piove molto!', 'Prendi l\'ombrello']);
    });
  });

  group('Redactor', () {
    test('removes emails, phones, IBAN, fiscal codes', () {
      const r = Redactor();
      final s = r.redact(
          'Scrivi a mario.rossi@mail.it o chiama +39 333 1234567, IBAN IT60X0542811101000000123456, CF RSSMRA80A01H501U');
      expect(s, isNot(contains('mario.rossi')));
      expect(s, isNot(contains('1234567')));
      expect(s, contains('[iban]'));
      expect(s, contains('[codice fiscale]'));
    });
  });

  group('IntentRouter', () {
    const router = IntentRouter();
    test('local intents never hit the cloud', () {
      expect(router.route('Aura, che ore sono?'), isA<LocalRoute>());
      expect(router.route('parla ad alta voce per favore'), isA<LocalRoute>());
      expect(router.route('che giorno è'), isA<LocalRoute>());
      expect(router.route('che ora è?'), isA<LocalRoute>());
    });
    test('complex asks use the smart tier', () {
      final r = router.route('pianifica la mia settimana') as CloudRoute;
      expect(r.tier, ModelTier.smart);
      final f = router.route('com\'è il tempo a Milano') as CloudRoute;
      expect(f.tier, ModelTier.fast);
    });
  });

  group('InterventionPolicy', () {
    const policy = InterventionPolicy();
    final now = DateTime(2026, 12, 8, 10);
    ContextSignal sig(double u) => ContextSignal(
        kind: SignalKind.calendar, at: now, summary: 'x', urgency: u);

    test('urgent + earbuds = speak', () {
      final d = policy.evaluate(sig(0.9),
          const UserState(earbudsConnected: true), now: now);
      expect(d.action, InterventionAction.speak);
    });
    test('urgent but no earbuds and no speaker permission = silent nudge', () {
      final d = policy.evaluate(sig(0.9), const UserState(), now: now);
      expect(d.action, InterventionAction.nudge);
    });
    test('busy user filters noise', () {
      final d = policy.evaluate(
          sig(0.3),
          const UserState(
              cognitiveLoad: 0.9, inConversation: true, earbudsConnected: true),
          now: now);
      expect(d.action, InterventionAction.drop);
    });
    test('sleep holds everything but emergencies', () {
      final d = policy.evaluate(
          sig(0.95), const UserState(sleeping: true), now: now);
      expect(d.action, InterventionAction.hold);
    });
  });

  group('AuraBrain', () {
    late FakeLlm llm;
    late RecordingTts tts;
    late AuraBrain brain;
    setUp(() {
      llm = FakeLlm(
          reply: (_) => 'Prima frase utile. Seconda frase ironica.',
          delay: Duration.zero);
      tts = RecordingTts();
      brain = AuraBrain(
          llm: llm, tts: tts, clock: FixedClock(DateTime(2026, 12, 8, 9, 5)));
      brain.estimator.set(const UserState(earbudsConnected: true));
    });

    test('answers time locally without calling the cloud', () async {
      await brain.handleUtterance('che ore sono');
      expect(llm.lastRequest, isNull);
      expect(tts.spoken.single.$1, 'Sono le 9:05.');
    });

    test('streams cloud answer sentence by sentence to earbuds', () async {
      await brain.handleUtterance('consigliami un ristorante');
      expect(tts.spoken.map((e) => e.$1),
          ['Prima frase utile.', 'Seconda frase ironica.']);
      expect(tts.spoken.every((e) => e.$2 == OutputChannel.earbuds), isTrue);
    });

    test('the model keeps writing and the voice prepares while Aura speaks',
        () async {
      final slow = _SlowPreparingTts();
      final b = AuraBrain(
          llm: FakeLlm(
              reply: (_) =>
                  'La prima frase è questa. La seconda frase arriva. E poi la terza.',
              delay: const Duration(milliseconds: 5)),
          tts: slow);
      b.estimator.set(const UserState(earbudsConnected: true));
      await b.handleUtterance('raccontami qualcosa');
      expect(slow.spoken, [
        'La prima frase è questa.',
        'La seconda frase arriva.',
        'E poi la terza.'
      ]);
      // Every sentence was prepared before the first one finished playing.
      expect(slow.preparedDuringFirst, 3);
    });

    test('redacts personal data before cloud', () async {
      await brain.handleUtterance('scrivi a anna@example.com che arrivo');
      expect(llm.lastRequest!.turns.last.text, contains('[email]'));
    });

    test('never uses speaker unless asked', () async {
      brain.estimator.set(const UserState());
      await brain.handleUtterance('consigliami un film');
      expect(tts.spoken, isEmpty);
      await brain.handleUtterance('parla ad alta voce');
      expect(tts.spoken.single.$2, OutputChannel.speaker);
    });

    test('high sensitivity signals never reach the cloud', () async {
      await brain.onSignal(ContextSignal(
          kind: SignalKind.heartRate,
          at: DateTime(2026, 12, 8, 9),
          summary: 'Battito 140',
          value: 140,
          sensitivity: Sensitivity.high));
      await brain.handleUtterance('come sto andando?');
      expect(llm.lastRequest!.system, isNot(contains('Battito')));
    });
  });
}

class _SlowPreparingTts implements PreparingTextToSpeech {
  final prepared = <String>[];
  final spoken = <String>[];
  int? preparedDuringFirst;

  @override
  void prepare(String sentence) => prepared.add(sentence);

  @override
  Future<void> speak(String sentence, {required OutputChannel channel}) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    preparedDuringFirst ??= prepared.length;
    spoken.add(sentence);
  }

  @override
  Future<void> stop() async {}
}
