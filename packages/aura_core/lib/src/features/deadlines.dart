/// Deadlines found in email: "bolletta da pagare entro il 15/01/2027",
/// "il tuo abbonamento scade il 3 febbraio". Each one becomes a reminder
/// the morning before, once.
library;

import '../ports.dart';
import '../reminders.dart';

class Deadline {
  const Deadline(this.due, this.what);
  final DateTime due;
  final String what;
}

class DeadlineFinder {
  DeadlineFinder(this.memory, this.reminders, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final MemoryStore memory;
  final Reminders reminders;
  final DateTime Function() _now;

  static const _months = {
    'gennaio': 1,
    'febbraio': 2,
    'marzo': 3,
    'aprile': 4,
    'maggio': 5,
    'giugno': 6,
    'luglio': 7,
    'agosto': 8,
    'settembre': 9,
    'ottobre': 10,
    'novembre': 11,
    'dicembre': 12,
  };

  static final _cue = RegExp(
    r'scad|entro|termine ultimo|ultimo giorno|da pagare|pagamento|rinnov|'
    r'data limite|deadline|non oltre',
    caseSensitive: false,
  );

  static final _numeric = RegExp(
    r'(\d{1,2})[/.\-](\d{1,2})(?:[/.\-](\d{2,4}))?',
  );
  static final _words = RegExp(
    r'(\d{1,2})\s+(gennaio|febbraio|marzo|aprile|maggio|giugno|luglio|'
    r'agosto|settembre|ottobre|novembre|dicembre)(?:\s+(\d{4}))?',
    caseSensitive: false,
  );

  /// Dates near a deadline word, in the future (at most a year ahead).
  static List<Deadline> find(String subject, String text, DateTime now) {
    final out = <Deadline>[];
    final all = '$subject. $text';
    for (final sentence in all.split(RegExp(r'(?<=[.!?\n])\s+'))) {
      if (!_cue.hasMatch(sentence)) continue;
      final dates = <DateTime>[];
      for (final m in _numeric.allMatches(sentence)) {
        final d = int.parse(m[1]!), mo = int.parse(m[2]!);
        var y = m[3] == null ? null : int.parse(m[3]!);
        if (y != null && y < 100) y += 2000;
        final at = _date(d, mo, y, now);
        if (at != null) dates.add(at);
      }
      for (final m in _words.allMatches(sentence)) {
        final at = _date(
          int.parse(m[1]!),
          _months[m[2]!.toLowerCase()]!,
          m[3] == null ? null : int.parse(m[3]!),
          now,
        );
        if (at != null) dates.add(at);
      }
      if (dates.isEmpty) continue;
      dates.sort();
      final what = subject.trim().isNotEmpty
          ? subject.trim()
          : sentence.trim().substring(0, sentence.trim().length.clamp(0, 80));
      out.add(Deadline(dates.first, what));
      break; // one deadline per email is plenty
    }
    return out;
  }

  static DateTime? _date(int d, int m, int? y, DateTime now) {
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    final today = DateTime(now.year, now.month, now.day);
    var at = DateTime(y ?? now.year, m, d);
    if (at.month != m) return null; // 31/02
    if (y == null && at.isBefore(today)) at = DateTime(now.year + 1, m, d);
    if (at.isBefore(today) || at.difference(today).inDays > 366) return null;
    return at;
  }

  /// Saves a reminder for each new deadline in this email; returns what to
  /// tell the user ("Ho segnato la scadenza..."), or null.
  Future<String?> fromEmail(String from, String subject, String text) async {
    final found = find(subject, text, _now());
    if (found.isEmpty) return null;
    final d = found.first;
    final key =
        'deadline:${d.due.toIso8601String().substring(0, 10)}|'
        '${d.what.toLowerCase().hashCode}';
    if (await memory.recall(key) != null) return null;
    await memory.remember(key, d.what);
    final now = _now();
    var remind = DateTime(d.due.year, d.due.month, d.due.day - 1, 9);
    if (!remind.isAfter(now)) remind = now.add(const Duration(minutes: 1));
    await reminders.add(remind, 'Scade il ${_dm(d.due)}: ${d.what}');
    return 'Nell\'email di $from c\'è una scadenza il ${_dm(d.due)} '
        '(${d.what}): te la ricordo il giorno prima.';
  }

  static String _dm(DateTime t) =>
      '${t.day}/${t.month}${t.year == DateTime.now().year ? '' : '/${t.year}'}';
}
