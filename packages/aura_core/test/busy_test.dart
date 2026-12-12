import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('alerts wait during a call and come back when it ends', () async {
    final tts = RecordingTts();
    final brain = AuraBrain(llm: FakeLlm(), tts: tts);
    await brain.init();
    brain.estimator.set(brain.state.copyWith(earbudsConnected: true));
    ContextSignal busy(String? why) => ContextSignal(
      kind: SignalKind.custom,
      at: DateTime.now(),
      summary: why == null ? 'libero' : 'occupato',
      data: {'busy': why},
      urgency: 0,
    );
    await brain.onSignal(busy('call'));
    expect(brain.state.focusMode, isTrue);
    final d = await brain.onSignal(
      ContextSignal(
        kind: SignalKind.email,
        at: DateTime.now(),
        summary: 'Email da Marco sul preventivo',
        urgency: 0.6,
      ),
    );
    expect(d.action, InterventionAction.hold);
    await brain.onSignal(busy(null));
    expect(brain.state.focusMode, isFalse);
    expect(brain.held, isEmpty);
    expect(tts.spoken.map((s) => s.$1).join(' '), contains('Email da Marco'));
  });
}
