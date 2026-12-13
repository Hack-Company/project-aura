/// Reads the user's documents while the PC rests and keeps the search
/// index ([DocIndex]) up to date: only new or changed files, a little at a
/// time, stopping as soon as the user is back.
library;

import 'dart:async';
import 'dart:io';

import 'package:aura_core/aura_core.dart';

import 'doc_reader.dart';

class DocIndexJob implements ImprovementJob {
  DocIndexJob({
    required this.folders,
    required this.indexFile,
    this.maxFiles = 3000,
    this.maxChunks = 25000,
  });

  final List<Directory> folders;
  final Future<File?> Function() indexFile;
  final int maxFiles;
  final int maxChunks;

  DocIndex? _index;
  DocIndex? get index => _index;

  @override
  String get id => 'documents';
  @override
  Duration get every => const Duration(hours: 4);

  static const _skipDirs = {
    'node_modules',
    '.git',
    'appdata',
    r'$recycle.bin',
    'auraos',
    '.venv',
    'venv',
    '__pycache__',
    'build',
    '.dart_tool',
  };

  /// Loads the saved index (at start, cheap).
  Future<DocIndex> load() async {
    if (_index != null) return _index!;
    final f = await indexFile();
    _index = f != null && await f.exists()
        ? DocIndex.fromJson(await f.readAsString())
        : DocIndex();
    return _index!;
  }

  Future<List<File>> _files() async {
    final out = <File>[];
    Future<void> walk(Directory d, int depth) async {
      if (out.length >= maxFiles || depth > 5) return;
      try {
        await for (final e in d.list(followLinks: false)) {
          final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
          if (name.startsWith('.') || name.startsWith('~')) continue;
          if (e is Directory) {
            if (!_skipDirs.contains(name.toLowerCase())) {
              await walk(e, depth + 1);
            }
          } else if (e is File && DocReader.supported(e.path)) {
            out.add(e);
            if (out.length >= maxFiles) return;
          }
        }
      } catch (_) {}
    }

    for (final d in folders) {
      if (await d.exists()) await walk(d, 0);
    }
    return out;
  }

  @override
  Future<Map<String, int>> run(WorkToken token) async {
    final idx = await load();
    final files = await _files();
    final present = {for (final f in files) f.path};
    var removed = 0;
    for (final p in idx.files.toList()) {
      if (!present.contains(p)) {
        idx.remove(p);
        removed++;
      }
    }
    var read = 0;
    for (final f in files) {
      if (token.stopped || idx.chunkCount >= maxChunks) break;
      final mod = (await f.lastModified()).millisecondsSinceEpoch;
      if (idx.modifiedOf(f.path) == mod) continue;
      final text = await DocReader.read(f);
      idx.addDocument(f.path, text, modified: mod);
      read++;
      // Gentle: a pause after each file keeps the processor mostly free.
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    if (read > 0 || removed > 0) {
      final out = await indexFile();
      if (out != null) {
        await out.parent.create(recursive: true);
        await out.writeAsString(idx.toJson());
      }
      _index = DocIndex.fromJson(idx.toJson());
    }
    return read == 0 ? const {} : {'Documenti letti': read};
  }
}
