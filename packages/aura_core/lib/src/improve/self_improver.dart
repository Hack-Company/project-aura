import 'adaptation.dart';
import 'dart:async';
import 'dart:convert';

import '../models.dart';
import '../ports.dart';
import 'experience.dart';
import 'route_learner.dart';
import 'text_sim.dart';

/// Whether the computer is free enough for Aura to work on herself: the
/// user away for a while, low CPU, on mains power. The app implements it
/// (Windows idle time and load); tests fake it.
abstract interface class IdleGate {
  Future<bool> free();
}

/// Lets a job stop at once when the user comes back.
class WorkToken {
  bool _stopped = false;
  bool get stopped => _stopped;
  void stop() => _stopped = true;
}

/// One kind of work done at rest, in short slices.
abstract interface class ImprovementJob {
  /// Stable id (for the schedule and the stats).
  String get id;

  /// How often it is worth running.
  Duration get every;

  /// Does a slice of work; returns counters for "Mentre riposavo"
  /// (label -> how many), empty when there was nothing to do.
  Future<Map<String, int>> run(WorkToken token);
}

/// Aura working on herself while the PC is free: reviewing her answers,
/// learning which action fits which phrase, tidying memories, tuning her
/// brain and finding routines. Never while the user is busy, and it can be
/// switched off in the settings.
class SelfImprover {
  SelfImprover({
    required this.store,
    required this.gate,
    required this.jobs,
    this.clock = const SystemClock(),
    this.tick = const Duration(minutes: 1),
  });

  final MemoryStore store;
  final IdleGate gate;
  final List<ImprovementJob> jobs;
  final Clock clock;
  final Duration tick;

  static const enabledKey = 'improve:enabled';
  static const statsKey = 'improve:stats';
  static const lastKey = 'improve:last:';

  Timer? _timer;
  bool _busy = false;
  WorkToken? _token;

  /// Called after each slice with the updated totals.
  void Function(Map<String, int> stats)? onStats;

  Future<bool> get enabled async => await store.recall(enabledKey) != 'false';

  Future<void> setEnabled(bool on) async {
    await store.remember(enabledKey, '$on');
    if (!on) _token?.stop();
  }

  void start() {
    _timer ??= Timer.periodic(tick, (_) => runOnce());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _token?.stop();
  }

  /// The user is back: whatever is running stops now.
  void interrupt() => _token?.stop();

  Future<Map<String, int>> stats() async {
    final raw = await store.recall(statsKey);
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map).map(
        (k, v) => MapEntry('$k', (v as num).toInt()),
      );
    } catch (_) {
      return {};
    }
  }

  /// Runs the most overdue job, if the PC is free. Returns its id.
  Future<String?> runOnce() async {
    if (_busy || !await enabled) return null;
    _busy = true;
    try {
      if (!await gate.free()) return null;
      final now = clock.now();
      ImprovementJob? due;
      DateTime? dueLast;
      for (final j in jobs) {
        final last = DateTime.tryParse(
          await store.recall('$lastKey${j.id}') ?? '',
        );
        if (last != null && now.difference(last) < j.every) continue;
        if (due == null || (last ?? DateTime(2000)).isBefore(dueLast!)) {
          due = j;
          dueLast = last ?? DateTime(2000);
        }
      }
      if (due == null) return null;
      final token = _token = WorkToken();
      // Watches the PC while the job runs: the user back = stop.
      final watch = Timer.periodic(const Duration(seconds: 3), (_) async {
        if (!await gate.free()) token.stop();
      });
      Map<String, int> got;
      try {
        got = await due.run(token);
      } catch (e) {
        got = const {};
      } finally {
        watch.cancel();
      }
      if (!token.stopped) {
        await store.remember('$lastKey${due.id}', now.toIso8601String());
      }
      if (got.isNotEmpty) {
        final s = await stats();
        got.forEach((k, v) => s[k] = (s[k] ?? 0) + v);
        await store.remember(statsKey, jsonEncode(s));
        onStats?.call(s);
      }
      return due.id;
    } finally {
      _busy = false;
    }
  }
}

/// Reviews the answers of the last days: marks the ones that went wrong
/// (the user corrected or repeated) and learns, from the good ones, which
/// action fits which phrase. With [judge] (the local brain) it also asks
/// itself whether each answer really answered.
class ReviewJob implements ImprovementJob {
  ReviewJob(
    this.log,
    this.store, {
    this.judge,
    this.clock = const SystemClock(),
  });

