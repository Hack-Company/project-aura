import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

/// Says "[silenzio]" when told the phrase may be background audio.
class _JudgingLlm implements LlmClient {
  final notes = <String>[];
  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    notes.add(request.notes);
    if (request.notes.contains('[silenzio]')) {
      yield const LlmDelta('[silenzio]');
    } else {
      yield const LlmDelta('Eccomi, dimmi pure.');
    }
    yield const LlmDelta('', done: true);
  }
}

void main() {
  test('background audio heard after an answer is left unanswered', () async {
    final tts = RecordingTts();
    final llm = _JudgingLlm();
    final brain = AuraBrain(llm: llm, tts: tts)
      ..estimator.set(const UserState(earbudsConnected: true));
    await brain.handleUtterance(
      'Congelate e sospese nello spazio',
      overheard: true,
    );
    expect(brain.lastIgnored, isTrue);
    expect(tts.spoken, isEmpty);
    expect(brain.history, isEmpty);

    await brain.handleUtterance('Congelate e sospese nello spazio');
    expect(brain.lastIgnored, isFalse);
    expect(tts.spoken.single.$1, 'Eccomi, dimmi pure.');
  });
}
