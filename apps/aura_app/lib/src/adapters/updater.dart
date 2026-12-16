/// Self-update: looks for a newer Aura once a day, downloads it in the
/// background and installs it.
///
/// - Windows: unpacks next to the app and swaps the files when Aura closes
///   (a small script waits for the app to exit, copies, restarts it).
/// - Android (test builds outside the Play Store): opens the system
///   installer, which asks the user.
/// - Mac, iPhone, Linux: opens the download page (signing and stores do
///   the rest at launch).
library;

import 'dart:async';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:aura_cloud/aura_cloud.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../version.dart';

enum UpdateStage { none, available, downloading, ready, failed }

class Updater extends ChangeNotifier {
  Updater({this.feed = UpdateChecker.defaultFeed, http.Client? client})
    : _client = client ?? http.Client();

  /// The app's one updater (settings and services share it).
  static final instance = Updater();

  final String feed;
  final http.Client _client;

  UpdateInfo? info;
  UpdateStage stage = UpdateStage.none;
  double progress = 0;
  String? error;
  File? _file;
  Directory? _unpacked;
  DateTime _checkedAt = DateTime(2000);

  static String get platform => kIsWeb
      ? 'web'
      : switch (defaultTargetPlatform) {
          TargetPlatform.windows => 'windows',
          TargetPlatform.macOS => 'macos',
          TargetPlatform.linux => 'linux',
          TargetPlatform.android => 'android',
          TargetPlatform.iOS => 'ios',
          _ => 'other',
        };

  /// Windows and Android can install by themselves.
  static bool get canInstall =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.android);

  /// At most once every [every]; [force] for the settings button.
  Future<UpdateInfo?> check({
    bool force = false,
    Duration every = const Duration(hours: 12),
  }) async {
    if (kIsWeb) return null;
    if (!force && DateTime.now().difference(_checkedAt) < every) return info;
    _checkedAt = DateTime.now();
    final found = await UpdateChecker(
      current: auraVersion,
      platform: platform,
      feed: feed,
      client: _client,
    ).check();
    if (found != null && found.version != info?.version) {
      info = found;
      stage = UpdateStage.available;
      notifyListeners();
    }
    return found;
  }

  /// Downloads (and on Windows unpacks) the update; true when ready.
  Future<bool> download() async {
    final i = info;
    if (i == null || i.downloadUrl.isEmpty || !canInstall) return false;
    if (stage == UpdateStage.downloading || stage == UpdateStage.ready) {
      return stage == UpdateStage.ready;
    }
    stage = UpdateStage.downloading;
    progress = 0;
    notifyListeners();
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      dir.createSync(recursive: true);
      final name = Uri.parse(i.downloadUrl).pathSegments.last;
      final file = File('${dir.path}/$name');
      final res = await _client.send(
        http.Request('GET', Uri.parse(i.downloadUrl))
          ..headers['user-agent'] = 'AuraOS-updater',
      );
      if (res.statusCode != 200) throw HttpException('${res.statusCode}');
      final total = res.contentLength ?? i.sizeBytes;
      final sink = file.openWrite();
      var got = 0;
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) {
          progress = got / total;
          notifyListeners();
        }
      }
      await sink.close();
      _file = file;
      if (defaultTargetPlatform == TargetPlatform.windows) {
        final out = Directory('${dir.path}/unpacked')..createSync();
        await extractFileToDisk(file.path, out.path);
        _unpacked = _appRoot(out);
        if (_unpacked == null) throw const FileSystemException('zip senza app');
      }
      stage = UpdateStage.ready;
      notifyListeners();
      return true;
    } catch (e) {
      stage = UpdateStage.failed;
      error = '$e';
      notifyListeners();
      return false;
    }
  }

  /// The folder in the zip that holds the .exe (the zip may wrap it).
  static Directory? _appRoot(Directory d) {
    final exe = Platform.resolvedExecutable.split(RegExp(r'[\\/]')).last;
    for (final e in d.listSync(recursive: true)) {
      if (e is File && e.path.split(RegExp(r'[\\/]')).last == exe) {
        return e.parent;
      }
    }
    return null;
  }

  /// Android: the installer now. Windows: [installOnExit] does it.
  Future<String> installNow() async {
    final f = _file;
    if (stage != UpdateStage.ready || f == null) return 'non ancora scaricato';
    if (defaultTargetPlatform == TargetPlatform.android) {
      return await const MethodChannel(
            'aura/actions',
          ).invokeMethod<String>('installApk', {'path': f.path}) ??
          '';
    }
    if (defaultTargetPlatform == TargetPlatform.windows) {
      await installOnExit(restart: true);
      exit(0);
    }
    return 'su questo sistema si aggiorna dalla pagina di download';
  }

  /// Windows: a script waits for Aura to close, copies the new files over
  /// the old ones and (if [restart]) opens Aura again.
  Future<void> installOnExit({bool restart = false}) async {
    final from = _unpacked;
    if (defaultTargetPlatform != TargetPlatform.windows ||
        stage != UpdateStage.ready ||
        from == null) {
      return;
    }
    final exe = Platform.resolvedExecutable;
    final to = File(exe).parent.path;
    final bat = File('${from.parent.path}\\aura-update.bat');
    await bat.writeAsString(
      windowsScript(
        pid: pid,
        from: from.path,
        to: to,
        exe: restart ? exe : null,
      ),
    );
    await Process.start(
      'cmd.exe',
      ['/c', bat.path],
      mode: ProcessStartMode.detached,
      runInShell: false,
    );
    stage = UpdateStage.none;
  }

  /// The swap script. Public for tests.
  static String windowsScript({
    required int pid,
    required String from,
    required String to,
    String? exe,
  }) => [
    '@echo off',
    ':wait',
    'tasklist /FI "PID eq $pid" 2>NUL | find "$pid" >NUL',
    'if not errorlevel 1 (timeout /t 1 /nobreak >NUL & goto wait)',
    'robocopy "$from" "$to" /E /R:3 /W:1 /NFL /NDL /NJH /NJS >NUL',
    if (exe != null) 'start "" "$exe"',
    '',
  ].join('\r\n');
}
