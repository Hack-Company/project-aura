/// Tidies the Downloads and Desktop folders: files sorted into folders by
/// kind, duplicates set aside, the biggest files listed. Nothing is ever
/// deleted, and every move can be undone.
library;

import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';

class TidyFiles {
  TidyFiles({Map<String, Directory>? folders, DateTime Function()? now})
    : _folders = folders ?? _defaults(),
      _now = now ?? DateTime.now;

  final Map<String, Directory> _folders;
  final DateTime Function() _now;
  static const undoName = '.aura-riordino.json';
  static const dupName = 'Doppioni';

  static Map<String, Directory> _defaults() {
    final home =
        Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    if (home == null) return const {};
    final s = Platform.pathSeparator;
    return {
      'download': Directory('$home${s}Downloads'),
      'desktop': Directory('$home${s}Desktop'),
    };
  }

  static const kinds = {
    'Documenti': [
      'pdf',
      'doc',
      'docx',
      'odt',
      'rtf',
      'txt',
      'md',
      'xls',
      'xlsx',
      'ods',
      'csv',
      'ppt',
      'pptx',
      'odp',
      'epub',
    ],
    'Immagini': [
      'jpg',
      'jpeg',
      'png',
      'gif',
      'webp',
      'heic',
      'bmp',
      'svg',
      'tif',
      'tiff',
      'raw',
    ],
    'Video': ['mp4', 'mkv', 'mov', 'avi', 'webm', 'm4v', 'wmv'],
    'Musica': ['mp3', 'wav', 'flac', 'm4a', 'aac', 'ogg', 'opus'],
    'Archivi': ['zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz', 'iso'],
    'Programmi': ['exe', 'msi', 'msix', 'appx', 'bat', 'cmd', 'apk'],
  };

  static String kindOf(String name) {
    final dot = name.lastIndexOf('.');
    final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    for (final MapEntry(:key, :value) in kinds.entries) {
      if (value.contains(ext)) return key;
    }
    return 'Altro';
  }

  Directory? _dir(String which) =>
      _folders[which.toLowerCase().contains('desk') ? 'desktop' : 'download'];

