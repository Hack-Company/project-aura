import 'dart:async';

import '../ports.dart';
import 'doc_index.dart';

/// A web result: title and address.
typedef WebHit = ({String title, String url});

/// Deep research: searches the web, reads the best pages and keeps the
/// passages that answer, numbered with their sources, so the brain writes
/// a summary that cites them ([1], [2]...).
class DeepResearch {
  DeepResearch({
    required this.search,
    required this.read,
    this.pages = 5,
    this.perPage = 1400,
  });

  final Future<List<WebHit>> Function(String query) search;

  /// Plain text of a page.
  final Future<String> Function(String url) read;
  final int pages;
  final int perPage;

  /// The passages of [text] that share most words with [query].
  static String bestPassages(String text, String query, int budget) {
    final q = DocIndex.terms(query).toSet();
    final parts = DocIndex.split(text, size: 350);
    if (q.isEmpty) return text.substring(0, text.length.clamp(0, budget));
    final scored = [
      for (var i = 0; i < parts.length; i++)
        (i, DocIndex.terms(parts[i]).where(q.contains).length),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final keep = <int>[];
    var used = 0;
    for (final (i, s) in scored) {
      if (s == 0 || used + parts[i].length > budget) continue;
      keep.add(i);
      used += parts[i].length;
    }
    keep.sort();
    return keep.map((i) => parts[i]).join(' … ');
  }

  Future<String> run(String topic) async {
    final hits = await search(topic);
    if (hits.isEmpty) return 'nessun risultato sul web per "$topic"';
    final seen = <String>{};
    final picked = [
      for (final h in hits)
        if (seen.add(Uri.tryParse(h.url)?.host ?? h.url)) h,
    ].take(pages).toList();
    final texts = await Future.wait([
      for (final h in picked)
        read(
          h.url,
        ).timeout(const Duration(seconds: 20)).catchError((Object _) => ''),
    ]);
    final out = StringBuffer(
      'Materiale per "$topic" (riassumi in modo completo ma chiaro, cita le '
      'fonti col numero tra parentesi quadre, segnala se le fonti non sono '
      'd\'accordo, non inventare):\n',
    );
    var n = 0;
    for (var i = 0; i < picked.length; i++) {
      final p = bestPassages(texts[i], topic, perPage);
      if (p.trim().isEmpty) continue;
      n++;
      out.writeln('\n[$n] ${picked[i].title} — ${picked[i].url}\n$p');
    }
    return n == 0
        ? 'non sono riuscita a leggere le pagine trovate '
              '(${picked.map((h) => h.url).join(', ')})'
        : '$out';
  }

  AuraTool get tool => FunctionTool(
    name: 'ricerca_approfondita',
    description:
        'Ricerca approfondita sul web: legge diverse pagine e restituisce i '
        'passaggi utili con le fonti numerate. Usalo quando l\'utente chiede '
        'di approfondire, confrontare o fare una ricerca su un argomento; '
        'poi riassumi citando le fonti [1], [2].',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'argomento': {'type': 'string', 'description': 'cosa ricercare'},
      },
      'required': ['argomento'],
    },
    run: (i) async {
      final t = '${i['argomento'] ?? ''}'.trim();
      if (t.isEmpty) return 'manca l\'argomento';
      try {
        return await run(t);
      } catch (e) {
        return 'ricerca non riuscita: ${'$e'.split('\n').first}';
      }
    },
  );
}
