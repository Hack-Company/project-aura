import 'dart:convert';

import '../ports.dart';
import '../reminders.dart';

/// Focus sessions: work blocks and breaks, said aloud by Aura when due
/// (they are timers in [Reminders], so they survive a restart).
class Pomodoro {
  Pomodoro(this.reminders, {DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final Reminders reminders;
  final DateTime Function() _now;
  static const tag = 'Pomodoro';
  static const planKey = 'pomodoro:plan';

  Future<String> start({int work = 25, int rest = 5, int rounds = 4}) async {
    await stop();
    work = work.clamp(5, 120);
    rest = rest.clamp(1, 60);
    rounds = rounds.clamp(1, 8);
    var at = _now();
    await reminders.memory.remember(
      planKey,
      jsonEncode({
        'start': at.toIso8601String(),
        'work': work,
        'rest': rest,
        'rounds': rounds,
      }),
    );
    for (var r = 1; r <= rounds; r++) {
      at = at.add(Duration(minutes: work));
      await reminders.add(
        at,
        r == rounds
            ? '$tag finito: $rounds blocchi completati. Bel lavoro.'
            : '$tag: pausa di $rest minuti, blocco $r di $rounds fatto.',
        timer: true,
      );
      if (r == rounds) break;
      at = at.add(Duration(minutes: rest));
      await reminders.add(
        at,
        '$tag: si riparte, blocco ${r + 1} di $rounds.',
        timer: true,
      );
    }
    return 'pomodoro avviato: $rounds blocchi da $work minuti con pause da '
        '$rest; fine alle ${_hm(at)}';
  }

  Future<String> stop() async {
    await reminders.memory.forget(planKey);
    var n = 0;
    for (final p in await reminders.pending()) {
      if (p.text.startsWith(tag)) {
        await reminders.memory.forget(p.key);
        n++;
      }
    }
    return n == 0 ? 'nessun pomodoro in corso' : 'pomodoro fermato';
  }

  /// Where the session is now: work or break, which block, time left in
  /// this phase and its length. Null with no session.
  Future<({bool rest, int round, int rounds, Duration left, Duration length})?>
  current() async {
    final raw = await reminders.memory.recall(planKey);
    if (raw == null) return null;
    final Map<String, Object?> p;
    try {
      p = (jsonDecode(raw) as Map).cast();
    } catch (_) {
      return null;
    }
    final start = DateTime.tryParse('${p['start']}');
    if (start == null) return null;
    final work = Duration(minutes: _int(p['work'], 25));
    final rest = Duration(minutes: _int(p['rest'], 5));
    final rounds = _int(p['rounds'], 4);
    var t = start;
    final now = _now();
    for (var r = 1; r <= rounds; r++) {
      t = t.add(work);
      if (now.isBefore(t)) {
        return (
          rest: false,
          round: r,
          rounds: rounds,
          left: t.difference(now),
          length: work,
        );
      }
      if (r == rounds) break;
      t = t.add(rest);
      if (now.isBefore(t)) {
        return (
          rest: true,
          round: r,
          rounds: rounds,
          left: t.difference(now),
          length: rest,
        );
      }
    }
    await reminders.memory.forget(planKey);
    return null;
  }

  Future<String> status() async {
    final next = (await reminders.pending())
        .where((p) => p.text.startsWith(tag))
        .toList();
    if (next.isEmpty) return 'nessun pomodoro in corso';
    final left = next.first.at.difference(_now()).inMinutes + 1;
    return 'prossimo avviso tra $left minuti: ${next.first.text}';
  }

  static String _hm(DateTime t) =>
      '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'pomodoro',
      description:
          'Sessione di concentrazione a blocchi (tecnica del pomodoro): '
          'avvia, ferma o dice a che punto è. Aura avvisa a voce le pause.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'azione': {
            'type': 'string',
            'enum': ['avvia', 'ferma', 'stato'],
          },
          'minuti_lavoro': {'type': 'integer', 'description': 'di solito 25'},
          'minuti_pausa': {'type': 'integer', 'description': 'di solito 5'},
          'blocchi': {'type': 'integer', 'description': 'di solito 4'},
        },
        'required': ['azione'],
      },
      run: (i) async => switch ('${i['azione']}') {
        'ferma' => stop(),
        'stato' => status(),
        _ => start(
          work: _int(i['minuti_lavoro'], 25),
          rest: _int(i['minuti_pausa'], 5),
          rounds: _int(i['blocchi'], 4),
        ),
      },
    ),
  ];

  static int _int(Object? v, int d) =>
      v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? d;
}
