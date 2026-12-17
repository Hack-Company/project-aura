import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('spoken punctuation becomes signs', () {
    expect(
      Dictation.punctuate('ciao Marco virgola come stai punto interrogativo'),
      'Ciao Marco, come stai?',
    );
    expect(
      Dictation.punctuate(
        'ho finito punto a capo domani apri parentesi forse chiudi parentesi ci sono',
      ),
      'Ho finito.\nDomani (forse) ci sono',
    );
    expect(Dictation.punctuate('appunto lo so punto'), 'Appunto lo so.');
    expect(Dictation.punctuate('  '), '');
  });
}
