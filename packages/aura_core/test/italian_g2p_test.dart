import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  const g = ItalianG2p();

  test('soft and hard c/g, digraphs and doubles', () {
    expect(g.word2ipa('gente'), 'ʤˈente');
    expect(g.word2ipa('chiesa'), 'kjˈeza');
    expect(g.word2ipa('gnocchi'), 'ɲˈokːi');
    expect(g.word2ipa('figlio'), 'fˈiʎːo');
    expect(g.word2ipa('pizza'), 'pˈiʦːa');
    expect(g.word2ipa('sciopero'), 'ʃˈopero');
    expect(g.word2ipa('città'), 'ʧitːˈa');
    expect(g.word2ipa('perché'), 'perkˈe');
  });

  test('stress: penultimate by default, exceptions and hiatus', () {
    expect(g.word2ipa('domani'), 'domˈani');
    expect(g.word2ipa('telefono'), 'telˈefono');
    expect(g.word2ipa('possibile'), 'posːˈibile');
    expect(g.word2ipa('batteria'), 'batːerˈia');
    expect(g.word2ipa('io'), 'ˈio');
    expect(g.word2ipa('il'), 'il');
  });

  test('numbers and times are spelled out', () {
    expect(ItalianG2p.numberToWords(21), 'ventuno');
    expect(ItalianG2p.numberToWords(33), 'trentatré');
    expect(ItalianG2p.numberToWords(180), 'centottanta');
    expect(ItalianG2p.numberToWords(2026), 'duemilaventisei');
    expect(ItalianG2p.spellNumbers('alle 10:05'), 'alle dieci e cinque');
    expect(ItalianG2p.spellNumbers('al 15%'), 'al quindici per cento');
  });

  test('sentences keep punctuation and elisions', () {
    expect(g.toIpa("L'ombrello, oggi."), 'lombrˈelːo, ˈoʤːi.');
    expect(g.toIpa('Sono le 9:30!'), 'sˈono le nˈove e trˈenta!');
  });

  test('only symbols of the voice vocabulary', () {
    const allowed = ' ,.;:!?…—abdefijklmnoprstuvwzɡɲʎʃʒʤʧʦʣɛɔˈː';
    final ipa = g.toIpa(
      'Ho controllato: domani a Milano 14 gradi e pioggia. '
      'Svegliati, gli gnocchi sono pronti, perché è già mezzogiorno!',
    );
    for (final ch in ipa.split('')) {
      expect(allowed.contains(ch), isTrue, reason: 'unexpected "$ch" in $ipa');
    }
  });
}
