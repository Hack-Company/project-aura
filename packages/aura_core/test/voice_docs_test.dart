import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('spoken punctuation becomes marks', () {
    expect(
      VoiceDocs.spoken('ciao a tutti virgola oggi parliamo del budget punto'),
      'Ciao a tutti, oggi parliamo del budget.',
    );
    expect(
      VoiceDocs.spoken('primo punto e a capo secondo punto interrogativo'),
      'Primo.\nSecondo?',
    );
    // Words that merely contain "punto" stay as they are.
    expect(VoiceDocs.spoken('appuntamento alle tre'), 'Appuntamento alle tre');
  });

  test('file names are safe', () {
    expect(VoiceDocs.fileName('Verbale: 3/12?', 'md'), 'Verbale 3 12.md');
    expect(VoiceDocs.fileName('  ', 'txt'), 'Documento.txt');
  });

  test('dictate, fix, read back and save', () async {
    final store = InMemoryStore();
    final saved = <String, String>{};
    final docs = VoiceDocs(
      store,
      save: (n, c) async {
        saved[n] = c;
        return '/docs/$n';
      },
      open: (p) async => 'apro $p',
    );
    expect(
      await docs.run({'azione': 'detta', 'testo': 'x'}),
      contains('nessun documento'),
    );
    await docs.run({'azione': 'nuovo', 'testo': 'lettera al condominio'});
    await docs.run({'azione': 'detta', 'testo': 'gentili condomini virgola'});
    await docs.run({'azione': 'detta', 'testo': 'sbagliato'});
    await docs.run({'azione': 'correggi', 'testo': 'vi scrivo per la caldaia'});
    expect(
      await docs.run({'azione': 'leggi'}),
      contains('Vi scrivo per la caldaia'),
    );
    final out = await docs.run({'azione': 'salva', 'apri': true});
    expect(out, contains('/docs/Lettera al condominio.md'));
    expect(out, contains('apro'));
    expect(
      saved['Lettera al condominio.md'],
      '# Lettera al condominio\n\nGentili condomini,\n\nVi scrivo per la caldaia\n',
    );
    expect(await docs.draft(), isNull);
  });
}
