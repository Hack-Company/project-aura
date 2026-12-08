/// Rule-based Italian grapheme-to-phoneme conversion, producing the IPA
/// symbols the on-device neural voice expects. Italian spelling is regular
/// enough that rules plus a short stress-exception list cover daily speech.
library;

/// Converts Italian text to IPA, one entry per sentence-ish chunk.
class ItalianG2p {
  const ItalianG2p();

  /// Unstressed function words.
  static const _clitics = {
    'il',
    'lo',
    'la',
    'i',
    'gli',
    'le',
    'un',
    'uno',
    'una',
    'di',
    'a',
    'da',
    'in',
    'con',
    'su',
    'per',
    'tra',
    'fra',
    'e',
    'o',
    'ma',
    'se',
    'che',
    'mi',
    'ti',
    'si',
    'ci',
    'vi',
    'ne',
    'non',
    'del',
    'della',
    'dello',
    'dei',
    'degli',
    'delle',
    'al',
    'alla',
    'allo',
    'ai',
    'agli',
    'alle',
    'dal',
    'dalla',
    'nel',
    'nella',
    'sul',
    'sulla',
    'col',
    'l',
    'd',
    'c',
    'un\'',
    'po',
    'ed',
    'ad',
    'od',
  };

  /// Words stressed on the third-to-last syllable (or earlier), which the
  /// default penultimate rule gets wrong. Value: index of the stressed vowel
  /// group counted from the end (3 = antepenultimate).
  static const _stressFromEnd = {
    'telefono': 3,
    'numero': 3,
    'numeri': 3,
    'macchina': 3,
    'camera': 3,
    'musica': 3,
    'tavolo': 3,
    'subito': 3,
    'utile': 3,
    'facile': 3,
    'difficile': 3,
    'ultimo': 3,
    'ultima': 3,
    'rapido': 3,
    'medico': 3,
    'piccolo': 3,
    'piccola': 3,
    'credito': 3,
    'genere': 3,
    'giovane': 3,
    'pagina': 3,
    'termine': 3,
    'ordine': 3,
    'ottimo': 3,
    'ottima': 3,
    'semplice': 3,
    'gondola': 3,
    'zucchero': 3,
    'sabato': 3,
    'domenica': 3,
    'lunedi': 1,
    'martedi': 1,
    'mercoledi': 1,
    'giovedi': 1,
    'venerdi': 1,
    'sciopero': 3,
    'svegliati': 3,
    'chiamami': 3,
    'ricordami': 3,
    'ricordati': 3,
    'minimo': 3,
    'massimo': 3,
    'prossimo': 3,
    'prossima': 3,
    'unico': 3,
    'unica': 3,
    'ottobre': 2,
    'portatile': 3,
    'mobile': 3,
    'celebre': 3,
    'agile': 3,
    'fragile': 3,
    'memoria': 3,
    'storia': 3,
    'gloria': 3,
    'aria': 2,
    'pioggia': 2,
    'tempo': 2,
    'anche': 2,
    'essere': 3,
    'avere': 2,
    'fare': 2,
    'vogliono': 3,
    'possono': 3,
    'devono': 3,
    'dicono': 3,
    'parlano': 3,
    'chiamano': 3,
    'arrivano': 3,
    'abito': 3,
  };

  /// Words whose final i/u + vowel is a hiatus with the stress on the i/u.
  static const _stressedHiatus = {
    'batteria',
    'farmacia',
    'polizia',
    'energia',
    'magia',
    'via',
    'mia',
    'tua',
    'sua',
    'mio',
    'tuo',
    'suo',
    'mie',
    'tue',
    'sue',
    'zio',
    'zia',
    'sia',
    'io',
    'maria',
    'lucia',
    'bugia',
    'scia',
    'pigia',
    'compagnia',
    'fantasia',
    'galleria',
    'pizzeria',
    'gelateria',
    'allegria',
    'poesia',
    'malattia',
    'sinfonia',
    'avvocatessa',
  };

  static const _vowels = 'aeiouàèéìòóù';
  static const _accented = {
    'à': 'a',
    'è': 'ɛ',
    'é': 'e',
    'ì': 'i',
    'í': 'i',
    'ò': 'ɔ',
    'ó': 'o',
    'ù': 'u',
    'ú': 'u',
  };
  static const _voiced = 'bdglmnrv';

  static bool _isVowel(String c) => c.isNotEmpty && _vowels.contains(c);
  static bool _front(String c) => c.isNotEmpty && 'eiéèì'.contains(c);

