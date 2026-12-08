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
    expect(d.voice, VoiceEngine.system);
    expect(d.listen, ListenEngine.system);
    await d
        .copyWith(voice: VoiceEngine.aura, listen: ListenEngine.offline)
        .save(store);
    final s = await AuraSettings.load(store);
    expect(s.voice, VoiceEngine.aura);
    expect(s.listen, ListenEngine.offline);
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
}
