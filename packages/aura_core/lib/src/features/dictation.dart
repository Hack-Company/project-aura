/// Dictation anywhere: the spoken punctuation of Italian ("virgola",
/// "punto interrogativo", "a capo") becomes signs, and sentences start
/// with a capital letter.
abstract final class Dictation {
  static const _words = <(String, String)>[
    ('punto interrogativo', '?'),
    ('punto esclamativo', '!'),
    ('punto e virgola', ';'),
    ('due punti', ':'),
    ('puntini di sospensione', '…'),
    ('apri parentesi', '('),
    ('chiudi parentesi', ')'),
    ('apri virgolette', '"'),
    ('chiudi virgolette', '"'),
    ('nuovo paragrafo', '\n\n'),
    ('a capo', '\n'),
    ('nuova riga', '\n'),
    ('virgola', ','),
    ('trattino', '-'),
    ('punto', '.'),
  ];

  static String punctuate(String raw) {
    var t = ' ${raw.trim()} ';
    for (final (w, s) in _words) {
      // Whole words only ("appunto" stays), any case.
      t = t.replaceAllMapped(
        RegExp(
          r'(?<![\p{L}])'
          '$w'
          r'(?![\p{L}])',
          caseSensitive: false,
          unicode: true,
        ),
        (_) => '\u0000$s\u0000',
      );
    }
    // Signs stick to the word before; opening ones to the word after.
    t = t
        .replaceAllMapped(
          RegExp(r'\s*\u0000([.,;:?!…)])\u0000\s*'),
          (m) => '${m[1]} ',
        )
        .replaceAllMapped(RegExp(r'\s*\u0000(\n+)\u0000\s*'), (m) => m[1]!)
        .replaceAllMapped(
          RegExp(r'\s*\u0000([("])\u0000\s*'),
          (m) => ' ${m[1]}',
        )
        .replaceAllMapped(RegExp(r'\s*\u0000(-)\u0000\s*'), (m) => ' - ')
        .replaceAll('\u0000', '')
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r' +\n'), '\n')
        .replaceAll(RegExp(r'\n +'), '\n')
        .trim();
    // Capitals: at the start and after . ? ! and new lines.
    final b = StringBuffer();
    var up = true;
    for (final ch in t.split('')) {
      if (up && RegExp(r'\p{L}', unicode: true).hasMatch(ch)) {
        b.write(ch.toUpperCase());
        up = false;
        continue;
      }
      b.write(ch);
      if ('.?!\n'.contains(ch)) up = true;
    }
    return b.toString();
  }
}
