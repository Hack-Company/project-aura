/// Voice routines ("modalità lavoro"): a named list of steps, each one an
/// existing Aura action with its value, saved on the device and run with
/// one sentence.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';

class Routines {
  Routines(this._memory, this._tools, {Future<void> Function(bool on)? quiet})
    : _quiet = quiet ?? ((_) async {});

  final MemoryStore _memory;

  /// The actions a step can use, looked up when the routine runs.
  final List<AuraTool> Function() _tools;
  final Future<void> Function(bool on) _quiet;

  static const _prefix = 'routine:';

  static String _key(String name) =>
      '$_prefix${name.trim().toLowerCase().replaceFirst(RegExp(r'^modalit[àa] '), '')}';

  Future<String> save(String name, List<String> steps) async {
    if (name.trim().isEmpty || steps.isEmpty) return 'mancano nome o passi';
    await _memory.remember(_key(name), jsonEncode(steps));
    return 'routine "$name" salvata con ${steps.length} passi';
  }

  Future<List<String>> names() async => [
    for (final k in (await _memory.all()).keys)
      if (k.startsWith(_prefix)) k.substring(_prefix.length),
  ];

  /// The steps of [name], or empty when there is no such routine.
  Future<List<String>> steps(String name) async {
    final raw = await _memory.recall(_key(name));
    if (raw == null) return const [];
    return (jsonDecode(raw) as List).map((s) => '$s').toList();
  }

  Future<void> remove(String name) async {
    await _memory.forget(_key(name));
    await _memory.forget(_atKey(name));
  }

  // ---- Running by itself at a time ---------------------------------------

  static String _atKey(String name) =>
      'routine-at:${_key(name).substring(_prefix.length)}';

  /// When [name] runs by itself: time and weekdays (1 = Monday), or null.
  Future<RoutineTime?> when(String name) async =>
      RoutineTime.parse(await _memory.recall(_atKey(name)));

  Future<void> setWhen(String name, RoutineTime? t) async => t == null
      ? _memory.forget(_atKey(name))
      : _memory.remember(_atKey(name), t.toString());

  Timer? _clock;
  final _lastRun = <String, String>{};

  /// What a routine that ran by itself did, for a notice.
  void Function(String name, String result)? onAutoRun;

  /// Checks every 30 s which routines are due.
  void startClock() {
    _clock ??= Timer.periodic(const Duration(seconds: 30), (_) => tick());
  }

  void stopClock() {
    _clock?.cancel();
    _clock = null;
  }

  /// Runs the routines due at [now] (once per minute each).
  Future<void> tick([DateTime? now]) async {
    final t = now ?? DateTime.now();
    final stamp = '${t.year}-${t.month}-${t.day} ${t.hour}:${t.minute}';
    for (final n in await names()) {
      final w = await when(n);
      if (w == null || !w.matches(t) || _lastRun[n] == stamp) continue;
      _lastRun[n] = stamp;
      final r = await run(n);
      onAutoRun?.call(n, r);
    }
  }

  /// Runs each step ("azione: valore") and reports what happened.
  Future<String> run(String name) async {
    final raw = await _memory.recall(_key(name));
    if (raw == null) {
      final all = await names();
      return 'non conosco la routine "$name"'
          '${all.isEmpty ? '' : '; ho: ${all.join(', ')}'}';
    }
    final steps = (jsonDecode(raw) as List).map((s) => '$s').toList();
    final tools = {for (final t in _tools()) t.name: t};
    final done = <String>[];
    for (final step in steps) {
      final i = step.indexOf(':');
      final action = (i < 0 ? step : step.substring(0, i)).trim();
      final value = i < 0 ? '' : step.substring(i + 1).trim();
      if (action == 'non_disturbare') {
        final on = !RegExp(r'^(off|no|spento|disattiva)').hasMatch(value);
        await _quiet(on);
        done.add('non disturbare ${on ? 'attivo' : 'spento'}');
        continue;
      }
      final tool = tools[action];
      if (tool == null) {
        done.add('$action: azione sconosciuta');
        continue;
      }
      final required = (tool.inputSchema['required'] as List?)?.cast<String>();
      final input = <String, Object?>{
        if (required != null && required.isNotEmpty)
          required.first: int.tryParse(value) ?? value,
      };
      try {
        done.add(await tool.run(input));
      } catch (e) {
        done.add('$action: non riuscito');
      }
    }
    return done.join('; ');
  }

