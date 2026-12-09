import 'package:aura_app/src/adapters/kokoro_tts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('short text stays whole', () {
    expect(splitForSpeech('Fatto.'), ['Fatto.']);
    expect(splitForSpeech('Ciao'), ['Ciao']);
    expect(splitForSpeech(''), isEmpty);
  });

  test('sentences are split', () {
    expect(splitForSpeech('Prima frase. Seconda? Terza!'), [
      'Prima frase.',
      'Seconda?',
      'Terza!',
    ]);
  });

  test('a long first sentence is cut at a comma', () {
    final parts = splitForSpeech(
      'Il mio cervello in cloud non è ancora collegato, quindi oggi uso '
      'quello che ho qui sul telefono. Va bene.',
    );
    expect(parts.first, 'Il mio cervello in cloud non è ancora collegato,');
    expect(parts, hasLength(3));
  });
}