  final ExperienceLog log;
  final MemoryStore store;
  final LlmClient? judge;
  final Clock clock;
  static const routesKey = 'improve:routes';

  @override
  String get id => 'review';
  @override
  Duration get every => const Duration(minutes: 20);

  static final _correction = RegExp(
    r"^(no\b|non (ho detto|intendevo|è quello|era quello|hai capito)|sbagliat|ma no|ho detto|intendevo|non c'entra|hai sbagliato)",
    caseSensitive: false,
  );
  static final _failed = RegExp(
    r'(incartata|non ho capito|non riesco|non posso|non so)',
    caseSensitive: false,
  );

  /// Heuristic verdict from what happened next.
  static String verdictOf(Exchange e, Exchange? next) {
    if (_failed.hasMatch(e.answer) && e.tools.isEmpty) return 'bad';
    if (next != null && next.at.difference(e.at).inSeconds < 90) {
      if (_correction.hasMatch(next.question.trim())) return 'bad';
      if (similarity(next.question, e.question) > 0.8) return 'bad';
    }
    return 'good';
  }

  Future<bool?> _ask(Exchange e) async {
    final j = judge;
    if (j == null) return null;
    final out = StringBuffer();
    await for (final d
        in j
            .stream(
              LlmRequest(
                system:
                    'Sei un revisore severo. Rispondi solo SI o NO: la risposta '
                    'risponde davvero alla richiesta, senza inventare?',
                turns: [
                  Turn(
                    TurnRole.user,
                    'Richiesta: ${e.question}\nRisposta: ${e.answer}'
                    '${e.tools.isEmpty ? '' : '\nAzioni usate: ${e.tools.join(', ')}'}',
                    at: e.at,
                  ),
                ],
                maxTokens: 4,
              ),
            )
            .timeout(const Duration(seconds: 60))) {
      out.write(d.text);
    }
    final a = out.toString().trim().toUpperCase();
    if (a.startsWith('SI') || a.startsWith('SÌ')) return true;
    if (a.startsWith('NO')) return false;
    return null;
  }

  @override
  Future<Map<String, int>> run(WorkToken token) async {
    final all = await log.all();
    final routes = RouteLearner.fromJson(await store.recall(routesKey));
    final changed = <Exchange>[];
    var learned = 0;
    for (var i = 0; i < all.length && !token.stopped; i++) {
      final e = all[i];
      if (e.verdict != null) continue;
      // The latest exchange may still get a correction: wait for it.
      if (i == all.length - 1 &&
          clock.now().difference(e.at) < const Duration(minutes: 5)) {
        break;
      }
      var v = verdictOf(e, i + 1 < all.length ? all[i + 1] : null);
      if (v == 'good' && changed.length < 12) {
        try {
          if (await _ask(e) == false) v = 'bad';
        } catch (_) {}
      }
      e.verdict = v;
      changed.add(e);
      if (v == 'good' && e.tools.isNotEmpty) {
        if (routes.learn(e.question, e.tools.first)) learned++;
      }
    }
    if (changed.isEmpty) return const {};
    await log.update(changed, clock.now());
    await store.remember(routesKey, routes.toJson());
    return {
      'Risposte riviste': changed.length,
      if (learned > 0) 'Frasi imparate': learned,
    };
  }
}

/// Tidies the long-term memories: near-duplicate facts are merged, the
/// most recent wording kept.
class ConsolidateJob implements ImprovementJob {
  ConsolidateJob(this.store, {this.prefix = 'fact:'});
  final MemoryStore store;
  final String prefix;

  @override
  String get id => 'memories';
  @override
  Duration get every => const Duration(hours: 6);

  @override
  Future<Map<String, int>> run(WorkToken token) async {
    final all = await store.all();
    final keys = all.keys.where((k) => k.startsWith(prefix)).toList()
      ..sort((a, b) => b.compareTo(a)); // newest first
    final kept = <(String, Map<String, double>)>[];
    var merged = 0;
    for (final k in keys) {
      if (token.stopped) break;
      final v = trigrams(all[k]!);
      if (kept.any((x) => cosine(x.$2, v) > 0.9)) {
        await store.forget(k);
        merged++;
      } else {
        kept.add((k, v));
      }
    }
    return merged == 0 ? const {} : {'Ricordi riordinati': merged};
  }
}