  /// IPA for a whole text, punctuation kept, numbers spelled out.
  String toIpa(String text) {
    final normalized = spellNumbers(
      text.toLowerCase(),
    ).replaceAll('’', "'").replaceAll(RegExp(r"[«»“”\x22]"), '');
    final out = StringBuffer();
    var glue = false;
    final token = RegExp(r"[a-zàèéìíòóùú]+'?|[,.;:!?…—-]");
    for (final m in token.allMatches(normalized)) {
      final t = m[0]!;
      if (RegExp(r'^[,.;:!?…—-]$').hasMatch(t)) {
        final p = t == '-' ? ',' : t;
        out.write(p);
        glue = false;
        continue;
      }
      if (out.isNotEmpty && !glue) out.write(' ');
      final elided = t.endsWith("'");
      final word = elided ? t.substring(0, t.length - 1) : t;
      out.write(word2ipa(word));
      // Elisions (l'ombrello) link into the next word.
      glue = elided;
    }
    return out
        .toString()
        .replaceAllMapped(RegExp(r' +([,.;:!?…])'), (m) => m[1]!)
        .replaceAll(RegExp(r' {2,}'), ' ')
        .trim();
  }

  /// IPA for a single lowercase word.
  String word2ipa(String word) {
    if (word.isEmpty) return '';
    final phones = <_Phone>[];
    var i = 0;
    String at(int k) => k >= 0 && k < word.length ? word[k] : '';

    void cons(String p, {bool doubled = false}) =>
        phones.add(_Phone(p, vowel: false, doubled: doubled));

    while (i < word.length) {
      final c = word[i];
      final n = at(i + 1);
      final n2 = at(i + 2);
      final prev = at(i - 1);
      // Double consonants: emit once, flagged long.
      final doubled = n == c && !_isVowel(c) && c != 'h';

      if (_isVowel(c)) {
        final accent = _accented[c];
        phones.add(_Phone(accent ?? c, vowel: true, stressed: accent != null));
        i++;
        continue;
      }
      switch (c) {
        case 'h':
          i++;
        case 'c':
          if (doubled) {
            if (_front(n2)) {
              cons('ʧ', doubled: true);
              i += _isVowel(at(i + 3)) && n2 == 'i' ? 3 : 2;
            } else {
              cons('k', doubled: true);
              i += n2 == 'h' ? 3 : 2;
            }
          } else if (_front(n)) {
            cons('ʧ');
            // "ci" + vowel: the i only softens the c.
            i += n == 'i' && _isVowel(n2) ? 2 : 1;
          } else if (n == 'h') {
            cons('k');
            i += 2;
          } else {
            cons('k');
            i++;
          }
        case 'g':
          if (doubled) {
            if (_front(n2)) {
              cons('ʤ', doubled: true);
              i += _isVowel(at(i + 3)) && n2 == 'i' ? 3 : 2;
            } else {
              cons('ɡ', doubled: true);
              i += n2 == 'h' ? 3 : 2;
            }
          } else if (n == 'n') {
            cons('ɲ', doubled: _isVowel(prev));
            i += 2;
            if (at(i) == 'i' && _isVowel(at(i + 1))) i++;
          } else if (n == 'l' && n2 == 'i') {
            cons('ʎ', doubled: _isVowel(prev));
            i += _isVowel(at(i + 3)) ? 3 : 2;
          } else if (_front(n)) {
            cons('ʤ');
            i += n == 'i' && _isVowel(n2) ? 2 : 1;
          } else if (n == 'h') {
            cons('ɡ');
            i += 2;
          } else {
            cons('ɡ');
            i++;
          }
        case 's':
          if (n == 'c' && _front(n2)) {
            cons('ʃ', doubled: _isVowel(prev));
            i += 2;
            if (at(i) == 'i' && _isVowel(at(i + 1))) i++;
          } else if (doubled) {
            cons('s', doubled: true);
            i += 2;
          } else if ((_isVowel(prev) && _isVowel(n)) ||
              (n.isNotEmpty && _voiced.contains(n))) {
            cons('z');
            i++;
          } else {
            cons('s');
            i++;
          }
        case 'z':
          final p = i == 0 ? 'ʣ' : 'ʦ';
          if (doubled) {
            cons(p, doubled: true);
            i += 2;
          } else {
            cons(p, doubled: i > 0 && _isVowel(prev) && _isVowel(n));
            i++;
          }
        case 'q':
          cons('k', doubled: n == 'q');
          i += n == 'q' ? 2 : 1;
          if (at(i) == 'u') {
            phones.add(const _Phone('w', vowel: false));
            i++;
          }
        case 'x':
          cons('k');
          cons('s');
          i++;
        case 'j':
          cons('j');
          i++;
        case 'y':
          phones.add(const _Phone('i', vowel: true));
          i++;
        case 'w':
          cons('w');
          i++;
        case 'k':
          cons('k', doubled: doubled);
          i += doubled ? 2 : 1;
        default:
          final p = const {'r': 'r', 'g': 'ɡ'}[c] ?? c;
          cons(p, doubled: doubled);
          i += doubled ? 2 : 1;
      }
    }

    if (_stressedHiatus.contains(word)) {
      for (var k = phones.length - 2; k >= 0; k--) {
        final p = phones[k];
        if (p.vowel && (p.ipa == 'i' || p.ipa == 'u') && phones[k + 1].vowel) {
          phones[k] = p.withStress();
          break;
        }
      }
    }
    _glides(phones);
    if (!_clitics.contains(word)) _stress(phones, word);
    return phones.map((p) => p.render()).join();
  }

