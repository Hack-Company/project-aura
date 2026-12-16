import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('sounds and background English are not questions', () {
    for (final t in ['Mm-hmm.', 'Oh.', 'Uh', 'Yeah.', 'mhm', 'Ehm...']) {
      expect(AuraBrain.isFiller(t), isTrue, reason: t);
    }
    for (final t in ['Ok', 'Sì', 'No', 'Oh no, il timer!']) {
      expect(AuraBrain.isFiller(t), isFalse, reason: t);
    }
    for (final t in [
      'The beach one day or',
      "Yeah, we're on Apple and",
      "Yeah, it's uh",
    ]) {
      expect(AuraBrain.looksForeign(t, 'it'), isTrue, reason: t);
    }
    for (final t in [
      'metti un timer di 12 minuti',
      'che tempo fa a Milano',
      'cerca The Office su Netflix',
    ]) {
      expect(AuraBrain.looksForeign(t, 'it'), isFalse, reason: t);
    }
    expect(AuraBrain.looksForeign('The beach one day or', 'en'), isFalse);
  });

  test('overheard TV gets no answer; praise gets a short thanks', () async {
    final llm = FakeLlm(
      reply: (_) => 'Risposta inventata.',
      delay: Duration.zero,
    );
    final tts = RecordingTts();
    final b = AuraBrain(llm: llm, tts: tts, memory: InMemoryStore());
    b.estimator.set(const UserState(earbudsConnected: true));
    await b.handleUtterance("Yeah, we're on Apple and", overheard: true);
    expect(b.lastIgnored, isTrue);
    await b.handleUtterance('Mm-hmm.');
    expect(tts.spoken, isEmpty);
    expect(llm.lastRequest, isNull);
    await b.handleUtterance('Brava.');
    expect(tts.spoken.single.$1, 'Grazie.');
    expect(llm.lastRequest, isNull);
  });
}
