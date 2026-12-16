import 'dart:convert';
import 'dart:math';

import '../ports.dart';

/// A passage of one of the user's documents.
class DocChunk {
  const DocChunk(this.path, this.text);
  final String path;
  final String text;
}

/// A small search index over the user's documents (built while the PC
/// rests): answers "cosa dice il contratto sull'affitto?" with the
/// passages that matter, so the brain can answer and cite the file.
class DocIndex {
  DocIndex();

  final List<DocChunk> _chunks = [];
  final Map<String, Map<int, int>> _postings = {};
  final Map<String, int> _modified = {};
  final List<int> _lengths = [];

  int get chunkCount => _chunks.length;
  int get fileCount => _modified.length;
  Iterable<String> get files => _modified.keys;
  int? modifiedOf(String path) => _modified[path];

  static final _word = RegExp(r'[\p{L}\p{N}]{2,}', unicode: true);
  static const _stop = {
    'il',
    'lo',
    'la',
    'le',
    'gli',
    'un',
    'una',
    'di',
    'da',
    'in',
    'con',
    'su',
    'per',
    'tra',
    'fra',
    'che',
    'chi',
    'cosa',
    'come',
    'del',
    'della',
    'dei',
    'delle',
    'nel',
    'nella',
    'al',
    'alla',
    'ai',
    'alle',
    'ed',
    'non',
    'mi',
    'ti',
    'si',
    'ci',
    'vi',
    'ne',
    'sono',
    'è',
    'era',
    'ho',
    'hai',
    'ha',
    'dice',
    'dicono',
    'mio',
    'mia',
    'miei',
    'documento',
    'documenti',
    'file',
    'the',
    'and',
    'of',
    'to',
    'is',
    'a',
    'e',
    'o',
    'i',
    'quale',
    'quali',
    'dove',
    'quando',
    'nei',
    'sul',
    'sulla',
    'questo',
    'quello',
  };

  /// Words as stems: lowercase, last vowel dropped for long words, so
  /// "contratto" and "contratti" match.
  static Iterable<String> terms(String text) sync* {
    for (final m in _word.allMatches(text.toLowerCase())) {
      final w = m.group(0)!;
      if (_stop.contains(w)) continue;
      yield w.length > 4 ? w.replaceFirst(RegExp(r'[aeiouàèéìòù]$'), '') : w;
    }
  }

  /// Splits [text] in passages of about [size] characters, on sentences.
  static List<String> split(String text, {int size = 700}) {
    final clean = text.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    final out = <String>[];
    final buf = StringBuffer();
    for (final s in clean.split(RegExp(r'(?<=[.!?\n])\s+'))) {
      if (buf.length + s.length > size && buf.isNotEmpty) {
        out.add(buf.toString().trim());
        buf.clear();
      }
      if (s.length > size * 2) {
        for (var i = 0; i < s.length; i += size) {
          out.add(s.substring(i, min(i + size, s.length)));
        }
        continue;
      }
      buf.write('$s ');
    }
    if (buf.toString().trim().isNotEmpty) out.add(buf.toString().trim());
    return out;
  }

  void addDocument(String path, String text, {int modified = 0}) {
    remove(path);
    _modified[path] = modified;
    for (final part in split(text)) {
      final id = _chunks.length;
      _chunks.add(DocChunk(path, part));
      final ts = terms(part).toList();
      _lengths.add(ts.length);
      for (final t in ts) {
        final p = _postings.putIfAbsent(t, () => {});
        p[id] = (p[id] ?? 0) + 1;
      }
    }
  }

  /// Forgets a file (its passages stay as gaps until [compact]).
  void remove(String path) {
    if (_modified.remove(path) == null) return;
    for (var i = 0; i < _chunks.length; i++) {
      if (_chunks[i].path == path) {
        _chunks[i] = const DocChunk('', '');
        for (final p in _postings.values) {
          p.remove(i);
        }
      }
    }
  }

