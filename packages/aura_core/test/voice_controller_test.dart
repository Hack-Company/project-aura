import 'dart:async';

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

  test('a conversation: answers follow-ups without "Aura" until silence',
      () async {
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
      stt: ScriptedStt(['che ore sono', 'che giorno è']),
      wakeWord: wake,
    );
    await vc.start();
    await vc.activate(ActivationSource.wakeWord);
    expect(tts.spoken.map((e) => e.$1), [
      'Sono le 18:30.',
      startsWith('Oggi è'),
    ]);
    expect(wake.running, isTrue);
    await vc.dispose();
  });

  test('"grazie" closes the conversation', () async {
    final tts = RecordingTts();
    final brain = AuraBrain(llm: FakeLlm(delay: Duration.zero), tts: tts);
    brain.estimator.set(const UserState(earbudsConnected: true));
    final stt = ScriptedStt(['grazie', 'che ore sono']);
    final vc = VoiceController(brain: brain, stt: stt);
    await vc.activate();
    expect(
      tts.spoken.where((e) => e.$1.startsWith('Sono le')),
      isEmpty,
      reason: 'no listening after goodbye',
    );
  });

  test('saying "Aura" while she answers interrupts and listens', () async {
    final slow = _SlowTts();
    final brain = AuraBrain(
      llm: FakeLlm(delay: Duration.zero),
      tts: slow,
      clock: FixedClock(DateTime(2026, 12, 8, 18, 30)),
    );
    brain.estimator.set(const UserState(earbudsConnected: true));
    final wake = ManualActivation();
    final vc = VoiceController(
      brain: brain,
      stt: ScriptedStt(['che ore sono', 'che giorno è']),
      wakeWord: wake,
    );
    await vc.start();
    final first = vc.activate(ActivationSource.wakeWord);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(wake.running, isTrue, reason: 'spotter on while she speaks');
    wake.fire();
    await first;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(slow.stopped, isTrue);
    expect(slow.started.last, startsWith('Oggi è'));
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
  var _done = false;
  @override
  Stream<Transcript> listen({String locale = 'it-IT'}) {
    if (_done) return const Stream.empty();
    _done = true;
    return Stream.fromIterable([
      const Transcript('che ore sono', isFinal: false),
    ]);
  }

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

class _SlowTts implements TextToSpeech {
  final started = <String>[];
  var stopped = false;
  Completer<void>? _c;

  @override
  Future<void> speak(String sentence, {required OutputChannel channel}) {
    started.add(sentence);
    final c = _c = Completer<void>();
    Future<void>.delayed(const Duration(milliseconds: 100), () {
      if (!c.isCompleted) c.complete();
    });
    return c.future;
  }

  @override
  Future<void> stop() async {
    stopped = true;
    final c = _c;
    if (c != null && !c.isCompleted) c.complete();
  }
}
