import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

class _Gate implements IdleGate {
  bool open = true;
  @override
  Future<bool> free() async => open;
}

class _Job implements ImprovementJob {
  _Job(this.id, {this.slow = false});
  @override
  final String id;
  final bool slow;
  var runs = 0;
  @override
  Duration get every => const Duration(hours: 1);
  @override
  Future<Map<String, int>> run(WorkToken token) async {
    runs++;
    if (slow) {
      while (!token.stopped) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return const {};
    }
    return {'Fatto': 1};
  }
}

/// Uses the first tool it is given, then answers.
class _ToolLlm implements LlmClient {
  LlmRequest? last;
  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    last = request;
    final t = request.tools.where((t) => t.name == 'meteo').firstOrNull;
    if (t != null) await t.run(const {});
    yield const LlmDelta('Domani piove. ');
    yield const LlmDelta('', done: true);
  }
}

class _Probe implements TuningProbe {
  final applied = <String>[];
  @override
  Future<List<String>> variants() async => ['a', 'b'];
  @override
  Future<(String?, int)> probe(String variant, String question) async =>
      (variant == 'b' ? 'meteo' : 'agenda', 100);
  @override
  Future<void> apply(String variant) async => applied.add(variant);
}

Exchange _ex(
  DateTime at,
  String q, {
  List<String> tools = const [],
  String a = 'ok',
  String s = 'local',
  String? v,
}) => Exchange(
  at: at,
  question: q,
  answer: a,
  tools: tools,
  source: s,
  verdict: v,
);