  /// Unstressed i/u next to another vowel become glides (j/w).
  void _glides(List<_Phone> ph) {
    for (var k = 0; k < ph.length; k++) {
      final p = ph[k];
      if (!p.vowel || p.stressed || (p.ipa != 'i' && p.ipa != 'u')) continue;
      final next = k + 1 < ph.length ? ph[k + 1] : null;
      if (next != null && next.vowel && next.ipa != p.ipa) {
        ph[k] = _Phone(p.ipa == 'i' ? 'j' : 'w', vowel: false);
      }
    }
  }

  void _stress(List<_Phone> ph, String word) {
    if (ph.any((p) => p.stressed)) return;
    // Nuclei: maximal runs of vowels count as one syllable.
    final nuclei = <int>[];
    for (var k = 0; k < ph.length; k++) {
      if (ph[k].vowel && (k == 0 || !ph[k - 1].vowel)) nuclei.add(k);
    }
    if (nuclei.isEmpty) return;
    final plain = word
        .split('')
        .map(
          (c) =>
              const {
                'ì': 'i',
                'è': 'e',
                'é': 'e',
                'à': 'a',
                'ò': 'o',
                'ù': 'u',
              }[c] ??
              c,
        )
        .join();
    var fromEnd = _stressFromEnd[plain] ?? 2;
    if (_stressFromEnd[plain] == null) {
      if (RegExp(
        r'(abile|ibile|evole|issimo|issima|issimi|issime)$',
      ).hasMatch(plain)) {
        fromEnd = 3;
      }
    }
    final idx = nuclei.length >= fromEnd
        ? nuclei[nuclei.length - fromEnd]
        : nuclei.first;
    ph[idx] = ph[idx].withStress();
  }

  // ---------------------------------------------------------------- numbers

  static const _units = [
    'zero',
    'uno',
    'due',
    'tre',
    'quattro',
    'cinque',
    'sei',
    'sette',
    'otto',
    'nove',
    'dieci',
    'undici',
    'dodici',
    'tredici',
    'quattordici',
    'quindici',
    'sedici',
    'diciassette',
    'diciotto',
    'diciannove',
  ];
  static const _tens = [
    '',
    '',
    'venti',
    'trenta',
    'quaranta',
    'cinquanta',
    'sessanta',
    'settanta',
    'ottanta',
    'novanta',
  ];

  /// Italian words for 0..999999.
  static String numberToWords(int n) {
    if (n < 20) return _units[n];
    if (n < 100) {
      final t = _tens[n ~/ 10];
      final u = n % 10;
      if (u == 0) return t;
      final stem = (u == 1 || u == 8) ? t.substring(0, t.length - 1) : t;
      return stem + (u == 3 ? 'tré' : _units[u]);
    }
    if (n < 1000) {
      final h = n ~/ 100;
      final rest = n % 100;
      final head = h == 1 ? 'cento' : '${_units[h]}cento';
      if (rest == 0) return head;
      // "centottanta": drop the o before otto/ottanta.
      final tail = numberToWords(rest);
      return (tail.startsWith('ott')
              ? head.substring(0, head.length - 1)
              : head) +
          tail;
    }
    if (n < 1000000) {
      final k = n ~/ 1000;
      final rest = n % 1000;
      final head = k == 1 ? 'mille' : '${numberToWords(k)}mila';
      return rest == 0 ? head : head + numberToWords(rest);
    }
    return n.toString();
  }

  /// Spells times (10:21) and plain integers as words.
  static String spellNumbers(String text) => text
      .replaceAllMapped(RegExp(r'\b(\d{1,2})[:.](\d{2})\b'), (m) {
        final h = int.parse(m[1]!);
        final min = int.parse(m[2]!);
        final hw = h == 1 ? "l'una" : numberToWords(h);
        return min == 0 ? hw : '$hw e ${numberToWords(min)}';
      })
      .replaceAllMapped(RegExp(r'(\d+)%'), (m) => '${m[1]} per cento')
      .replaceAllMapped(RegExp(r'\d+'), (m) {
        final v = int.tryParse(m[0]!);
        return v == null ? m[0]! : numberToWords(v);
      });
}

class _Phone {
  const _Phone(
    this.ipa, {
    required this.vowel,
    this.stressed = false,
    this.doubled = false,
  });
  final String ipa;
  final bool vowel;
  final bool stressed;
  final bool doubled;

  _Phone withStress() =>
      _Phone(ipa, vowel: vowel, stressed: true, doubled: doubled);

  String render() {
    if (vowel) return stressed ? 'ˈ$ipa' : ipa;
    return doubled ? '$ipaː' : ipa;
  }
}