  /// Best passages for [query] (BM25), at most [limit].
  List<DocChunk> search(String query, {int limit = 4}) {
    final q = terms(query).toSet();
    if (q.isEmpty || _chunks.isEmpty) return const [];
    final n = _chunks.length;
    final avg = _lengths.isEmpty
        ? 1
        : max(1, _lengths.reduce((a, b) => a + b) / _lengths.length);
    final score = <int, double>{};
    for (final t in q) {
      final p = _postings[t];
      if (p == null || p.isEmpty) continue;
      final idf = log(1 + (n - p.length + .5) / (p.length + .5));
      p.forEach((id, tf) {
        final len = _lengths[id];
        score[id] =
            (score[id] ?? 0) +
            idf * tf * 2.2 / (tf + 1.2 * (.25 + .75 * len / avg));
      });
    }
    final ids = score.keys.toList()
      ..sort((a, b) => score[b]!.compareTo(score[a]!));
    return [
      for (final id in ids.take(limit))
        if (_chunks[id].path.isNotEmpty) _chunks[id],
    ];
  }

  String toJson() => jsonEncode({
    'm': _modified,
    'c': [
      for (final c in _chunks)
        if (c.path.isNotEmpty) [c.path, c.text],
    ],
  });

  static DocIndex fromJson(String raw) {
    final idx = DocIndex();
    try {
      final j = jsonDecode(raw) as Map;
      final byPath = <String, List<String>>{};
      for (final c in (j['c'] as List)) {
        byPath.putIfAbsent('${c[0]}', () => []).add('${c[1]}');
      }
      final mod = (j['m'] as Map).cast<String, Object?>();
      for (final MapEntry(:key, :value) in mod.entries) {
        idx.addDocument(
          key,
          (byPath[key] ?? const []).join('\n'),
          modified: (value as num?)?.toInt() ?? 0,
        );
      }
    } catch (_) {}
    return idx;
  }

  static String _name(String path) => path.split(RegExp(r'[\\/]')).last;

  /// The tool the brain uses; [index] may change (rebuilt at rest).
  static AuraTool tool(DocIndex? Function() index) => FunctionTool(
    name: 'cerca_nei_documenti',
    description:
        'Cerca nei documenti dell\'utente sul PC (Documenti, Desktop, '
        'Download: testi, Word, PDF di testo) e restituisce i passaggi '
        'utili col nome del file. Usalo per domande sul contenuto dei suoi '
        'file ("cosa dice il contratto...", "nei miei appunti...") e cita '
        'il file nella risposta.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'domanda': {'type': 'string', 'description': 'cosa cercare'},
      },
      'required': ['domanda'],
    },
    run: (i) async {
      final idx = index();
      if (idx == null || idx.fileCount == 0) {
        return 'non ho ancora letto i documenti: lo faccio quando il PC è '
            'libero, riprova più tardi';
      }
      final hits = idx.search('${i['domanda'] ?? ''}');
      if (hits.isEmpty) {
        return 'niente di pertinente nei ${idx.fileCount} documenti letti';
      }
      return hits.map((c) => '[${_name(c.path)}] ${c.text}').join('\n\n');
    },
  );

  /// "Trova il file dove parlavo del preventivo": the files whose content
  /// matches, with their full path (to open them) and a short excerpt.
  static AuraTool findTool(DocIndex? Function() index) => FunctionTool(
    name: 'trova_file_per_contenuto',
    description:
        'Trova un file dell\'utente da quello che c\'è scritto dentro, '
        'quando non ricorda il nome ("trova il documento dove parlavo del '
        'preventivo"). Restituisce i percorsi: poi puoi aprirlo con '
        'apri_file.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'contenuto': {'type': 'string', 'description': 'di cosa parla'},
      },
      'required': ['contenuto'],
    },
    run: (i) async {
      final idx = index();
      if (idx == null || idx.fileCount == 0) {
        return 'non ho ancora letto i documenti: lo faccio quando il PC è '
            'libero, riprova più tardi';
      }
      final hits = idx.search('${i['contenuto'] ?? ''}', limit: 12);
      final seen = <String>{};
      final out = <String>[];
      for (final c in hits) {
        if (!seen.add(c.path) || out.length >= 3) continue;
        final t = c.text.replaceAll(RegExp(r'\s+'), ' ');
        out.add('${c.path} (…${t.length > 140 ? t.substring(0, 140) : t}…)');
      }
      if (out.isEmpty) return 'nessun file parla di questo';
      return out.join('\n');
    },
  );
}
