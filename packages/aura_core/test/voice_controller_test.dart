import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('wake word → listen → answer → back to standby', () async {
    final tts = RecordingTts();
    final brain = AuraBrain(
      llm: FakeLlm(delay: Duration.zero),
      tts: tts,
      clock: FixedClock(DateTime(2026, 12, 8, 18, 30)),
    );
    brain.estimator.set(const UserState(earbudsConnected: true));
    final wake = ManualActivation();
    final vc = VoiceController(
      brain: brain,
      stt: ScriptedStt(['che ore sono']),
      wakeWord: wake,
    );
    final partials = <String>[];
    vc.partials.listen(partials.add);

    await vc.start();
    expect(wake.running, isTrue);
    await vc.activate(ActivationSource.wakeWord);

    expect(partials, ['che', 'che ore', 'che ore sono']);
    expect(tts.spoken.single.$1, 'Sono le 18:30.');
    expect(wake.running, isTrue, reason: 'spotter resumes after the turn');
    expect(brain.phase, AuraPhase.idle);
    await vc.dispose();
  });

  test('earbud button triggers the same loop', () async {
    final tts = RecordingTts();
    final brain = AuraBrain(
      llm: FakeLlm(delay: Duration.zero),
      tts: tts,
    );
    brain.estimator.set(const UserState(earbudsConnected: true));
    final button = ManualActivation();
    final vc = VoiceController(
      brain: brain,
      stt: ScriptedStt(['che giorno è']),
      buttons: [button],
    );
    await vc.start();
    button.fire(ActivationSource.earbudButton);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(tts.spoken.single.$1, startsWith('Oggi è'));
    await vc.dispose();
  });

  test(
    'uses the last partial when no final result arrives, notes errors',
    () async {
      final tts = RecordingTts();
      final brain = AuraBrain(
        llm: FakeLlm(delay: Duration.zero),
        tts: tts,
        clock: FixedClock(DateTime(2026, 12, 8, 18, 30)),
      );
      brain.estimator.set(const UserState(earbudsConnected: true));
      final notes = <String>[];
      brain.outputs.listen((o) => notes.add(o.text));
      final vc = VoiceController(brain: brain, stt: _PartialOnlyStt());
      await vc.activate();
      expect(tts.spoken.single.$1, 'Sono le 18:30.');
      final failing = VoiceController(brain: brain, stt: _FailingStt());
      await failing.activate();
      await Future<void>.delayed(Duration.zero);
      expect(notes.last, contains('error_no_match'));
    },
  );
}

class _PartialOnlyStt implements SpeechToText {
  @override
  Stream<Transcript> listen({String locale = 'it-IT'}) =>
      Stream.fromIterable([const Transcript('che ore sono', isFinal: false)]);
  @override
  Future<void> cancel() async {}
}

class _FailingStt implements SpeechToText {
  @override
  Stream<Transcript> listen({String locale = 'it-IT'}) =>
      Stream.error('error_no_match');
  @override
  Future<void> cancel() async {}
}
