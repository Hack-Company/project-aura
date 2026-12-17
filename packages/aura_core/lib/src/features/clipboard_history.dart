import 'dart:convert';

import '../ports.dart';

/// The last things the user copied (text only), kept encrypted on the
/// device: "cosa avevo copiato prima?", "ricopiami il link di prima".
class ClipboardHistory {
  ClipboardHistory(this.store, {required this.copy, this.max = 30});
  final MemoryStore store;

  /// Puts text back on the system clipboard.
  final Future<void> Function(String text) copy;
  final int max;
  static const key = 'clip:history';
  static const offKey = 'clip:off';
  static const pinKey = 'clip:pinned';

  /// Kept apart from the rolling history: never pushed out.
  Future<List<String>> pinned() async {
    final raw = await store.recall(pinKey);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).map((e) => '$e').toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> pin(String text, {bool on = true}) async {
    final p = await pinned()
      ..remove(text);
    if (on) p.insert(0, text);
    await store.remember(pinKey, jsonEncode(p));
  }

  /// Forgets one text (history and pins).
  Future<void> remove(String text) async {
    final l = await items()
      ..remove(text);
    await store.remember(key, jsonEncode(l));
    await pin(text, on: false);
  }

  Future<void> setEnabled(bool on) async {
    if (on) {
      await store.forget(offKey);
    } else {
      await store.remember(offKey, 'true');
      await store.forget(key);
    }
  }

  Future<List<String>> items() async {
    final raw = await store.recall(key);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).map((e) => '$e').toList();
    } catch (_) {
      return [];
    }
  }

  Future<bool> get enabled async => await store.recall(offKey) != 'true';

  /// A new clipboard text. Very long texts and likely secrets (one word
  /// mixing letters, digits and symbols, as passwords and keys do) are
  /// not kept.
  Future<void> add(String text) async {
    final t = text.trim();
    if (t.isEmpty || t.length > 5000 || looksSecret(t)) return;
    if (!await enabled) return;
    final list = await items()
      ..remove(t)
      ..insert(0, t);
    if (list.length > max) list.removeRange(max, list.length);
    await store.remember(key, jsonEncode(list));
  }

  static bool looksSecret(String t) =>
      !t.contains(' ') &&
      t.length >= 12 &&
      !t.contains('://') &&
      RegExp(r'[A-Za-z]').hasMatch(t) &&
      RegExp(r'\d').hasMatch(t) &&
      (RegExp(r'[^A-Za-z0-9]').hasMatch(t) || t.length >= 24);

  static String _short(String t) =>
      t.length > 90 ? '${t.substring(0, 90)}…' : t;

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'cronologia_appunti',
      description:
          'Le ultime cose che l\'utente ha copiato (Ctrl+C): "elenca" le '
          'mostra numerate, "copia" rimette negli appunti quella col numero '
          'dato o che contiene il testo cercato, "cancella" svuota la '
          'cronologia, "spegni"/"accendi" la disattiva o riattiva.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'azione': {
            'type': 'string',
            'enum': ['elenca', 'copia', 'cancella', 'spegni', 'accendi'],
          },
          'numero': {'type': 'integer', 'description': '1 = la più recente'},
          'cerca': {'type': 'string', 'description': 'testo contenuto'},
        },
        'required': ['azione'],
      },
      run: (i) async {
        final list = await items();
        switch ('${i['azione']}') {
          case 'cancella':
            await store.forget(key);
            return 'cronologia degli appunti cancellata';
          case 'spegni':
            await store.remember(offKey, 'true');
            await store.forget(key);
            return 'cronologia appunti disattivata e cancellata';
          case 'accendi':
            await store.forget(offKey);
            return 'cronologia appunti attiva';
          case 'copia':
            final q = '${i['cerca'] ?? ''}'.toLowerCase().trim();
            final n = i['numero'];
            String? pick;
            if (n is num && n >= 1 && n <= list.length) {
              pick = list[n.toInt() - 1];
            } else if (q.isNotEmpty) {
              for (final t in list) {
                if (t.toLowerCase().contains(q)) {
                  pick = t;
                  break;
                }
              }
            }
            if (pick == null) return 'non trovato nella cronologia';
            await copy(pick);
            return 'rimesso negli appunti: ${_short(pick)}';
          default:
            if (list.isEmpty) return 'cronologia vuota';
            return [
              for (var k = 0; k < list.length && k < 10; k++)
                '${k + 1}. ${_short(list[k])}',
            ].join('\n');
        }
      },
    ),
  ];
}
