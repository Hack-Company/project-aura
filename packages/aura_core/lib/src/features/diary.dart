import '../ports.dart';

/// The evening diary: a few lines a day, told to Aura by voice, kept
/// encrypted on the device and read back on request.
class Diary {
  Diary(this.store, {DateTime Function()? now}) : _now = now ?? DateTime.now;
  final MemoryStore store;
  final DateTime Function() _now;
  static const prefix = 'diary:';

  static String dayKey(DateTime d) =>
      '$prefix${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<void> write(String text) async {
    final key = dayKey(_now());
    final old = await store.recall(key);
    final t = '${_now().hour}:${_now().minute.toString().padLeft(2, '0')}';
    await store.remember(key, [?old, '[$t] ${text.trim()}'].join('\n'));
  }

  Future<String?> read(DateTime day) => store.recall(dayKey(day));

  /// The last [days] days that have entries, newest first.
  Future<List<(String, String)>> recent({int days = 7}) async {
    final out = <(String, String)>[];
    final today = _now();
    for (var i = 0; i < days; i++) {
      final d = today.subtract(Duration(days: i));
      final t = await read(d);
      if (t != null) out.add((dayKey(d).substring(prefix.length), t));
    }
    return out;
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'diario',
      description:
          'Il diario dell\'utente: "scrivi" aggiunge quello che racconta '
          'della giornata (con parole sue, riassunte in poche frasi), '
          '"leggi" rilegge i giorni passati.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'azione': {
            'type': 'string',
            'enum': ['scrivi', 'leggi'],
          },
          'testo': {'type': 'string', 'description': 'per scrivi'},
          'giorni': {
            'type': 'integer',
            'description': 'per leggi: quanti giorni indietro (default 7)',
          },
        },
        'required': ['azione'],
      },
      run: (i) async {
        if ('${i['azione']}' == 'scrivi') {
          final t = '${i['testo'] ?? ''}'.trim();
          if (t.isEmpty) return 'manca il testo';
          await write(t);
          return 'scritto nel diario di oggi';
        }
        final g = i['giorni'];
        final r = await recent(days: g is num ? g.toInt().clamp(1, 60) : 7);
        return r.isEmpty
            ? 'il diario è vuoto per quei giorni'
            : r.map((e) => '${e.$1}: ${e.$2}').join('\n');
      },
    ),
  ];
}
