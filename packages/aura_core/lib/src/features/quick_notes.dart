import 'dart:convert';

import '../ports.dart';

/// One quick note: text, when it was written, pinned or not.
class QuickNote {
  QuickNote({
    required this.id,
    required this.text,
    required this.at,
    this.pinned = false,
  });
  final String id;
  String text;
  DateTime at;
  bool pinned;

  Map<String, Object?> toJson() => {
    'id': id,
    'text': text,
    'at': at.toIso8601String(),
    if (pinned) 'pinned': true,
  };

  static QuickNote? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = DateTime.tryParse('${j['at']}');
    if (j['id'] == null || j['text'] == null || at == null) return null;
    return QuickNote(
      id: '${j['id']}',
      text: '${j['text']}',
      at: at,
      pinned: j['pinned'] == true,
    );
  }
}

/// Short notes written or dictated ("annota che...", "cosa avevo annotato
/// sul mutuo?"), kept in the encrypted memory and shown in their panel.
class QuickNotes {
  QuickNotes(this.store, {DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final MemoryStore store;
  final DateTime Function() _now;
  static const key = 'notes:quick';
  static const max = 500;

  Future<List<QuickNote>> all() async {
    final raw = await store.recall(key);
    if (raw == null) return [];
    try {
      final list = [
        for (final j in jsonDecode(raw) as List) ?QuickNote.fromJson(j),
      ];
      return sorted(list);
    } catch (_) {
      return [];
    }
  }

  /// Pinned first, then newest first.
  static List<QuickNote> sorted(List<QuickNote> l) => l
    ..sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.at.compareTo(a.at);
    });

  Future<void> _save(List<QuickNote> l) => store.remember(
    key,
    jsonEncode([for (final n in l.take(max)) n.toJson()]),
  );

  Future<QuickNote?> add(String text) async {
    final t = text.trim();
    if (t.isEmpty) return null;
    final now = _now();
    final n = QuickNote(id: '${now.microsecondsSinceEpoch}', text: t, at: now);
    final l = await all();
    l.insert(0, n);
    await _save(sorted(l));
    return n;
  }

  Future<void> update(String id, {String? text, bool? pinned}) async {
    final l = await all();
    for (final n in l) {
      if (n.id != id) continue;
      if (text != null && text.trim().isNotEmpty) {
        n
          ..text = text.trim()
          ..at = _now();
      }
      if (pinned != null) n.pinned = pinned;
    }
    await _save(sorted(l));
  }

  Future<void> remove(String id) async {
    final l = await all()
      ..removeWhere((n) => n.id == id);
    await _save(l);
  }

  static String _fold(String s) {
    const from = 'àáâäèéêëìíîïòóôöùúûü', to = 'aaaaeeeeiiiioooouuuu';
    final b = StringBuffer();
    for (final ch in s.toLowerCase().split('')) {
      final i = from.indexOf(ch);
      b.write(i < 0 ? ch : to[i]);
    }
    return b.toString();
  }

  /// Notes that hold every word of [query] (accents and case ignored);
  /// words of three letters or less are skipped unless they are all.
  Future<List<QuickNote>> search(String query) async {
    final words = _fold(
      query,
    ).split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty).toList();
    final long = words.where((w) => w.length > 3).toList();
    final use = long.isEmpty ? words : long;
    final l = await all();
    if (use.isEmpty) return l;
    return [
      for (final n in l)
        if (use.every(_fold(n.text).contains)) n,
    ];
  }

  static String _day(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'note_rapide',
      description:
          'Note rapide dell\'utente. "aggiungi" salva il testo ("annota '
          'che...", "prendi nota..."); "cerca" trova le note con le parole '
          'date ("cosa avevo annotato su..."); "elenca" le ultime; '
          '"togli" cancella quella che contiene il testo.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'azione': {
            'type': 'string',
            'enum': ['aggiungi', 'cerca', 'elenca', 'togli'],
          },
          'testo': {'type': 'string'},
        },
        'required': ['azione'],
      },
      run: (i) async {
        final text = '${i['testo'] ?? ''}'.trim();
        switch ('${i['azione']}') {
          case 'aggiungi':
            final n = await add(text);
            return n == null ? 'nota vuota, niente salvato' : 'annotato';
          case 'togli':
            final found = await search(text);
            if (found.isEmpty) return 'nessuna nota con "$text"';
            await remove(found.first.id);
            return 'nota cancellata: ${found.first.text}';
          case 'cerca':
            final found = await search(text);
            if (found.isEmpty) return 'nessuna nota su "$text"';
            return [
              for (final n in found.take(8)) '${_day(n.at)}: ${n.text}',
            ].join('\n');
          default:
            final l = await all();
            if (l.isEmpty) return 'nessuna nota';
            return [
              for (final n in l.take(8)) '${_day(n.at)}: ${n.text}',
            ].join('\n');
        }
      },
    ),
  ];
}
