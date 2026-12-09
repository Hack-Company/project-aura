/// Italian day words in remembered facts: "domani devo scrivere al medico",
/// said on Monday, means Tuesday forever after.
library;

const _days = [
  'lunedì', 'martedì', 'mercoledì', 'giovedì', 'venerdì', 'sabato', 'domenica',
];
const _months = [
  'gennaio', 'febbraio', 'marzo', 'aprile', 'maggio', 'giugno', 'luglio',
  'agosto', 'settembre', 'ottobre', 'novembre', 'dicembre',
];

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// "martedì 9 dicembre".
String dayLabel(DateTime d) =>
    '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';

/// Words relative to the day they were said, and how many days ahead.
const _relative = {
  'dopodomani': 2,
  'domani': 1,
  'oggi': 0,
  'stasera': 0,
  'stamattina': 0,
  'stanotte': 0,
};
final _relWord = RegExp(
  r'\b(dopodomani|domani|oggi|stasera|stamattina|stanotte)\b',
  caseSensitive: false,
);
final _explicit = RegExp(
  r'\b(\d{1,2})\s+(gennaio|febbraio|marzo|aprile|maggio|giugno|luglio|agosto|settembre|ottobre|novembre|dicembre)\b',
  caseSensitive: false,
);

/// The days a fact talks about, given when it was said.
Set<DateTime> mentionedDays(String text, DateTime said) {
  final out = <DateTime>{};
  for (final m in _relWord.allMatches(text)) {
    out.add(_day(said).add(Duration(days: _relative[m[1]!.toLowerCase()]!)));
  }
  for (final m in _explicit.allMatches(text)) {
    final month = _months.indexOf(m[2]!.toLowerCase()) + 1;
    var d = DateTime(said.year, month, int.parse(m[1]!));
    if (d.isBefore(_day(said))) d = DateTime(said.year + 1, month, d.day);
    out.add(d);
  }
  return out;
}

/// Rewrites relative day words as dates: "domani devo..." said on Monday 8
/// becomes "martedì 9 dicembre devo...".
String absolutize(String text, DateTime said) =>
    text.replaceAllMapped(_relWord, (m) {
      final w = m[1]!.toLowerCase();
      final label = dayLabel(_day(said).add(Duration(days: _relative[w]!)));
      return switch (w) {
        'stasera' => 'la sera di $label',
        'stamattina' => 'la mattina di $label',
        'stanotte' => 'la notte di $label',
        _ => label,
      };
    });

/// The fact without its day words, for "oggi devi: ...".
String withoutDayWords(String text) => text
    .replaceAll(_relWord, '')
    .replaceAll(_explicit, '')
    .replaceAll(RegExp(r'^\s*(il|di|che)\s+'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