/// Keeps the cloud brain's good answers as examples for the local one:
/// similar questions later get them next to the question.
class DistillJob implements ImprovementJob {
  DistillJob(this.log, this.store);
  final ExperienceLog log;
  final MemoryStore store;
  static const key = 'improve:exemplars';
  static const max = 120;

  @override
  String get id => 'distill';
  @override
  Duration get every => const Duration(hours: 1);

  static Future<List<(String, String)>> load(MemoryStore store) async {
    final raw = await store.recall(key);
    if (raw == null) return [];
    try {
      return [
        for (final e in jsonDecode(raw) as List)
          ('${(e as List)[0]}', '${e[1]}'),
      ];
    } catch (_) {
      return [];
    }
  }

  @override
  Future<Map<String, int>> run(WorkToken token) async {
    final have = await load(store);
    var added = 0;
    for (final e in await log.all()) {
      if (token.stopped) break;
      if (e.source != 'cloud' || e.verdict != 'good' || e.tools.isNotEmpty) {
        continue;
      }
      if (e.answer.length > 400 || e.question.length < 8) continue;
      if (have.any((x) => similarity(x.$1, e.question) > 0.85)) continue;
      have.add((e.question, e.answer));
      added++;
    }
    if (added == 0) return const {};
    if (have.length > max) have.removeRange(0, have.length - max);
    await store.remember(
      key,
      jsonEncode([
        for (final (q, a) in have) [q, a],
      ]),
    );
    return {'Esempi imparati dal cloud': added};
  }
}

/// Notices actions the user does together again and again (same actions,
/// minutes apart, on different days) and proposes saving them as a
/// routine, once.
class RoutineFinderJob implements ImprovementJob {
  RoutineFinderJob(this.log, this.store, {required this.propose});
  final ExperienceLog log;
  final MemoryStore store;

  /// Says the proposal to the user (a proactive line).
  final Future<void> Function(String text) propose;
  static const seenKey = 'improve:routines-proposed';

  @override
  String get id => 'routines';
  @override
  Duration get every => const Duration(hours: 12);

  /// Pairs of different actions within 15 minutes, counted once per day.
  static Map<(String, String), Set<String>> pairs(List<Exchange> all) {
    final out = <(String, String), Set<String>>{};
    final acts = [
      for (final e in all)
        if (e.verdict != 'bad')
          for (final t in e.tools)
            if (t != 'ricorda') (e.at, t, e.question),
    ];
    for (var i = 0; i < acts.length; i++) {
      for (var j = i + 1; j < acts.length; j++) {
        if (acts[j].$1.difference(acts[i].$1).inMinutes > 15) break;
        if (acts[j].$2 == acts[i].$2) continue;
        final d = acts[i].$1;
        (out[(acts[i].$2, acts[j].$2)] ??= {}).add(
          '${d.year}-${d.month}-${d.day}',
        );
      }
    }
    return out;
  }

  @override
  Future<Map<String, int>> run(WorkToken token) async {
    final all = await log.all();
    final seen = (await store.recall(seenKey) ?? '').split('|').toSet();
    for (final MapEntry(key: (a, b), value: days) in pairs(all).entries) {
      if (days.length < 3) continue;
      final id = '$a+$b';
      if (seen.contains(id)) continue;
      final firstA = all.lastWhere((e) => e.tools.contains(a)).question;
      final firstB = all.lastWhere((e) => e.tools.contains(b)).question;
      await propose(
        'Ho notato che spesso fai "$firstA" e poi "$firstB". Se vuoi li '
        'salvo come routine: dimmi "crea la routine" e dalle un nome.',
      );
      seen.add(id);
      await store.remember(seenKey, seen.join('|'));
      return {'Routine proposte': 1};
    }
    return const {};
  }
}

/// A brain configuration to compare ("10 azioni, temperatura 0.3").
abstract interface class TuningProbe {
  /// Variants to try; the first is the one in use.
  Future<List<String>> variants();

  /// Which action the brain picks for [question] with [variant] (without
  /// doing it), and how long it took.
  Future<(String?, int)> probe(String variant, String question);

  /// Puts [variant] in use.
  Future<void> apply(String variant);
}

/// Tries brain variants on the user's real past requests (whose right
/// action is known) and keeps the one that picks right most often, then
/// the fastest.
class TuneJob implements ImprovementJob {
  TuneJob(this.log, this.store, this.probe, {this.cases = 8});
  final ExperienceLog log;
  final MemoryStore store;
  final TuningProbe probe;
  final int cases;
  static const key = 'improve:variant';

