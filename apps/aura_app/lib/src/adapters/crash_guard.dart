/// Keeps a native crash from happening again and again: before a risky
/// step (a graphics card driver, a voice engine) a file names it, and it is
/// removed when the step ends. If the app dies inside, the file is still
/// there at the next start: that feature is switched off for this version
/// of the app and Aura carries on without it. Everything also goes to a
/// plain log the user can find: Documenti\AuraOS\aura-log.txt.
library;

import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class CrashGuard {
  CrashGuard._();

  /// The app's version: a new one tries switched-off features again.
  static String version = '';

  /// Test override for the folder.
  static Directory? dirOverride;

  /// Null when there is nowhere to write (then nothing is guarded).
  static Future<Directory?> _dir() async {
    try {
      final d =
          dirOverride ??
          Directory('${(await getApplicationSupportDirectory()).path}/guard');
      if (!d.existsSync()) await d.create(recursive: true);
      return d;
    } catch (_) {
      return null;
    }
  }

  /// Features found switched off at this start, with why (for a notice).
  static final crashedNow = <String>[];

  /// At start: steps left open by a crash. Closing the app in the middle
  /// of an answer also leaves one, so a feature is switched off only the
  /// second time in a row (a real crash comes back; a close does not).
  static Future<List<String>> checkLastRun() async {
    final d = await _dir();
    final found = <String>[];
    if (d == null) return found;
    for (final f in d.listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (!name.startsWith('step-')) continue;
      final feature = name.substring(5);
      await f.delete();
      final strike = File('${d.path}/strike-$feature');
      final before = strike.existsSync()
          ? (await strike.readAsString()).trim() == version
          : false;
      if (!before) {
        await strike.writeAsString(version);
        AuraLog.write(
          'interrotto durante "$feature" all\'avvio precedente '
          '(app chiusa o crash): riprovo, se si ripete lo spengo',
        );
        continue;
      }
      found.add(feature);
      await File('${d.path}/off-$feature').writeAsString(version);
      await strike.delete();
      AuraLog.write(
        'CRASH durante "$feature" due volte di fila: '
        'disattivato per la versione $version',
      );
    }
    crashedNow
      ..clear()
      ..addAll(found);
    return found;
  }

  /// The app is closing normally: open steps are not crashes.
  static Future<void> closing() async {
    final d = await _dir();
    if (d == null) return;
    for (final f in d.listSync().whereType<File>()) {
      if (f.uri.pathSegments.last.startsWith('step-')) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
    AuraLog.write('app chiusa');
  }

  static Future<void> _cleared(String feature) async {
    final d = await _dir();
    final strike = File('${d?.path}/strike-$feature');
    if (d != null && strike.existsSync()) await strike.delete();
  }

  /// True when [feature] crashed the app in this version.
  static Future<bool> isOff(String feature) async {
    final d = await _dir();
    if (d == null) return false;
    final f = File('${d.path}/off-$feature');
    if (!f.existsSync()) return false;
    if ((await f.readAsString()).trim() == version) return true;
    await f.delete();
    return false;
  }

  /// Runs [step] marked as risky for [feature].
  static Future<T> guard<T>(String feature, Future<T> Function() step) async {
    final d = await _dir();
    if (d == null) return step();
    final mark = File('${d.path}/step-$feature');
    await mark.writeAsString(DateTime.now().toIso8601String(), flush: true);
    AuraLog.write('inizio: $feature');
    try {
      final r = await step();
      AuraLog.write('fine: $feature');
      await _cleared(feature);
      return r;
    } catch (e) {
      AuraLog.write('errore in $feature: $e');
      rethrow;
    } finally {
      if (mark.existsSync()) await mark.delete();
    }
  }

  /// Marks [feature] as running (for steps that are streams); call the
  /// returned function when it ends, however it ends.
  static Future<Future<void> Function()> open(String feature) async {
    final d = await _dir();
    if (d == null) return () async {};
    final mark = File('${d.path}/step-$feature');
    await mark.writeAsString(DateTime.now().toIso8601String(), flush: true);
    return () async {
      if (mark.existsSync()) await mark.delete();
    };
  }
}

/// A plain text log next to the user's documents, short enough to send.
class AuraLog {
  AuraLog._();
  static File? _file;
  static final _pending = <String>[];

  static Future<void> init({String? folder}) async {
    try {
      final base = folder ?? (await getApplicationDocumentsDirectory()).path;
      final d = Directory('$base${Platform.pathSeparator}AuraOS');
      if (!d.existsSync()) await d.create(recursive: true);
      final f = File('${d.path}${Platform.pathSeparator}aura-log.txt');
      // Keeps the last part only: the file stays small enough to send.
      if (f.existsSync() && f.lengthSync() > 400 * 1024) {
        final text = await f.readAsString();
        await f.writeAsString(text.substring(text.length - 200 * 1024));
      }
      _file = f;
      for (final p in _pending) {
        f.writeAsStringSync(p, mode: FileMode.append, flush: true);
      }
      _pending.clear();
    } catch (_) {}
  }

  static String? get path => _file?.path;

  /// Written at once (flushed): a crash right after still leaves it.
  static void write(String line) {
    final text =
        '${DateTime.now().toIso8601String().substring(0, 19)}  $line\n';
    final f = _file;
    if (f == null) {
      if (_pending.length < 200) _pending.add(text);
      return;
    }
    try {
      f.writeAsStringSync(text, mode: FileMode.append, flush: true);
    } catch (_) {}
  }
}
