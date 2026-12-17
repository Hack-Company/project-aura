/// Automatic encrypted backup of Aura's memory: every few days, sealed
/// with a password kept in the system's secure store, in Documents/AuraOS
/// (with OneDrive, a copy away from the PC too). The last four are kept.
library;

import 'dart:async';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../adapters/secure_store.dart';

class AutoBackup {
  AutoBackup(
    this.store, {
    Future<Directory> Function()? dir,
    Future<String?> Function()? readPassword,
    Future<void> Function(String? pw)? writePassword,
    DateTime Function()? now,
  }) : _dir = dir ?? _defaultDir,
       _readPw = readPassword ?? _secureRead,
       _writePw = writePassword ?? _secureWrite,
       _now = now ?? DateTime.now;

  final MemoryStore store;
  final Future<Directory> Function() _dir;
  final Future<String?> Function() _readPw;
  final Future<void> Function(String? pw) _writePw;
  final DateTime Function() _now;

  static const _pwKey = 'aura_backup_password';
  static const _lastKey = 'backup:last';
  static const _everyKey = 'backup:every';
  static const _autoKey = 'backup:auto';
  static const keep = 4;

  static Future<Directory> _defaultDir() async {
    final d = Directory(
      '${(await getApplicationDocumentsDirectory()).path}'
      '${Platform.pathSeparator}AuraOS',
    );
    if (!d.existsSync()) await d.create(recursive: true);
    return d;
  }

  static Future<String?> _secureRead() => secureStorage.read(key: _pwKey);
  static Future<void> _secureWrite(String? pw) => pw == null
      ? secureStorage.delete(key: _pwKey)
      : secureStorage.write(key: _pwKey, value: pw);

  /// Set by the app: Aura reads her memory again after a restore.
  Future<void> Function()? onRestored;

  /// Changes for the panel.
  final changes = ValueNotifier(0);
  Timer? _timer;

  Future<bool> hasPassword() async => (await _readPw())?.isNotEmpty ?? false;
  Future<void> setPassword(String? pw) async {
    await _writePw(pw);
    changes.value++;
  }

  Future<bool> auto() async => await store.recall(_autoKey) != 'false';
  Future<void> setAuto(bool on) async {
    await store.remember(_autoKey, '$on');
    changes.value++;
  }

  /// Days between automatic backups.
  Future<int> every() async =>
      int.tryParse(await store.recall(_everyKey) ?? '') ?? 7;
  Future<void> setEvery(int days) async {
    await store.remember(_everyKey, '$days');
    changes.value++;
  }

  Future<DateTime?> last() async =>
      DateTime.tryParse(await store.recall(_lastKey) ?? '');

  /// The backups in the folder, newest first.
  Future<List<File>> list() async {
    final d = await _dir();
    if (!d.existsSync()) return const [];
    return d
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.aura'))
        .toList()
      ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
  }

  /// Makes one now with the saved password ([password] when given).
  Future<File> runNow({String? password}) async {
    final pw = password ?? await _readPw();
    if (pw == null || pw.isEmpty) {
      throw StateError('manca la password dei backup');
    }
    final now = _now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${now.year}-${two(now.month)}-${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}';
    final d = await _dir();
    final f = File(
      '${d.path}${Platform.pathSeparator}aura-backup-auto-$stamp.aura',
    );
    await f.writeAsString(await MemoryBackup.export(store, pw), flush: true);
    await store.remember(_lastKey, now.toIso8601String());
    // Only the automatic ones are thinned out; the user's own stay.
    final autos = (await list())
        .where((x) => x.path.contains('aura-backup-auto-'))
        .toList();
    for (final old in autos.skip(keep)) {
      try {
        await old.delete();
      } catch (_) {}
    }
    changes.value++;
    return f;
  }

  /// Puts a backup back; the saved password unless [password] is given.
  Future<int> restore(File f, {String? password}) async {
    final pw = password ?? await _readPw() ?? '';
    final n = await MemoryBackup.restore(store, await f.readAsString(), pw);
    await onRestored?.call();
    changes.value++;
    return n;
  }

  /// Makes one when it is due; true when it did.
  Future<bool> tick() async {
    try {
      if (!await auto() || !await hasPassword()) return false;
      final l = await last();
      if (l != null && _now().difference(l).inDays < await every()) {
        return false;
      }
      await runNow();
      return true;
    } catch (e) {
      debugPrint('Backup automatico: $e');
      return false;
    }
  }

  void start() {
    _timer?.cancel();
    unawaited(tick());
    _timer = Timer.periodic(const Duration(hours: 6), (_) => tick());
  }

  void stop() => _timer?.cancel();

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'backup_memoria',
      description:
          'Backup cifrato di tutto quello che Aura sa: "fai un backup", '
          '"quando hai fatto l\'ultimo backup?".',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'azione': {
            'type': 'string',
            'enum': ['fai', 'stato'],
          },
        },
      },
      run: (i) async {
        if (i['azione'] == 'fai') {
          if (!await hasPassword()) {
            return 'serve prima una password dei backup: si imposta nel '
                'pannello Backup';
          }
          final f = await runNow();
          return 'fatto: backup cifrato in ${f.path}';
        }
        final l = await last();
        final n = (await list()).length;
        return [
          if (l == null) 'nessun backup ancora' else 'ultimo backup: $l',
          '$n backup nella cartella AuraOS',
          if (await auto() && await hasPassword())
            'automatico ogni ${await every()} giorni'
          else
            'automatico spento',
        ].join('; ');
      },
    ),
  ];
}
