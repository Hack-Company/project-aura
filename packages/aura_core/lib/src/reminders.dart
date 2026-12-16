/// Timers and reminders kept by Aura herself: she says them when they are
/// due (no system app, works with the screen off while the app runs).
library;

import 'dart:convert';

import 'ports.dart';

class Reminders {
  Reminders(this.memory, {Clock? clock}) : clock = clock ?? const SystemClock();
  final MemoryStore memory;
  final Clock clock;
  static const prefix = 'reminder:';
  int _seq = 0;

  Future<void> add(DateTime at, String text, {bool timer = false}) async {
    final key = '$prefix${at.millisecondsSinceEpoch}-${_seq++}';
    await memory.remember(key, jsonEncode({'text': text, 'timer': timer}));
  }

  /// Cancels one (its key from [pending]).
  Future<void> cancel(String key) async {
    if (key.startsWith(prefix)) await memory.forget(key);
  }

  /// Pending ones, soonest first.
  Future<List<({String key, DateTime at, String text, bool timer})>>
      pending() async {
    final all = await memory.all();
    final out = <({String key, DateTime at, String text, bool timer})>[];
    for (final e in all.entries) {
      if (!e.key.startsWith(prefix)) continue;
      final ms = int.tryParse(e.key.substring(prefix.length).split('-').first);
      if (ms == null) continue;
      Map<String, Object?> v;
      try {
        v = (jsonDecode(e.value) as Map).cast<String, Object?>();
      } catch (_) {
        v = {'text': e.value};
      }
      out.add((
        key: e.key,
        at: DateTime.fromMillisecondsSinceEpoch(ms),
        text: '${v['text'] ?? ''}',
        timer: v['timer'] == true,
      ));
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out;
  }

  /// Removes and returns the ones whose time has come.
  Future<List<({String key, DateTime at, String text, bool timer})>>
      takeDue() async {
    final now = clock.now();
    final due = [
      for (final r in await pending())
        if (!r.at.isAfter(now)) r,
    ];
    for (final r in due) {
      await memory.forget(r.key);
    }
    return due;
  }

  static String _span(int s) {
    if (s < 60) return '$s secondi';
    final m = s ~/ 60, r = s % 60;
    final mins = m == 1 ? '1 minuto' : '$m minuti';
    if (m >= 60) {
      final h = m ~/ 60, mm = m % 60;
      final hours = h == 1 ? "un'ora" : '$h ore';
      return mm == 0 ? hours : '$hours e $mm minuti';
    }
    return r == 0 ? mins : '$mins e $r secondi';
  }

  late final List<AuraTool> tools = [
    FunctionTool(
      name: 'timer',
      description: 'Avvia un timer: quando scade lo dici tu all\'utente. '
          'Per "tra X minuti", conti alla rovescia, cotture, pause.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'secondi': {'type': 'integer', 'description': 'Durata in secondi.'},
          'etichetta': {
            'type': 'string',
            'description': 'A cosa serve, es. "pasta". Facoltativo.',
          },
        },
        'required': ['secondi'],
      },
      run: (i) async {
        final s = (i['secondi'] as num?)?.toInt() ?? 0;
        if (s <= 0) return 'durata non valida';
        var label = '${i['etichetta'] ?? ''}'.trim();
        // Small models fill the label with filler words.
        if (RegExp(r'^(il |un )?(timer|tempo|conto alla rovescia|minuti?)$',
                caseSensitive: false)
            .hasMatch(label)) {
          label = '';
        }
        final at = clock.now().add(Duration(seconds: s));
        await add(
          at,
          label.isEmpty ? 'Il timer è finito.' : 'Il timer $label è finito.',
          timer: true,
        );
        final hm = '${at.hour.toString().padLeft(2, '0')}:'
            '${at.minute.toString().padLeft(2, '0')}';
        return 'fatto: timer di ${_span(s)} avviato, scade alle $hm. '
            'Confermalo in una frase breve.';
      },
    ),
    FunctionTool(
      name: 'promemoria',
      description: 'Ricorda qualcosa all\'utente a un\'ora precisa: lo dici tu '
          'a voce quando arriva il momento.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'quando': {
            'type': 'string',
            'description': 'Data e ora locali, formato AAAA-MM-GGTHH:MM.',
          },
          'testo': {
            'type': 'string',
            'description': 'Cosa dire, rivolto all\'utente, es. "chiama tua '
                'madre".',
          },
        },
        'required': ['quando', 'testo'],
      },
      run: (i) async {
        final at = DateTime.tryParse('${i['quando']}');
        if (at == null) return 'data non valida';
        if (at.isBefore(clock.now())) return 'quel momento è già passato';
        await add(at, '${i['testo']}');
        return 'promemoria salvato';
      },
    ),
    FunctionTool(
      name: 'elenca_promemoria',
      description: 'Timer e promemoria ancora in attesa.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) async {
        final p = await pending();
        if (p.isEmpty) return 'nessuno';
        return p
            .map((r) => '${r.at.toIso8601String().substring(0, 16)} ${r.text}')
            .join('; ');
      },
    ),
  ];
}
