import 'dart:convert';

import '../ports.dart';

/// One exchange with the user, kept for Aura to learn from while resting.
class Exchange {
  Exchange({
    required this.at,
    required this.question,
    required this.answer,
    this.tools = const [],
    this.ms = 0,
    this.source = 'local',
    this.verdict,
  });

  final DateTime at;
  final String question;
  final String answer;

  /// Actions used for the answer, in order.
  final List<String> tools;

  /// Time to the first sentence.
  final int ms;

  /// 'local' (the PC's brain) or 'cloud'.
  final String source;

  /// After the review: 'good', 'bad', or null (not reviewed yet).
  String? verdict;

  Map<String, Object?> toJson() => {
    'at': at.toIso8601String(),
    'q': question,
    'a': answer,
    if (tools.isNotEmpty) 't': tools,
    'ms': ms,
    's': source,
    'v': ?verdict,
  };

  static Exchange fromJson(Map<String, Object?> j) => Exchange(
    at: DateTime.tryParse('${j['at']}') ?? DateTime(2000),
    question: '${j['q'] ?? ''}',
    answer: '${j['a'] ?? ''}',
    tools: [for (final t in (j['t'] as List?) ?? const []) '$t'],
    ms: (j['ms'] as num?)?.toInt() ?? 0,
    source: '${j['s'] ?? 'local'}',
    verdict: j['v'] as String?,
  );
}

/// The exchanges of the last days, in the encrypted memory (one entry per
/// day, at most [perDay] each, the oldest days dropped after [days]).
class ExperienceLog {
  ExperienceLog(this.store, {this.perDay = 150, this.days = 14});

  final MemoryStore store;
  final int perDay;
  final int days;
  static const prefix = 'exp:';

  static String _key(DateTime d) =>
      '$prefix${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  Future<List<Exchange>> day(DateTime d) async {
    final raw = await store.recall(_key(d));
    if (raw == null || raw.isEmpty) return [];
    try {
      return [
        for (final e in jsonDecode(raw) as List)
          Exchange.fromJson((e as Map).cast<String, Object?>()),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _save(DateTime d, List<Exchange> list) =>
      store.remember(_key(d), jsonEncode([for (final e in list) e.toJson()]));

  Future<void> add(Exchange e) async {
    final list = await day(e.at)
      ..add(e);
    if (list.length > perDay) list.removeRange(0, list.length - perDay);
    await _save(e.at, list);
  }

  /// All kept exchanges, oldest first.
  Future<List<Exchange>> all() async {
    final keys =
        (await store.all()).keys.where((k) => k.startsWith(prefix)).toList()
          ..sort();
    final out = <Exchange>[];
    for (final k in keys) {
      final d = DateTime.tryParse(
        '${k.substring(4, 8)}-${k.substring(8, 10)}-${k.substring(10, 12)}',
      );
      if (d != null) out.addAll(await day(d));
    }
    return out;
  }

  /// Saves verdicts back (by day) and drops days older than [days].
  Future<void> update(List<Exchange> changed, DateTime now) async {
    final byDay = <String, List<Exchange>>{};
    for (final e in changed) {
      (byDay[_key(e.at)] ??= []).add(e);
    }
    for (final entry in byDay.entries) {
      final first = entry.value.first.at;
      final list = await day(first);
      for (final e in entry.value) {
        final i = list.indexWhere(
          (x) => x.at == e.at && x.question == e.question,
        );
        if (i >= 0) list[i].verdict = e.verdict;
      }
      await _save(first, list);
    }
    final cutoff = _key(now.subtract(Duration(days: days)));
    for (final k in (await store.all()).keys) {
      if (k.startsWith(prefix) && k.compareTo(cutoff) < 0) {
        await store.forget(k);
      }
    }
  }
}
