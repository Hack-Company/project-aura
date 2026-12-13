import 'dart:convert';

import '../ports.dart';

/// Reminders tied to a situation instead of a time: "quando apro Excel
/// ricordami di aggiornare il budget", "quando mi scrive Marco dimmi di
/// chiedergli dei biglietti". Said once, when the situation happens.
class ContextReminders {
  ContextReminders(this.store);
  final MemoryStore store;
  static const prefix = 'ctxrem:';
  int _seq = 0;

  /// Called after a reminder is added (watchers can wake up).
  void Function()? onAdd;

  Future<void> add(String when, String text) async {
    final key = '$prefix${DateTime.now().microsecondsSinceEpoch}-${_seq++}';
    await store.remember(key, jsonEncode({'when': when, 'text': text}));
    onAdd?.call();
  }

  Future<List<({String key, String when, String text})>> pending() async {
    final out = <({String key, String when, String text})>[];
    for (final e in (await store.all()).entries) {
      if (!e.key.startsWith(prefix)) continue;
      try {
        final m = jsonDecode(e.value) as Map;
        out.add((key: e.key, when: '${m['when']}', text: '${m['text']}'));
      } catch (_) {}
    }
    return out;
  }

  Future<bool> get any async => (await pending()).isNotEmpty;

  /// The reminders [event] (a window title, "Email da Marco: ...")
  /// triggers; they are removed, so each is said once.
  Future<List<String>> match(String event) async {
    final e = _norm(event);
    final due = <String>[];
    for (final r in await pending()) {
      final words = _norm(r.when).split(' ').where((w) => w.length > 1);
      if (words.isNotEmpty && words.every(e.contains)) {
        due.add(r.text);
        await store.forget(r.key);
      }
    }
    return due;
  }

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}@. ]', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'promemoria_contesto',
      description:
          'Promemoria legato a una situazione, non a un orario: quando '
          'l\'utente apre un programma o un sito (es. "Excel", "YouTube") o '
          'quando arriva una email da qualcuno (es. "Marco"). Usalo per '
          '"quando apro..., ricordami..." o "quando mi scrive..., dimmi...".',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'quando': {
            'type': 'string',
            'description':
                'nome del programma, del sito o del mittente, es. "Excel"',
          },
          'testo': {'type': 'string', 'description': 'cosa ricordare'},
        },
        'required': ['quando', 'testo'],
      },
      run: (i) async {
        final when = '${i['quando'] ?? ''}'.trim();
        final text = '${i['testo'] ?? ''}'.trim();
        if (when.isEmpty || text.isEmpty) return 'manca quando o cosa';
        await add(when, text);
        return 'fatto: lo ricorderò quando succede "$when"';
      },
    ),
    FunctionTool(
      name: 'elenca_promemoria_contesto',
      description: 'Elenca i promemoria legati a una situazione.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) async {
        final p = await pending();
        return p.isEmpty
            ? 'nessuno'
            : p.map((r) => 'quando ${r.when}: ${r.text}').join('; ');
      },
    ),
  ];
}
