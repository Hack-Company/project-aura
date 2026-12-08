import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('settings persist and change Aura\'s behaviour', () async {
    final store = InMemoryStore();
    expect((await AuraSettings.load(store)).onboarded, isFalse);
    await const AuraSettings(
      irony: 0.1,
      chattiness: Chattiness.minimal,
      onboarded: true,
    ).save(store);
    final s = await AuraSettings.load(store);
    expect(s.onboarded, isTrue);
    expect(s.chattiness, Chattiness.minimal);

    final brain = AuraBrain(llm: FakeLlm(), tts: RecordingTts());
    s.applyTo(brain);
    expect(brain.persona.ironyLevel, 0.1);
    expect(brain.policy.speakThreshold, 0.75);
    expect(
      brain.persona.systemPrompt(const UserState()),
      contains('cordiale e neutro'),
    );
  });

  test('voice and listening engines persist', () async {
    final store = InMemoryStore();
    final d = await AuraSettings.load(store);
    // On-device models by default: used as soon as they are downloaded.
    expect(d.voice, VoiceEngine.aura);
    expect(d.listen, ListenEngine.offline);
    expect(d.brain, BrainEngine.device);
    await d
        .copyWith(
          voice: VoiceEngine.system,
          listen: ListenEngine.system,
          brain: BrainEngine.cloud,
        )
        .save(store);
    final s = await AuraSettings.load(store);
    expect(s.voice, VoiceEngine.system);
    expect(s.listen, ListenEngine.system);
    expect(s.brain, BrainEngine.cloud);
  });

  test('fallback brain answers when the cloud is unreachable', () async {
    final local = FakeLlm(reply: (_) => 'Rispondo da qui.', delay: Duration.zero);
    final llm = SwitchableLlmClient(_FailingLlm());
    final brain = AuraBrain(llm: llm, tts: RecordingTts());
    llm.use(FallbackLlmClient(_FailingLlm(), local));
    await brain.handleUtterance('Spiegami la fotosintesi');
    expect(brain.history.last.text, 'Rispondo da qui.');
    expect(local.lastRequest?.system, contains('Aura'));
  });

  test('fallback does not repeat an answer cut halfway', () async {
    final local = FakeLlm(reply: (_) => 'Bis.', delay: Duration.zero);
    final fb = FallbackLlmClient(_FailingLlm(afterText: true), local);
    const req = LlmRequest(system: '', turns: []);
    await expectLater(fb.stream(req).drain<void>(), throwsStateError);
    expect(local.lastRequest, isNull);
  });

  test('switchable tts routes to the engine in use', () async {
    final a = RecordingTts();
    final b = RecordingTts();
    final tts = SwitchableTextToSpeech(a);
    await tts.speak('uno', channel: OutputChannel.earbuds);
    await tts.use(b);
    await tts.speak('due', channel: OutputChannel.earbuds);
    expect(a.spoken.map((e) => e.$1), ['uno']);
    expect(b.spoken.map((e) => e.$1), ['due']);
  });

  test('muted categories persist and silence their signals', () async {
    final store = InMemoryStore();
    await const AuraSettings(
      muted: {NotifyCategory.battery},
      permissionsAsked: true,
    ).save(store);
    final s = await AuraSettings.load(store);
    expect(s.muted, {NotifyCategory.battery});
    expect(s.permissionsAsked, isTrue);
    final tts = RecordingTts();
    final brain = AuraBrain(llm: FakeLlm(delay: Duration.zero), tts: tts);
    s.applyTo(brain);
    brain.estimator.set(const UserState(earbudsConnected: true));
    final low = await brain.onSignal(ContextSignal(
      kind: SignalKind.battery,
      at: DateTime.now(),
      summary: 'Batteria al 5%',
      urgency: 0.85,
      sensitivity: Sensitivity.low,
    ));
    expect(low.action, InterventionAction.drop);
    expect(tts.spoken, isEmpty);
  });
}

class _FailingLlm implements LlmClient {
  _FailingLlm({this.afterText = false});
  final bool afterText;
  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    if (afterText) yield const LlmDelta('Mezza ');
    throw StateError('offline');
  }
}
