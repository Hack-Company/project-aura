/// Free time in the agenda ("quando ho un buco di un'ora questa
/// settimana?") and the day planner, from busy intervals.
library;

abstract final class FreeSlots {
  /// Free intervals of at least [minutes], between [dayStart] and [dayEnd]
  /// o'clock, from [from] for [days] days (weekends skipped unless
  /// [weekends]).
  static List<(DateTime, DateTime)> find(
    List<(DateTime, DateTime)> busy, {
    required DateTime from,
    int days = 7,
    int minutes = 60,
    int dayStart = 9,
    int dayEnd = 19,
    bool weekends = false,
    int max = 5,
  }) {
    final sorted = [...busy]..sort((a, b) => a.$1.compareTo(b.$1));
    final out = <(DateTime, DateTime)>[];
    for (var d = 0; d < days && out.length < max; d++) {
      final day = DateTime(from.year, from.month, from.day + d);
      if (!weekends && day.weekday >= DateTime.saturday) continue;
      var cursor = DateTime(day.year, day.month, day.day, dayStart);
      final end = DateTime(day.year, day.month, day.day, dayEnd);
      if (cursor.isBefore(from)) {
        // Today: from the next quarter hour.
        final q = from.add(Duration(minutes: 15 - from.minute % 15));
        cursor = DateTime(q.year, q.month, q.day, q.hour, q.minute);
      }
      for (final (s, e) in sorted) {
        if (!e.isAfter(cursor) || !s.isBefore(end)) continue;
        if (s.difference(cursor).inMinutes >= minutes) {
          out.add((cursor, s));
          if (out.length >= max) break;
        }
        if (e.isAfter(cursor)) cursor = e;
      }
      if (out.length < max && end.difference(cursor).inMinutes >= minutes) {
        out.add((cursor, end));
      }
    }
    return out;
  }

  static const _days = [
    'lunedì',
    'martedì',
    'mercoledì',
    'giovedì',
    'venerdì',
    'sabato',
    'domenica',
  ];

  /// "martedì 17 dalle 10:00 alle 12:30".
  static String spoken((DateTime, DateTime) slot) {
    String hm(DateTime t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final s = slot.$1;
    return '${_days[s.weekday - 1]} ${s.day} dalle ${hm(s)} alle ${hm(slot.$2)}';
  }
}
