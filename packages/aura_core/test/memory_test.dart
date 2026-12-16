import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  late RecordingTts tts;
  late FakeLlm llm;
  late InMemoryStore store;
  late AuraBrain brain;
  setUp(() async {
    tts = RecordingTts();
    llm = FakeLlm(delay: Duration.zero);
    store = InMemoryStore();
    brain = AuraBrain(llm: llm, tts: tts, memory: store, clock: FixedClock(DateTime(2026, 12, 8)));
    brain.estimator.set(const UserState(earbudsConnected: true));
    await brain.init();
  });

  test('remembers locally, recalls, and uses facts (redacted) in the cloud', () async {
    await brain.handleUtterance('Ricordati che sono allergico alle noci');
    expect(llm.lastRequest, isNull);
    expect(tts.spoken.last.$1, 'Fatto, me lo ricordo.');
    expect(
      (await store.all()).entries
          .where((e) => e.key.startsWith(AuraBrain.factPrefix))
          .single
          .value,
      'sono allergico alle noci',
    );

    await brain.handleUtterance('cosa sai di me?');
    expect(tts.spoken.last.$1, 'Ricordo che: sono allergico alle noci.');

    await brain.handleUtterance('ricorda che la mia email è x@y.it');
    await brain.handleUtterance('consigliami una ricetta');
    final system = llm.lastRequest!.system;
    expect(system, contains('allergico alle noci'));
    expect(system, contains('[email]'));
    expect(system, isNot(contains('x@y.it')));
  });

  test('"dimentica tutto" wipes memory', () async {
    await brain.handleUtterance('ricorda che preferisco il tè');
    await brain.handleUtterance('dimentica tutto');
    expect(await store.all(), isEmpty);
    await brain.handleUtterance('cosa ricordi di me');
    expect(tts.spoken.last.$1, startsWith('Di te so solo'));
  });
}
