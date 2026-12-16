/// Learning while talking: every sentence of the user is also feedback.
///
/// - Style: "troppo lunga", "dammi del lei", "niente battute", "chiamami
///   Ale" change how Aura talks from the next answer on. Being cut off
///   while talking long, again and again, makes her shorter by herself.
/// - Lessons: corrections ("no, intendevo…", "hai sbagliato") and rules
///   ("d'ora in poi…", "non chiedermi mai…") become lessons, given to the
///   brain next to similar questions. Lessons that keep helping grow
///   stronger; unused ones fade and are dropped.
/// - Praise and corrections mark the last answer good or bad at once, so
///   the review at rest and the distillation learn from them.
///
/// All of it in the encrypted memory, visible and deletable in Settings
/// ("Cosa ho imparato") and by voice.
library;

import 'dart:convert';
import 'dart:math';

import '../ports.dart';
import 'text_sim.dart';

class Lesson {
  Lesson({
    required this.rule,
    this.when = '',
    this.weight = 1,
    DateTime? at,
    this.hits = 0,
  }) : at = at ?? DateTime.now();

  /// What to do, as an instruction for the brain.
  final String rule;

  /// A question it applies to; empty = always.
  final String when;
  double weight;
  DateTime at;
  int hits;

  bool get global => when.isEmpty;

  Map<String, Object?> toJson() => {
    'r': rule,
    if (when.isNotEmpty) 'w': when,
    'k': double.parse(weight.toStringAsFixed(3)),
    'at': at.toIso8601String(),
    if (hits > 0) 'h': hits,
  };

  static Lesson fromJson(Map<String, Object?> j) => Lesson(
    rule: '${j['r'] ?? ''}',
    when: '${j['w'] ?? ''}',
    weight: (j['k'] as num?)?.toDouble() ?? 1,
    at: DateTime.tryParse('${j['at']}'),
    hits: (j['h'] as num?)?.toInt() ?? 0,
  );
}

/// How Aura talks to this user, learned from what they say.
class StyleProfile {
  /// -3 (very short) .. +3 (detailed).
  double length = 0;

  /// 'tu' or 'lei'.
  String address = 'tu';

  /// 0 none .. 2 a lot (1 = her default irony).
  double humor = 1;
  String? nickname;

  /// Times she was cut off while talking long (implicit "too long").
  int cutOff = 0;

  Map<String, Object?> toJson() => {
    'len': length,
    'addr': address,
    'hum': humor,
    'nick': ?nickname,
    'cut': cutOff,
  };

  static StyleProfile fromJson(Map<String, Object?> j) => StyleProfile()
    ..length = (j['len'] as num?)?.toDouble() ?? 0
    ..address = '${j['addr'] ?? 'tu'}'
    ..humor = (j['hum'] as num?)?.toDouble() ?? 1
    ..nickname = j['nick'] as String?
    ..cutOff = (j['cut'] as num?)?.toInt() ?? 0;

  /// Lines for the brain; empty when nothing differs from her default.
  List<String> notes() => [
    if (length <= -1.5)
      "l'utente vuole risposte molto brevi: una frase, al massimo due"
    else if (length <= -0.5)
      "l'utente preferisce risposte brevi"
    else if (length >= 1.5)
      "l'utente vuole risposte dettagliate e spiegate"
    else if (length >= 0.5)
      "l'utente apprezza qualche dettaglio in più",
    if (address == 'lei') "dai del lei all'utente",
    if (humor <= 0.3) 'niente battute né ironia: tono serio',
    if (humor >= 1.7) "l'utente ama l'ironia: puoi essere più spiritosa",
    if (nickname != null) "chiama l'utente $nickname",
  ];

  /// Answers longer than this many sentences are cut (null = default).
  int? get maxSentences => length <= -1.5
      ? 2
      : length <= -0.5
      ? 3
      : length >= 1.5
      ? 8
      : null;
}

/// What [Adaptation.observe] learned from one sentence.
class Learned {
  const Learned(this.kind, this.detail);

  /// 'style', 'lesson', 'praise', 'correction'.
  final String kind;
  final String detail;
}

