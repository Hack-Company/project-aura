/// Windows context for Aura: notices when the user is busy (a call, a film,
/// a full-screen game or presentation) so alerts wait, and when the PC
/// needs attention (a full disk, a frozen program).
library;

import 'dart:async';
import 'dart:io';

import 'package:aura_core/aura_core.dart';

import 'pc_tools.dart';
import 'win_notification_state_stub.dart'
    if (dart.library.ffi) 'win_notification_state.dart';

/// Why the user should not be interrupted, or null.
typedef BusyProbe = Future<String?> Function();

class PcMonitor implements ContextSource {
  PcMonitor({
    BusyProbe? busy,
    Future<PcStatus> Function()? status,
    this.busyEvery = const Duration(seconds: 20),
    this.statusEvery = const Duration(minutes: 3),
  }) : _busy = busy ?? busyNow,
       _status = status ?? PcTools().status;

  final BusyProbe _busy;
  final Future<PcStatus> Function() _status;
  final Duration busyEvery;
  final Duration statusEvery;

  @override
  SignalKind get kind => SignalKind.custom;

  @override
  Future<bool> isAvailable() async => Platform.isWindows;

  @override
  Stream<ContextSignal> get signals {
    late StreamController<ContextSignal> c;
    final timers = <Timer>[];
    String? lastBusy;
    final diskWarned = <String, DateTime>{};
    final frozenSeen = <String>{};
    final frozenTold = <String>{};

    Future<void> checkBusy() async {
      final why = await _busy().catchError((Object _) => null);
      if (why == lastBusy) return;
      lastBusy = why;
      c.add(
        ContextSignal(
          kind: SignalKind.custom,
          at: DateTime.now(),
          summary: why == null ? 'Utente di nuovo libero' : 'Utente: $why',
          data: {'busy': why},
          sensitivity: Sensitivity.low,
          source: 'pc',
        ),
      );
    }

    Future<void> checkStatus() async {
      final PcStatus s;
      try {
        s = await _status();
      } catch (_) {
        return;
      }
      // Battery: BatterySource already warns, with its own advisor.
      for (final d in s.lowDisks) {
        final last = diskWarned[d];
        if (last != null && DateTime.now().difference(last).inHours < 24) {
          continue;
        }
        diskWarned[d] = DateTime.now();
        c.add(_alert('Il disco $d è quasi pieno.', 0.6));
      }
      // Said only when still hung at the next check (a few minutes: a
      // program busy for a moment is not frozen), once per program.
      for (final p in s.frozen) {
        if (systemApps.contains(p.toLowerCase()) || frozenTold.contains(p)) {
          continue;
        }
        if (frozenSeen.contains(p)) {
          frozenTold.add(p);
          c.add(_alert('$p è bloccato da qualche minuto.', 0.6));
        }
      }
      frozenSeen
        ..clear()
        ..addAll(s.frozen);
    }

    c = StreamController<ContextSignal>(
      onListen: () {
        // First checks a little later: starting PowerShell costs CPU, and
        // the first seconds belong to the voice and the screen.
        timers
          ..add(Timer.periodic(busyEvery, (_) => unawaited(checkBusy())))
          ..add(Timer.periodic(statusEvery, (_) => unawaited(checkStatus())));
      },
      onCancel: () {
        for (final t in timers) {
          t.cancel();
        }
      },
    );
    return c.stream;
  }

  /// Windows' own background windows: never worth an alert.
  static const systemApps = {
    'systemsettings',
    'applicationframehost',
    'armourycrate',
    'armourycrate.uwpapp',
    'textinputhost',
    'shellexperiencehost',
    'startmenuexperiencehost',
    'searchhost',
    'searchapp',
    'lockapp',
    'widgets',
    'phoneexperiencehost',
    'gamebar',
    'xboxgamebarwidgets',
    'nvidia share',
    'microsoft.photos',
    'windowsinternal.composableshell.experiences.textinput.inputapp',
  };

  static ContextSignal _alert(String text, double urgency) => ContextSignal(
    kind: SignalKind.custom,
    at: DateTime.now(),
    summary: text,
    // Told once, then not a topic for the following answers.
    data: const {'alertOnly': true},
    urgency: urgency,
    sensitivity: Sensitivity.low,
    source: 'pc',
  );

  /// Windows' own answer to "can I show a notification now?", plus calls.
  static Future<String?> busyNow() async {
    if (await microphoneInUseByOthers()) return 'in chiamata';
    return switch (notificationState()) {
      2 || 3 => 'a schermo intero (film o gioco)',
      4 => 'in presentazione',
      6 => 'in modalità non disturbare',
      _ => null,
    };
  }

  /// SHQueryUserNotificationState: 2 busy (full screen), 3 Direct3D full
  /// screen, 4 presentation, 5 free, 6 quiet time, 7 Store app full screen.
  static int notificationState() => windowsNotificationState();

  static const _micKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager'
      r'\ConsentStore\microphone';

  /// Another program is recording right now (Windows keeps
  /// LastUsedTimeStop at 0 while an app holds the microphone). Aura's own
  /// listening does not count.
  static Future<bool> microphoneInUseByOthers() async {
    if (!Platform.isWindows) return false;
    final r = await Process.run('reg.exe', ['query', _micKey, '/s']);
    if (r.exitCode != 0) return false;
    final self = Platform.resolvedExecutable
        .split(RegExp(r'[\\/]'))
        .last
        .toLowerCase();
    return appsUsingMic('${r.stdout}', self).isNotEmpty;
  }

  /// The keys in `reg query /s` output that started and have not stopped.
  static List<String> appsUsingMic(String regOutput, String selfExe) {
    final start = <String, String>{}, stop = <String, String>{};
    String? key;
    for (final line in regOutput.split(RegExp(r'\r?\n'))) {
      if (line.startsWith('HKEY_')) {
        key = line.trim();
        continue;
      }
      final v = RegExp(
        r'^\s+LastUsedTime(Start|Stop)\s+REG_QWORD\s+(0x[0-9a-fA-F]+)',
      ).firstMatch(line);
      if (v == null || key == null) continue;
      (v[1] == 'Start' ? start : stop)[key] = v[2]!;
    }
    return [
      for (final MapEntry(:key, :value) in start.entries)
        if (value != '0x0' &&
            stop[key] == '0x0' &&
            !key.toLowerCase().endsWith(selfExe))
          key,
    ];
  }
}