void main() {
  final t0 = DateTime(2026, 12, 13, 10);

  test('route learner: similar phrases pick the learned action', () {
    final r = RouteLearner()
      ..learn('che tempo fa domani', 'meteo')
      ..learn('piove a milano?', 'meteo')
      ..learn('cosa ho in agenda oggi', 'agenda')
      ..learn('che impegni ho domani', 'agenda');
    expect(r.predict('che tempo fa oggi')!.$1, 'meteo');
    expect(r.predict('impegni di oggi?')!.$1, 'agenda');
    expect(r.predict('xyz qwerty'), isNull);
    final back = RouteLearner.fromJson(r.toJson());
    expect(back.size, 4);
    // A near copy is not learned twice.
    expect(r.learn('che tempo fa domani?', 'meteo'), isFalse);
  });

  test(
    'review: corrections and repeats are bad, the rest teaches routes',
    () async {
      final store = InMemoryStore();
      final log = ExperienceLog(store);
      await log.add(_ex(t0, 'che tempo fa domani', tools: ['meteo']));
      await log.add(
        _ex(
          t0.add(const Duration(minutes: 3)),
          'apri la calcolatrice',
          tools: ['apri_app'],
        ),
      );
      await log.add(
        _ex(
          t0.add(const Duration(minutes: 3, seconds: 20)),
          'no, ho detto il calendario',
        ),
      );
      await log.add(
        _ex(
          t0.add(const Duration(minutes: 30)),
          'quanto fa 3 per 4',
          a: 'Fa 12.',
        ),
      );
      final job = ReviewJob(
        log,
        store,
        clock: FixedClock(t0.add(const Duration(hours: 1))),
      );
      final got = await job.run(WorkToken());
      expect(got['Risposte riviste'], 4);
      final all = await log.all();
      expect(all[0].verdict, 'good');
      expect(all[1].verdict, 'bad');
      final routes = RouteLearner.fromJson(
        await store.recall(ReviewJob.routesKey),
      );
      expect(routes.predict('che tempo farà domani')!.$1, 'meteo');
      expect(routes.predict('apri la calcolatrice'), isNull);
      // Nothing new: nothing to do.
      expect(await job.run(WorkToken()), isEmpty);
    },
  );

  test('review asks the local brain when given one', () async {
    final store = InMemoryStore();
    final log = ExperienceLog(store);
    await log.add(_ex(t0, 'chi ha scritto i promessi sposi', a: 'Dante.'));
    final judge = FakeLlm(reply: (_) => 'NO', delay: Duration.zero);
    await ReviewJob(
      log,
      store,
      judge: judge,
      clock: FixedClock(t0.add(const Duration(hours: 1))),
    ).run(WorkToken());
    expect((await log.all()).single.verdict, 'bad');
  });

  test(
    'consolidate merges near-duplicate memories, keeps the newest',
    () async {
      final store = InMemoryStore();
      await store.remember('fact:100-0', 'il cane si chiama Fido');
      await store.remember('fact:200-0', 'il cane si chiama Fido.');
      await store.remember('fact:300-0', 'lavora in banca');
      final got = await ConsolidateJob(store).run(WorkToken());
      expect(got['Ricordi riordinati'], 1);
      final keys = (await store.all()).keys.toSet();
      expect(keys, containsAll(['fact:200-0', 'fact:300-0']));
      expect(keys, isNot(contains('fact:100-0')));
    },
  );

  test('distill keeps good cloud answers as examples', () async {
    final store = InMemoryStore();
    final log = ExperienceLog(store);
    await log.add(
      _ex(
        t0,
        'perché il cielo è blu',
        a: 'Per la diffusione di Rayleigh.',
        s: 'cloud',
        v: 'good',
      ),
    );
    await log.add(_ex(t0, 'come stai', a: 'Bene.', s: 'local', v: 'good'));
    final got = await DistillJob(log, store).run(WorkToken());
    expect(got.values.single, 1);
    expect((await DistillJob.load(store)).single.$1, 'perché il cielo è blu');
  });

  test(
    'routine finder proposes actions done together on 3 days, once',
    () async {
      final store = InMemoryStore();
      final log = ExperienceLog(store);
      for (var d = 0; d < 3; d++) {
        final at = t0.add(Duration(days: d));
        await log.add(_ex(at, 'apri outlook', tools: ['apri_app']));
        await log.add(
          _ex(
            at.add(const Duration(minutes: 2)),
            'metti musica',
            tools: ['media'],
          ),
        );
      }
      final said = <String>[];
      final job = RoutineFinderJob(
        log,
        store,
        propose: (t) async => said.add(t),
      );
      expect(await job.run(WorkToken()), {'Routine proposte': 1});
      expect(said.single, contains('apri outlook'));
      expect(await job.run(WorkToken()), isEmpty);
    },
  );

  test('tune keeps the variant that picks the right action', () async {
    final store = InMemoryStore();
    final log = ExperienceLog(store);
    for (var i = 0; i < 5; i++) {
      await log.add(
        _ex(
          t0.add(Duration(minutes: i)),
          'piove $i?',
          tools: ['meteo'],
          v: 'good',
        ),
      );
    }
    final probe = _Probe();
    final got = await TuneJob(log, store, probe).run(WorkToken());
    expect(got['Regolazioni migliorate'], 1);
    expect(probe.applied, ['b']);
    expect(await store.recall(TuneJob.key), 'b');
  });

  test(
    'improver: only when free, switchable, stops when the user is back',
    () async {
      final store = InMemoryStore();
      final gate = _Gate()..open = false;
      final job = _Job('x');
      final imp = SelfImprover(
        store: store,
        gate: gate,
        jobs: [job],
        clock: FixedClock(t0),
      );
      expect(await imp.runOnce(), isNull);
      gate.open = true;
      expect(await imp.runOnce(), 'x');
      expect((await imp.stats())['Fatto'], 1);
      // Done within the hour: not again.
      expect(await imp.runOnce(), isNull);
      await imp.setEnabled(false);
      expect(await imp.enabled, isFalse);
      expect(await imp.runOnce(), isNull);

      final slow = _Job('slow', slow: true);
      final imp2 = SelfImprover(
        store: InMemoryStore(),
        gate: gate,
        jobs: [slow],
        clock: FixedClock(t0),
      );
      final run = imp2.runOnce();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      imp2.interrupt();
      expect(await run.timeout(const Duration(seconds: 2)), 'slow');
    },
  );

  test(
    'brain logs each exchange with its actions and uses what it learned',
    () async {
      final store = InMemoryStore();
      final llm = _ToolLlm();
      final meteo = FunctionTool(
        name: 'meteo',
        description: 'previsioni del tempo',
        inputSchema: const {'type': 'object'},
        run: (_) async => 'pioggia',
      );
      final brain =
          AuraBrain(
              llm: llm,
              tts: RecordingTts(),
              memory: store,
              tools: [meteo],
            )
            ..experience = ExperienceLog(store)
            ..answerSource = () => 'cloud';
      await brain.init();
      await brain.handleUtterance('che tempo fa domani a Roma');
      final ex = (await ExperienceLog(store).all()).single;
      expect(ex.tools, ['meteo']);
      expect(ex.source, 'cloud');
      expect(ex.answer, contains('piove'));

      await store.remember(
        ReviewJob.routesKey,
        (RouteLearner()..learn('che tempo fa domani', 'meteo')).toJson(),
      );
      final brain2 = AuraBrain(
        llm: llm,
        tts: RecordingTts(),
        memory: store,
        tools: [meteo],
      );
      await brain2.init();
      await brain2.handleUtterance('che tempo fa domani?');
      expect(llm.last!.preferredTools, ['meteo']);
    },
  );
}