class Adaptation {
  Adaptation(this.store, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final MemoryStore store;
  final DateTime Function() _now;
  static const styleKey = 'adapt:style';
  static const lessonsKey = 'adapt:lessons';
  static const maxLessons = 40;

  StyleProfile style = StyleProfile();
  List<Lesson> lessons = [];
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final s = await store.recall(styleKey);
      if (s != null) {
        style = StyleProfile.fromJson(
          (jsonDecode(s) as Map).cast<String, Object?>(),
        );
      }
      final l = await store.recall(lessonsKey);
      if (l != null) {
        lessons = [
          for (final e in jsonDecode(l) as List)
            Lesson.fromJson((e as Map).cast<String, Object?>()),
        ];
      }
    } catch (_) {}
  }

  Future<void> save() async {
    await store.remember(styleKey, jsonEncode(style.toJson()));
    await store.remember(
      lessonsKey,
      jsonEncode([for (final l in lessons) l.toJson()]),
    );
  }

  static RegExp _re(String s) => RegExp(s, caseSensitive: false, unicode: true);
  static final _shorter = _re(
    r'troppo lung|più brev|piu brev|più cort|sii (più )?sintetic|taglia corto|'
    r'in breve|meno parole|stringi|parli troppo|chiacchier',
  );
  static final _longer = _re(
    r'più dettagl|spiegami meglio|approfondisci|più lung|dimmi di più|'
    r'sii più precisa|troppo sbrigativ',
  );
  static final _formal = _re(r'dammi del lei|più formale|sii formale');
  static final _informal = _re(r'dammi del tu|meno formale|non darmi del lei');
  static final _lessHumor = _re(
    r'niente battute|smettila di scherzare|meno ironi|non fare la spiritosa|'
    r'sii seria',
  );
  static final _moreHumor = _re(
    r'più ironi|fammi ridere|più simpatic|più spiritos',
  );
  static final _nick = _re(r'chiamami (?:pure )?([\p{L}]{2,20})');
  static final _rule = _re(
    r"^(?:aura[, ]+)?(?:d'ora in poi|da ora in poi|da adesso|da oggi|"
    r'la prossima volta|ricordati (?:sempre )?di|in futuro)[, ]+(.{4,160})$',
  );
  static final _never = _re(
    r'^(?:aura[, ]+)?((?:non|mai)\s+(?:mi\s+)?(?:dire|dirmi|chiedermi|chiedere|'
    r'usare|fare|parlarmi|ricordarmi|leggermi|proporre|propormi)\b.{3,160})$',
  );
  static final _correction = _re(
    r'^(?:aura[, ]+)?(?:no[,.! ]|non è (?:così|vero|giusto|quello)|'
    r'hai sbagliato|sbagliato|sbagli|non intendevo|intendevo|ho detto |'
    r'non ho detto|non hai capito|ma no\b|guarda che)',
  );
  static final _praise = _re(
    r'^(?:aura[, ]+)?(?:brava|bravissima|perfetto|perfetta|ottimo|esatto|'
    r'giusto|grazie mille|top|fantastico|ben fatto|proprio così)'
    r'(?=$|[\s,.!?])',
  );
  static final _confused = _re(
    r"^(?:cioè\??|non ho capito|in che senso|eh\??|cosa\??|come scusa)$",
  );

  /// Reads one user sentence as feedback on the previous answer.
  /// [prevQuestion]/[prevAnswer]: the exchange just before; [cutOff]: the
  /// user talked over a long answer.
  Future<List<Learned>> observe(
    String text, {
    String? prevQuestion,
    String? prevAnswer,
    bool cutOff = false,
  }) async {
    await load();
    final t = text.trim();
    final out = <Learned>[];
    var changed = false;
    void nudge(void Function() f, String what) {
      f();
      changed = true;
      out.add(Learned('style', what));
    }

    if (cutOff) {
      style.cutOff++;
      // Three cut-offs in a row on long answers: shorter by herself.
      if (style.cutOff % 3 == 0 && style.length > -2) {
        nudge(
          () => style.length = max(-3, style.length - 0.5),
          'risposte più brevi (mi interrompi spesso)',
        );
      } else {
        changed = true;
      }
    }
    if (_shorter.hasMatch(t)) {
      nudge(() => style.length = max(-3, style.length - 1), 'più brevi');
    } else if (_longer.hasMatch(t)) {
      nudge(() => style.length = min(3, style.length + 1), 'più dettagliate');
    }
    if (_formal.hasMatch(t)) nudge(() => style.address = 'lei', 'del lei');
    if (_informal.hasMatch(t)) nudge(() => style.address = 'tu', 'del tu');
    if (_lessHumor.hasMatch(t)) {
      nudge(() => style.humor = max(0, style.humor - 1), 'meno ironia');
    } else if (_moreHumor.hasMatch(t)) {
      nudge(() => style.humor = min(2, style.humor + 0.7), 'più ironia');
    }
    final nick = _nick.firstMatch(t);
    if (nick != null) {
      final n = nick.group(1)!;
      nudge(
        () => style.nickname = n[0].toUpperCase() + n.substring(1),
        'ti chiamo ${n[0].toUpperCase()}${n.substring(1)}',
      );
    }

    final rule =
        _rule.firstMatch(t)?.group(1) ?? _never.firstMatch(t)?.group(1);
    if (rule != null) {
      _addLesson(Lesson(rule: _clean(rule), at: _now(), weight: 2));
      changed = true;
      out.add(Learned('lesson', _clean(rule)));
    } else if (prevQuestion != null &&
        prevAnswer != null &&
        prevAnswer.isNotEmpty &&
        _correction.hasMatch(t)) {
      final a = prevAnswer.length > 140
          ? '${prevAnswer.substring(0, 140)}…'
          : prevAnswer;
      _addLesson(
        Lesson(
          when: prevQuestion,
          rule:
              'a una domanda così avevi risposto «$a» e l\'utente ti ha '
              'corretta: «$t». Tienine conto',
          at: _now(),
        ),
      );
      changed = true;
      out.add(Learned('correction', t));
    } else if (_praise.hasMatch(t)) {
      // The lessons near the praised answer were right: stronger.
      if (prevQuestion != null) {
        for (final l in relevant(prevQuestion)) {
          l
            ..weight = min(5, l.weight + 0.5)
            ..hits += 1;
        }
      }
      changed = true;
      out.add(const Learned('praise', ''));
    } else if (_confused.hasMatch(t) && prevAnswer != null) {
      _addLesson(
        Lesson(
          rule:
              'spiega in modo più semplice e concreto, con un esempio se serve',
          at: _now(),
          weight: 0.6,
        ),
      );
      changed = true;
    }
    if (changed) await save();
    return out;
  }

  static String _clean(String s) => s.trim().replaceAll(RegExp(r'[.!]+$'), '');

  void _addLesson(Lesson l) {
    // Same idea again: reinforce instead of duplicating.
    for (final o in lessons) {
      if (o.global == l.global &&
          similarity(o.rule, l.rule) > 0.75 &&
          (l.global || similarity(o.when, l.when) > 0.6)) {
        o
          ..weight = min(5, o.weight + 0.8)
          ..at = l.at;
        return;
      }
    }
    lessons.add(l);
    if (lessons.length > maxLessons) {
      lessons.sort((a, b) => b.weight.compareTo(a.weight));
      lessons = lessons.take(maxLessons).toList();
    }
  }

  /// A lesson found by reflecting at rest (see ReflectJob).
  Future<void> learnLesson(String when, String rule) async {
    await load();
    _addLesson(Lesson(when: when, rule: _clean(rule), at: _now(), weight: 1.2));
    await save();
  }

  /// Lessons for [question]: the global rules and the closest specific
  /// ones, strongest first.
  List<Lesson> relevant(String question, {int max = 5}) {
    final scored = <(Lesson, double)>[];
    final q = trigrams(question);
    for (final l in lessons) {
      if (l.global) {
        scored.add((l, 1 + l.weight));
      } else {
        final s = cosine(q, trigrams(l.when));
        if (s >= 0.45) scored.add((l, s * (1 + l.weight)));
      }
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final s in scored.take(max)) s.$1];
  }

  /// Notes for the brain, for this [question].
  String notesFor(String question) {
    final parts = [
      ...style.notes(),
      for (final l in relevant(question))
        l.global ? 'regola imparata: ${l.rule}' : 'lezione: ${l.rule}',
    ];
    return parts.join('; ');
  }

  /// Once a day: unused lessons fade; very weak ones are dropped.
  Future<void> decay() async {
    await load();
    final now = _now();
    for (final l in lessons) {
      final days = now.difference(l.at).inDays;
      if (days > 0) l.weight *= pow(0.97, days).toDouble();
      l.at = now;
    }
    lessons.removeWhere((l) => l.weight < 0.2);
    await save();
  }

  Future<bool> forget(int index) async {
    await load();
    if (index < 0 || index >= lessons.length) return false;
    lessons.removeAt(index);
    await save();
    return true;
  }

  Future<void> resetStyle() async {
    style = StyleProfile();
    await save();
  }

  // ---- Learned hours ------------------------------------------------------

  static const hoursKey = 'adapt:hours';
  Map<String, List<int>> _hours = {};
  bool _hoursLoaded = false;

  /// Notes the time of each request: the first of the day says when the
  /// user is really up, the last when the evening ends.
  Future<void> noteActivity(DateTime t) async {
    if (!_hoursLoaded) {
      _hoursLoaded = true;
      try {
        final raw = await store.recall(hoursKey);
        if (raw != null) {
          _hours = {
            for (final e in (jsonDecode(raw) as Map).entries)
              '${e.key}': [for (final v in e.value as List) (v as num).toInt()],
          };
        }
      } catch (_) {}
    }
    // Before 4 in the morning it still counts as the evening before.
    final d = t.hour < 4 ? t.subtract(const Duration(hours: 4)) : t;
    final key = '${d.year}-${d.month}-${d.day}';
    final m = t.hour * 60 + t.minute + (t.hour < 4 ? 24 * 60 : 0);
    final day = _hours[key];
    final changed = day == null || m < day[0] || m > day[1];
    _hours[key] = day == null ? [m, m] : [min(day[0], m), max(day[1], m)];
    if (!changed) return;
    if (_hours.length > 21) {
      final keys = _hours.keys.toList()
        ..sort((a, b) => _dayOf(a).compareTo(_dayOf(b)));
      for (final k in keys.take(_hours.length - 21)) {
        _hours.remove(k);
      }
    }
    await store.remember(hoursKey, jsonEncode(_hours));
  }

  static DateTime _dayOf(String k) {
    final p = k.split('-').map(int.parse).toList();
    return DateTime(p[0], p[1], p[2]);
  }

  static int? _median(List<int> v) {
    if (v.length < 5) return null;
    final s = [...v]..sort();
    return s[s.length ~/ 2];
  }

  /// The hour for the good morning: when the user usually first talks to
  /// Aura (5 days at least), between 5 and 11. Null = keep the default.
  int? get morningHour {
    final m = _median([for (final d in _hours.values) d[0]]);
    return m == null ? null : (m ~/ 60).clamp(5, 11);
  }

  /// The hour for the evening summary: an hour before the usual last
  /// request, between 18 and 23.
  int? get eveningHour {
    final m = _median([for (final d in _hours.values) d[1]]);
    return m == null ? null : (m ~/ 60 - 1).clamp(18, 23);
  }

  /// "Cosa hai imparato?" in words.
  String describe() {
    final s = style.notes();
    final l = [...lessons]..sort((a, b) => b.weight.compareTo(a.weight));
    if (s.isEmpty && l.isEmpty) {
      return 'non ho ancora imparato niente di particolare';
    }
    return [
      if (s.isNotEmpty) 'stile: ${s.join(', ')}',
      for (final x in l.take(6))
        x.global
            ? 'regola: ${x.rule}'
            : 'su «${x.when}»: ${x.rule.split('. ').last}',
    ].join(' | ');
  }
}
