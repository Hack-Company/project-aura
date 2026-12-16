/// Group chat summaries: on Android, messages from WhatsApp/Telegram
/// groups (seen in notifications) are kept for two days, and "cosa si dice
/// nel gruppo del calcetto?" gets a short summary.
library;

import 'dart:convert';

import '../ports.dart';

class GroupDigest {
  GroupDigest(this.memory, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final MemoryStore memory;
  final DateTime Function() _now;

  static const prefix = 'groups:';
  static const keep = Duration(days: 2);
  static const perGroup = 80;

  /// "Marco: ci sono stasera" in a chat named after the group.
  static final _sender = RegExp(r'^([^:\n]{1,40}):\s+(.+)$', dotAll: true);

  /// Called for each chat notification; keeps it only for groups.
  Future<bool> add(String app, String chat, String content) async {
    final m = _sender.firstMatch(content.trim());
    if (m == null || chat.trim().isEmpty) return false;
    // WhatsApp sometimes titles "Gruppo: Marco"; keep the group part.
    final group = chat.split(':').first.trim();
    final key = '$prefix${app.toLowerCase()}|${group.toLowerCase()}';
    final list = await _read(key);
    final now = _now();
    final line = {
      'at': now.toIso8601String(),
      'who': m[1]!.trim(),
      'x': m[2]!.trim(),
      'g': group,
      'app': app,
    };
    if (list.isNotEmpty &&
        list.last['x'] == line['x'] &&
        list.last['who'] == line['who']) {
      return true; // the same notification shown again
    }
    list.add(line);
    final fresh = [
      for (final l in list)
        if (now.difference(DateTime.parse('${l['at']}')) < keep) l,
    ];
    final cut = fresh.length > perGroup
        ? fresh.sublist(fresh.length - perGroup)
        : fresh;
    await memory.remember(key, jsonEncode(cut));
    return true;
  }

  Future<List<Map<String, Object?>>> _read(String key) async {
    try {
      return [
        for (final e in jsonDecode(await memory.recall(key) ?? '[]') as List)
          (e as Map).cast<String, Object?>(),
      ];
    } catch (_) {
      return [];
    }
  }

  /// Messages of the groups matching [name] (all when empty), for the
  /// model to summarize.
  Future<String> messages(String name) async {
    final all = await memory.all();
    final q = name.trim().toLowerCase();
    final out = <String>[];
    for (final k in all.keys.where((k) => k.startsWith(prefix))) {
      if (q.isNotEmpty && !k.contains(q)) continue;
      final list = await _read(k);
      final since = _now().subtract(keep);
      final recent = [
        for (final l in list)
          if (DateTime.parse('${l['at']}').isAfter(since)) l,
      ];
      if (recent.isEmpty) continue;
      out.add(
        'Gruppo "${recent.first['g']}" (${recent.first['app']}):\n'
        '${recent.map((l) => '${l['who']}: ${l['x']}').join('\n')}',
      );
    }
    return out.join('\n\n');
  }

  late final List<AuraTool> tools = [
    FunctionTool(
      name: 'riassunto_gruppi',
      description:
          'Riassume i messaggi recenti delle chat di gruppo '
          '(WhatsApp, Telegram) arrivati sul telefono: "cosa si dice nel '
          'gruppo del calcetto?", "riassumimi i gruppi".',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'gruppo': {'type': 'string', 'description': 'nome, vuoto = tutti'},
        },
      },
      run: (i) async {
        final text = await messages('${i['gruppo'] ?? ''}');
        if (text.isEmpty) {
          return 'nessun messaggio di gruppo negli ultimi due giorni (li vedo '
              'solo dalle notifiche del telefono Android)';
        }
        final cut = text.length > 8000
            ? text.substring(text.length - 8000)
            : text;
        return '$cut\n\nRiassumi in 3-5 punti brevi: decisioni, domande '
            "rivolte all'utente, appuntamenti. Niente elenco messaggio per "
            'messaggio.';
      },
    ),
  ];
}
