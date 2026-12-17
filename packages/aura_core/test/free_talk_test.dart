import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

/// Gives one scripted phrase per listen; null = silence.
class _ScriptStt implements SpeechToText {
  _ScriptStt(this.lines);
  final List<String?> lines;
  int listens = 0;

  @override
  Stream<Transcript> listen({String locale = 'it-IT'}) async* {
    listens++;
    if (lines.isEmpty) return;
    final l = lines.removeAt(0);
    if (l != null) yield Transcript(l, isFinal: true);
  }

  @override
  Future<void> cancel() async {}
}

void main() {
  test('free talk: pauses keep it open, a goodbye ends it', () async {
    final llm = FakeLlm(reply: (_) => 'Bella domanda.', delay: Duration.zero);
    final brain = AuraBrain(
      llm: llm,
      tts: RecordingTts(),
      memory: InMemoryStore(),
    );
    final stt = _ScriptStt([
      'raccontami qualcosa',
      null,
      null,
      'e tu cosa ne pensi',
      'grazie',
    ]);
    final voice = VoiceController(brain: brain, stt: stt);
    await voice.start();
    final changes = <bool>[];
    voice.freeTalkChanges.listen(changes.add);
    await brain.onFreeTalk!(true);
    for (var i = 0; i < 50 && voice.freeTalk; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(stt.listens, 5, reason: 'silences did not end it');
    expect(changes, [true, false]);
    expect(brain.freeTalk, isFalse);
    expect(llm.lastRequest!.notes, contains('chiacchierata libera'));
    await voice.dispose();
  });
}