  /// Loose files in the folder (not in subfolders, not hidden, not still
  /// downloading or just changed).
  Future<List<File>> _loose(Directory d) async {
    final out = <File>[];
    if (!await d.exists()) return out;
    await for (final e in d.list(followLinks: false)) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      if (name.startsWith('.') ||
          name.toLowerCase() == 'desktop.ini' ||
          RegExp(
            r'\.(crdownload|part|tmp|download|lnk|url)$',
            caseSensitive: false,
          ).hasMatch(name)) {
        continue;
      }
      final m = await e.lastModified();
      if (_now().difference(m).inMinutes < 10) continue;
      out.add(e);
    }
    return out;
  }

  static String _size(int b) => b >= 1 << 30
      ? '${(b / (1 << 30)).toStringAsFixed(1)} GB'
      : '${(b / (1 << 20)).toStringAsFixed(0)} MB';

  /// Fingerprint of the whole content: two 32-bit FNV-1a hashes with
  /// different seeds (64 bits in all; literals stay web-safe).
  static Future<String> _hash(File f) async {
    var a = 0x811c9dc5, b = 0x01000193;
    await for (final chunk in f.openRead()) {
      for (final x in chunk) {
        a = ((a ^ x) * 0x01000193) & 0xFFFFFFFF;
        b = ((b ^ x) * 0x01000193) & 0xFFFFFFFF;
      }
    }
    return '$a-$b';
  }

  /// Groups of identical files (same size and content), oldest first.
  Future<List<List<File>>> duplicates(Directory d) async {
    final bySize = <int, List<File>>{};
    for (final f in await _loose(d)) {
      final len = await f.length();
      if (len == 0 || len > 300 * 1024 * 1024) continue;
      bySize.putIfAbsent(len, () => []).add(f);
    }
    final groups = <List<File>>[];
    for (final same in bySize.values.where((l) => l.length > 1)) {
      final byHash = <String, List<File>>{};
      for (final f in same) {
        byHash.putIfAbsent(await _hash(f), () => []).add(f);
      }
      for (final g in byHash.values.where((l) => l.length > 1)) {
        final dated = [for (final f in g) (f, await f.lastModified())]
          ..sort((a, b) => a.$2.compareTo(b.$2));
        groups.add([for (final (f, _) in dated) f]);
      }
    }
    return groups;
  }

  Future<String> analyze(String which) async {
    final d = _dir(which);
    if (d == null || !await d.exists()) return 'cartella non trovata';
    final files = await _loose(d);
    if (files.isEmpty) return 'la cartella è già in ordine';
    final count = <String, int>{};
    final sized = <(File, int)>[];
    var total = 0;
    for (final f in files) {
      count.update(
        kindOf(f.uri.pathSegments.last),
        (v) => v + 1,
        ifAbsent: () => 1,
      );
      final len = await f.length();
      total += len;
      sized.add((f, len));
    }
    sized.sort((a, b) => b.$2.compareTo(a.$2));
    final dups = await duplicates(d);
    final dupBytes = dups.fold<int>(
      0,
      (a, g) => a + g.skip(1).fold(0, (b, f) => b + f.lengthSync()),
    );
    return '${files.length} file sparsi (${_size(total)}): '
        '${count.entries.map((e) => '${e.value} ${e.key}').join(', ')}. '
        'I più grandi: ${sized.take(3).map((e) => '${e.$1.uri.pathSegments.last} (${_size(e.$2)})').join(', ')}. '
        '${dups.isEmpty ? 'Nessun doppione.' : '${dups.length} gruppi di doppioni (${_size(dupBytes)} recuperabili).'} '
        'Chiedi all\'utente se vuole riordinare (cartelle per tipo) e/o '
        'spostare i doppioni in "$dupName": niente viene cancellato.';
  }

  Future<void> _logMoves(Directory d, List<(String, String)> moves) async {
    final f = File('${d.path}${Platform.pathSeparator}$undoName');
    final old = await f.exists()
        ? (jsonDecode(await f.readAsString()) as List)
        : <Object?>[];
    old.add([
      for (final (a, b) in moves) [a, b],
    ]);
    await f.writeAsString(jsonEncode(old));
  }

  static Future<String> _freeName(String target) async {
    var t = target;
    var n = 2;
    while (await File(t).exists()) {
      final dot = target.lastIndexOf('.');
      t = dot > target.lastIndexOf(Platform.pathSeparator)
          ? '${target.substring(0, dot)} ($n)${target.substring(dot)}'
          : '$target ($n)';
      n++;
    }
    return t;
  }

  Future<String> _moveAll(Directory d, Map<File, String> plan) async {
    final moves = <(String, String)>[];
    for (final MapEntry(key: f, value: folder) in plan.entries) {
      try {
        final dest = Directory('${d.path}${Platform.pathSeparator}$folder');
        await dest.create(recursive: true);
        final to = await _freeName(
          '${dest.path}${Platform.pathSeparator}${f.uri.pathSegments.last}',
        );
        await f.rename(to);
        moves.add((f.path, to));
      } catch (_) {
        // In use or protected: left where it is.
      }
    }
    if (moves.isNotEmpty) await _logMoves(d, moves);
    return '${moves.length} file spostati';
  }

  Future<String> tidy(String which) async {
    final d = _dir(which);
    if (d == null || !await d.exists()) return 'cartella non trovata';
    final files = await _loose(d);
    if (files.isEmpty) return 'la cartella è già in ordine';
    final out = await _moveAll(d, {
      for (final f in files) f: kindOf(f.uri.pathSegments.last),
    });
    return '$out in cartelle per tipo. Si può annullare.';
  }

  Future<String> setAsideDuplicates(String which) async {
    final d = _dir(which);
    if (d == null || !await d.exists()) return 'cartella non trovata';
    final groups = await duplicates(d);
    if (groups.isEmpty) return 'nessun doppione';
    final out = await _moveAll(d, {
      for (final g in groups)
        for (final f in g.skip(1)) f: dupName,
    });
    return '$out nella cartella "$dupName" (resta l\'originale più vecchio). '
        'Controllali e cancellali tu se vuoi. Si può annullare.';
  }

  Future<String> undo(String which) async {
    final d = _dir(which);
    final f = d == null
        ? null
        : File('${d.path}${Platform.pathSeparator}$undoName');
    if (f == null || !await f.exists()) return 'niente da annullare';
    final all = jsonDecode(await f.readAsString()) as List;
    if (all.isEmpty) return 'niente da annullare';
    final last = all.removeLast() as List;
    var n = 0;
    for (final m in last.reversed) {
      try {
        final to = await _freeName('${m[0]}');
        await File('${m[1]}').rename(to);
        n++;
      } catch (_) {}
    }
    await f.writeAsString(jsonEncode(all));
    return '$n file rimessi al loro posto';
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'riordina_file',
      description:
          'Riordina Download o Desktop. "analizza" dice cosa c\'è (tipi, file '
          'più grandi, doppioni) e va usato PRIMA; poi, solo se l\'utente '
          'è d\'accordo: "riordina" sposta i file in cartelle per tipo, '
          '"doppioni" mette da parte le copie, "annulla" rimette tutto com\'era. '
          'Non cancella mai nulla.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'azione': {
            'type': 'string',
            'enum': ['analizza', 'riordina', 'doppioni', 'annulla'],
          },
          'cartella': {
            'type': 'string',
            'enum': ['download', 'desktop'],
          },
        },
        'required': ['azione'],
      },
      run: (i) async {
        final where = '${i['cartella'] ?? 'download'}';
        try {
          return await switch ('${i['azione']}') {
            'riordina' => tidy(where),
            'doppioni' => setAsideDuplicates(where),
            'annulla' => undo(where),
            _ => analyze(where),
          };
        } catch (e) {
          return 'non riuscito: ${'$e'.split('\n').first}';
        }
      },
    ),
  ];
}