  @override
  String get id => 'tune';
  @override
  Duration get every => const Duration(hours: 24);

  @override
  Future<Map<String, int>> run(WorkToken token) async {
    final bench = [
      for (final e in (await log.all()).reversed)
        if (e.verdict == 'good' && e.tools.isNotEmpty) e,
    ].take(cases).toList();
    if (bench.length < 4) return const {};
    final variants = await probe.variants();
    if (variants.length < 2) return const {};
    (String, int, int)? best; // variant, right, total ms
    for (final v in variants) {
      var right = 0, ms = 0;
      for (final c in bench) {
        if (token.stopped) return const {};
        final (tool, t) = await probe.probe(v, c.question);
        if (tool == c.tools.first) right++;
        ms += t;
      }
      if (best == null ||
          right > best.$2 ||
          (right == best.$2 && ms < best.$3 * 0.9)) {
        best = (v, right, ms);
      }
    }
    if (best == null) return const {};
    final current = await store.recall(key) ?? variants.first;
    if (best.$1 == current) return {'Prove del cervello': bench.length};
    await probe.apply(best.$1);
    await store.remember(key, best.$1);
    return {'Prove del cervello': bench.length, 'Regolazioni migliorate': 1};
  }
}

/// Evolving from mistakes: for each answer the review found wrong, Aura
/// asks herself (the local brain) what she should have done, and keeps the
/// answer as a lesson for similar questions (see [Adaptation]).
class ReflectJob implements ImprovementJob {
  ReflectJob(
    this.log,
    this.adapt, {
    required this.judge,
    this.clock = const SystemClock(),
    this.perRun = 5,
  });

  final ExperienceLog log;
  final Adaptation adapt;
  final LlmClient judge;
  final Clock clock;
  final int perRun;
  static const doneKey = 'improve:reflected';

  @override
  String get id => 'reflect';
  @override
  Duration get every => const Duration(minutes: 30);

  Future<String> _lesson(Exchange e, String? correction) async {
    final out = StringBuffer();
    await for (final d
        in judge
            .stream(
              LlmRequest(
                system:
                    'Sei la coscienza critica di un\'assistente vocale. Data '
                    'una richiesta e una risposta sbagliata, scrivi UNA sola '
                    'regola breve (massimo 20 parole, imperativo, in '
                    'italiano) per rispondere meglio la prossima volta a '
                    'richieste simili. Solo la regola, niente altro.',
                turns: [
                  Turn(
                    TurnRole.user,
                    'Richiesta: ${e.question}\nRisposta data: ${e.answer}'
                    '${correction == null ? '' : '\nCorrezione dell\'utente: $correction'}',
                    at: e.at,
                  ),
                ],
                maxTokens: 60,
              ),
            )
            .timeout(const Duration(seconds: 90))) {
      out.write(d.text);
    }
    final r = out.toString().trim().split('\n').first.trim();
    return r.replaceAll(RegExp(r'^(regola:|-|\*)\s*', caseSensitive: false), '');
  }

  @override
  Future<Map<String, int>> run(WorkToken token) async {
    final all = await log.all();
    final done = <String>{
      ...((await adapt.store.recall(doneKey)) ?? '').split('\n'),
    }..remove('');
    var n = 0;
    for (var i = 0; i < all.length && !token.stopped && n < perRun; i++) {
      final e = all[i];
      final key = '${e.at.toIso8601String()}|${e.question.hashCode}';
      if (e.verdict != 'bad' || done.contains(key)) continue;
      final next = i + 1 < all.length ? all[i + 1] : null;
      final correction =
          next != null && next.at.difference(e.at).inSeconds < 120
          ? next.question
          : null;
      try {
        final rule = await _lesson(e, correction);
        if (rule.length >= 8 && rule.length <= 220) {
          await adapt.learnLesson(e.question, rule);
          n++;
        }
      } catch (_) {
        break; // brain busy or gone: next time
      }
      done.add(key);
    }
    final keep = done.toList();
    await adapt.store.remember(
      doneKey,
      keep.skip(keep.length > 500 ? keep.length - 500 : 0).join('\n'),
    );
    return n == 0 ? const {} : {'Lezioni dagli errori': n};
  }
}
