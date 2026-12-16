import '../ports.dart';

/// Documents written by voice: the user starts a document, dictates it a
/// piece at a time, has it read back, fixes it and saves it as a file.
///
/// The draft lives in the (encrypted) memory until it is saved, so a
/// restart in the middle of a dictation loses nothing. Saving and opening
/// files is left to the platform through [save] and [open].
class VoiceDocs {
  VoiceDocs(this.store, {required this.save, this.open});
  final MemoryStore store;

  /// Writes [fileName] with [content]; returns the full path.
  final Future<String> Function(String fileName, String content) save;

  /// Opens a saved file in its usual program; returns a short message.
  final Future<String> Function(String path)? open;

  static const _key = 'docdraft:current';

  Future<({String title, List<String> parts})?> draft() async {
    final raw = await store.recall(_key);
    if (raw == null || raw.isEmpty) return null;
    final lines = raw.split('\n');
    return (
      title: lines.first,
      parts: lines.skip(1).where((l) => l.isNotEmpty).toList(),
    );
  }

  Future<void> _put(String title, List<String> parts) =>
      store.remember(_key, [title, ...parts].join('\n'));

  /// A file name safe on every system: no slashes or reserved characters.
  static String fileName(String title, String format) {
    var t = title
        .replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (t.isEmpty) t = 'Documento';
    if (t.length > 60) t = t.substring(0, 60).trim();
    return '$t.${format == 'txt' ? 'txt' : 'md'}';
  }

  /// The document as a file: a title and one paragraph per dictated piece.
  static String render(String title, List<String> parts, String format) {
    final body = parts.join('\n\n');
    return format == 'txt' ? '$title\n\n$body\n' : '# $title\n\n$body\n';
  }

  /// Fixes the punctuation said out loud ("virgola", "punto e a capo").
  static String spoken(String text) {
    var t = text.trim();
    const marks = {
      'punto e a capo': '.\n',
      'a capo': '\n',
      'punto interrogativo': '?',
      'punto esclamativo': '!',
      'due punti': ':',
      'punto e virgola': ';',
      'virgola': ',',
      'punto': '.',
    };
    for (final e in marks.entries) {
      t = t.replaceAllMapped(
        RegExp(
          '\\s*(?<![a-zàèéìòù])${e.key}(?![a-zàèéìòù])\\s*',
          caseSensitive: false,
        ),
        (_) => '${e.value} ',
      );
    }
    t = t
        .replaceAll(RegExp(r' +\n'), '\n')
        .replaceAll(RegExp(r'\n '), '\n')
        .replaceAll(RegExp(r' +'), ' ')
        .trim();
    // Capital letter at the start and after a full stop.
    return t.replaceAllMapped(
      RegExp(r'(^|[.!?]\s+|\n)([a-zàèéìòù])'),
      (m) => '${m[1]}${m[2]!.toUpperCase()}',
    );
  }

  Future<String> run(Map<String, Object?> i) async {
    final action = '${i['azione'] ?? ''}';
    final text = '${i['testo'] ?? ''}'.trim();
    final d = await draft();
    switch (action) {
      case 'nuovo':
        final title = text.isEmpty ? 'Documento' : spoken(text);
        await _put(title.replaceAll('\n', ' '), const []);
        return 'documento "$title" iniziato: ora l\'utente detta, tu usi '
            '"detta" per ogni pezzo';
      case 'detta':
        if (d == null) return 'nessun documento aperto: prima "nuovo"';
        if (text.isEmpty) return 'manca il testo';
        await _put(d.title, [...d.parts, spoken(text)]);
        return 'aggiunto (${d.parts.length + 1} paragrafi)';
      case 'correggi':
        if (d == null || d.parts.isEmpty) {
          return 'non c\'è niente da correggere';
        }
        if (text.isEmpty) {
          await _put(d.title, d.parts.sublist(0, d.parts.length - 1));
          return 'tolto l\'ultimo paragrafo';
        }
        await _put(d.title, [
          ...d.parts.sublist(0, d.parts.length - 1),
          spoken(text),
        ]);
        return 'ultimo paragrafo sostituito';
      case 'leggi':
        if (d == null) return 'nessun documento aperto';
        if (d.parts.isEmpty) return '"${d.title}" è ancora vuoto';
        return '${d.title}\n\n${d.parts.join('\n\n')}';
      case 'salva':
        if (d == null) return 'nessun documento aperto';
        if (d.parts.isEmpty) return '"${d.title}" è vuoto: non lo salvo';
        final format = '${i['formato'] ?? 'md'}' == 'txt' ? 'txt' : 'md';
        try {
          final path = await save(
            fileName(d.title, format),
            render(d.title, d.parts, format),
          );
          await store.forget(_key);
          final opened = open != null && i['apri'] == true
              ? ' ${await open!(path)}'
              : '';
          return 'salvato in $path.$opened';
        } catch (e) {
          return 'non riesco a salvarlo: $e';
        }
      case 'annulla':
        if (d == null) return 'nessun documento aperto';
        await store.forget(_key);
        return 'documento "${d.title}" buttato';
    }
    return 'azione sconosciuta';
  }

  AuraTool get tool => FunctionTool(
    name: 'documento',
    description:
        'Scrive un documento sotto dettatura. "nuovo" con il titolo, poi '
        '"detta" per ogni pezzo che l\'utente detta (le sue parole, solo '
        'ripulite), "correggi" sostituisce l\'ultimo pezzo (senza testo lo '
        'toglie), "leggi" lo rilegge, "salva" lo scrive come file (md o '
        'txt; apri=true per aprirlo), "annulla" lo butta.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'azione': {
          'type': 'string',
          'enum': ['nuovo', 'detta', 'correggi', 'leggi', 'salva', 'annulla'],
        },
        'testo': {
          'type': 'string',
          'description': 'titolo per nuovo, testo per detta e correggi',
        },
        'formato': {
          'type': 'string',
          'enum': ['md', 'txt'],
        },
        'apri': {'type': 'boolean'},
      },
      'required': ['azione'],
    },
    run: run,
  );
}
