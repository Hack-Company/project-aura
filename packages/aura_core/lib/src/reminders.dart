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

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// "oggi alle 07:00", "domani alle 08:30", "il 24/12 alle 09:00".
  static String when(DateTime at, DateTime now) {
    final hm = 'alle ${_two(at.hour)}:${_two(at.minute)}';
    final d = DateTime(
      at.year,
      at.month,
      at.day,
    ).difference(DateTime(now.year, now.month, now.day)).inDays;
    if (d == 0) return 'oggi $hm';
    if (d == 1) return 'domani $hm';
    return 'il ${_two(at.day)}/${_two(at.month)} $hm';
  }

  /// A time the user gave: a full date-time, or just "07:00" / "7" for
  /// the next time the clock shows it.
  DateTime? parseWhen(String s) {
    final t = s.trim();
    final full = DateTime.tryParse(t);
    if (full != null) return full;
    final m = RegExp(r'^(\d{1,2})(?:[:.](\d{2}))?$').firstMatch(t);
    if (m == null) return null;
    final h = int.parse(m[1]!), mi = int.parse(m[2] ?? '0');
    if (h > 23 || mi > 59) return null;
    final now = clock.now();
    var at = DateTime(now.year, now.month, now.day, h, mi);
    if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
    return at;
  }

  /// The pending one whose text holds [search] (the soonest), if any.
  Future<({String key, DateTime at, String text, bool timer})?> find(
    String search,
  ) async {
    final q = search.trim().toLowerCase().replaceAll('"', '');
    if (q.isEmpty) return null;
    for (final r in await pending()) {
      if (r.text.toLowerCase().contains(q)) return r;
    }
    return null;
  }

  /// Changes one: new text, text added to it, or a new time. Returns the
  /// result as said to the user.
  Future<String> change(
    String search, {
    String? text,
    String? append,
    DateTime? at,
  }) async {
    final r = await find(search);
    if (r == null) return 'non trovo un promemoria con "$search"';
    var t = (text?.trim().isNotEmpty ?? false) ? text!.trim() : r.text;
    if (append != null && append.trim().isNotEmpty) {
      t = '$t. ${append.trim()}';
    }
    await memory.forget(r.key);
    await add(at ?? r.at, t, timer: r.timer);
    return 'fatto: ${when(at ?? r.at, clock.now())}, "$t"';
  }

  late final List<AuraTool> tools = [
    FunctionTool(
      name: 'timer',
      description:
          'Avvia un timer: quando scade lo dici tu all\'utente. '
          'Per "tra X minuti", conti alla rovescia, cotture, pause.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'secondi': {'type': 'integer', 'description': 'Durata in secondi.'},
          'alle': {
            'type': 'string',
            'description': 'Orario di scadenza HH:MM, invece di secondi.',
          },
          'etichetta': {
            'type': 'string',
            'description': 'A cosa serve, es. "pasta". Facoltativo.',
          },
        },
      },
      run: (i) async {
        final alle = parseWhen('${i['alle'] ?? ''}');
        final s = alle != null
            ? alle.difference(clock.now()).inSeconds
            : (i['secondi'] as num?)?.toInt() ?? 0;
        if (s <= 0) return 'durata non valida';
        var label = '${i['etichetta'] ?? ''}'.trim();
        // Small models fill the label with filler words.
        if (RegExp(
          r'^(il |un )?(timer|tempo|conto alla rovescia|minuti?)$',
          caseSensitive: false,
        ).hasMatch(label)) {
          label = '';
        }
        final at = clock.now().add(Duration(seconds: s));
        await add(
          at,
          label.isEmpty ? 'Il timer è finito.' : 'Il timer $label è finito.',
          timer: true,
        );
        final hm =
            '${at.hour.toString().padLeft(2, '0')}:'
            '${at.minute.toString().padLeft(2, '0')}';
        return 'fatto: timer${label.isEmpty ? '' : ' "$label"'} di ${_span(s)} '
            'avviato, scade alle $hm. Confermalo in una frase breve con '
            "l'orario.";
      },
    ),
    FunctionTool(
      name: 'promemoria',
      description:
          'Ricorda qualcosa all\'utente a un\'ora precisa: lo dici tu '
          'a voce quando arriva il momento.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'quando': {
            'type': 'string',
            'description':
                'Data e ora locali, AAAA-MM-GGTHH:MM, oppure '
                "solo HH:MM per la prossima volta che arriva quell'ora.",
          },
          'testo': {
            'type': 'string',
            'description':
                'Cosa dire, rivolto all\'utente, es. "chiama tua '
                'madre".',
          },
        },
        'required': ['quando', 'testo'],
      },
      run: (i) async {
        final at = parseWhen('${i['quando']}');
        if (at == null) return 'data non valida';
        if (at.isBefore(clock.now())) return 'quel momento è già passato';
        final text = '${i['testo']}'.trim();
        await add(at, text);
        return 'fatto: promemoria ${when(at, clock.now())}, "$text". '
            "Confermalo dicendo l'orario e il testo.";
      },
    ),
    FunctionTool(
      name: 'elenca_promemoria',
      description: 'Timer e promemoria ancora in attesa.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) async {
        final p = await pending();
        if (p.isEmpty) return 'nessuno';
        final now = clock.now();
        return [
          for (final r in p)
            '${when(r.at, now)} ${r.timer ? 'timer' : 'promemoria'}: '
                '${r.text}',
        ].join('; ');
      },
    ),
    FunctionTool(
      name: 'modifica_promemoria',
      description:
          'Cambia un promemoria, timer o sveglia già impostato: '
          'aggiunge testo alla sua nota ("alla nota X aggiungi Y"), ne '
          'riscrive il testo o lo sposta a un altro orario.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'cerca': {
            'type': 'string',
            'description': 'Una parola del promemoria da cambiare.',
          },
          'aggiungi': {
            'type': 'string',
            'description': 'Testo da aggiungere alla nota.',
          },
          'testo': {'type': 'string', 'description': 'Nuovo testo intero.'},
          'quando': {
            'type': 'string',
            'description': 'Nuovo orario: AAAA-MM-GGTHH:MM oppure HH:MM.',
          },
        },
        'required': ['cerca'],
      },
      run: (i) async {
        DateTime? at;
        final w = '${i['quando'] ?? ''}'.trim();
        if (w.isNotEmpty) {
          at = parseWhen(w);
          if (at == null) return 'orario non valido';
        }
        return change(
          '${i['cerca'] ?? ''}',
          text: i['testo'] as String?,
          append: i['aggiungi'] as String?,
          at: at,
        );
      },
    ),
    FunctionTool(
      name: 'cancella_promemoria',
      description: 'Toglie un promemoria, timer o sveglia in attesa.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'cerca': {
            'type': 'string',
            'description': 'Una parola del promemoria da togliere.',
          },
        },
        'required': ['cerca'],
      },
      run: (i) async {
        final r = await find('${i['cerca'] ?? ''}');
        if (r == null) return 'non trovo un promemoria con "${i['cerca']}"';
        await memory.forget(r.key);
        return 'tolto: ${when(r.at, clock.now())}, "${r.text}"';
      },
    ),
  ];
}