  /// Windows' own "notifications from apps" switch.
  static Future<bool> setWindowsNotifications(bool on) async {
    if (!Platform.isWindows) return false;
    final r = await Process.run('reg.exe', [
      'add',
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\PushNotifications',
      '/v',
      'ToastEnabled',
      '/t',
      'REG_DWORD',
      '/d',
      on ? '1' : '0',
      '/f',
    ]);
    return r.exitCode == 0;
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'crea_routine',
      description:
          'Crea o sostituisce una routine a voce (es. "lavoro"). Ogni passo '
          'è "azione: valore" con le azioni che conosci, es. '
          '"apri_app: Outlook", "apri_sito: github.com", "media: play_pausa", '
          '"imposta_volume: 30", "non_disturbare: on".',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string'},
          'passi': {
            'type': 'array',
            'items': {'type': 'string'},
          },
        },
        'required': ['nome', 'passi'],
      },
      run: (i) => save('${i['nome'] ?? ''}', [
        for (final s in (i['passi'] as List?) ?? const []) '$s',
      ]),
    ),
    FunctionTool(
      name: 'orario_routine',
      description:
          "Fa partire da sola una routine a un'ora, es. \"la routine mattina "
          "ogni giorno feriale alle 8\". Con ora vuota toglie l'orario.",
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string'},
          'ora': {'type': 'string', 'description': 'HH:MM, vuota per togliere'},
          'giorni': {
            'type': 'string',
            'description': 'ogni giorno, feriali, weekend, o es. lun,mer,ven',
          },
        },
        'required': ['nome'],
      },
      run: (i) async {
        final name = '${i['nome'] ?? ''}';
        if ((await steps(name)).isEmpty) {
          return 'non conosco la routine "$name"';
        }
        final m = RegExp(
          r'(\d{1,2})[:.](\d{2})',
        ).firstMatch('${i['ora'] ?? ''}');
        if (m == null) {
          await setWhen(name, null);
          return 'la routine "$name" non parte più da sola';
        }
        final g = '${i['giorni'] ?? 'ogni giorno'}'.toLowerCase();
        const names = ['lun', 'mar', 'mer', 'gio', 'ven', 'sab', 'dom'];
        final days = g.contains('feriali')
            ? {1, 2, 3, 4, 5}
            : g.contains('weekend') || g.contains('fine settimana')
            ? {6, 7}
            : {
                for (var d = 0; d < 7; d++)
                  if (g.contains(names[d])) d + 1,
              };
        final t = RoutineTime(
          int.parse(m[1]!).clamp(0, 23),
          int.parse(m[2]!).clamp(0, 59),
          days.isEmpty ? {1, 2, 3, 4, 5, 6, 7} : days,
        );
        await setWhen(name, t);
        return 'la routine "$name" partirà da sola ${t.spoken}';
      },
    ),
    FunctionTool(
      name: 'elimina_routine',
      description: 'Cancella una routine salvata. Chiedi prima conferma.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string'},
        },
        'required': ['nome'],
      },
      run: (i) async {
        final name = '${i['nome'] ?? ''}';
        if ((await steps(name)).isEmpty) {
          return 'non conosco la routine "$name"';
        }
        await remove(name);
        return 'routine "$name" cancellata';
      },
    ),
    FunctionTool(
      name: 'avvia_routine',
      description:
          'Esegue una routine salvata, es. quando l\'utente dice '
          '"modalità lavoro".',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string'},
        },
        'required': ['nome'],
      },
      run: (i) => run('${i['nome'] ?? ''}'),
    ),
    FunctionTool(
      name: 'non_disturbare',
      description:
          'Attiva o spegne il non disturbare: Aura tiene da parte gli '
          'avvisi e Windows silenzia le notifiche.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'attivo': {'type': 'boolean'},
        },
        'required': ['attivo'],
      },
      run: (i) async {
        final on = i['attivo'] != false && '${i['attivo']}' != 'false';
        await _quiet(on);
        return on ? 'non disturbare attivo' : 'non disturbare spento';
      },
    ),
  ];
}

/// "08:30 on weekdays": when a routine runs by itself.
class RoutineTime {
  const RoutineTime(this.hour, this.minute, this.days);
  final int hour, minute;

  /// Weekdays, 1 = Monday ... 7 = Sunday.
  final Set<int> days;

  bool matches(DateTime t) =>
      t.hour == hour && t.minute == minute && days.contains(t.weekday);

  static RoutineTime? parse(String? s) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})\|([1-7]*)$').firstMatch(s ?? '');
    if (m == null) return null;
    return RoutineTime(int.parse(m[1]!), int.parse(m[2]!), {
      for (final c in m[3]!.split('')) int.parse(c),
    });
  }

  @override
  String toString() =>
      '$hour:${minute.toString().padLeft(2, '0')}|${(days.toList()..sort()).join()}';

  String get spoken {
    const names = ['lun', 'mar', 'mer', 'gio', 'ven', 'sab', 'dom'];
    final d = days.length == 7
        ? 'ogni giorno'
        : days.length == 5 && !days.contains(6) && !days.contains(7)
        ? 'nei giorni feriali'
        : (days.toList()..sort()).map((x) => names[x - 1]).join(', ');
    return 'alle $hour:${minute.toString().padLeft(2, '0')} $d';
  }
}
