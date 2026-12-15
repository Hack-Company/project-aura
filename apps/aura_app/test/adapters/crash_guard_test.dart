import 'dart:io';

import 'package:aura_app/src/adapters/crash_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'a crash inside a guarded step switches it off for this version',
    () async {
      final dir = await Directory.systemTemp.createTemp('guard');
      CrashGuard.dirOverride = dir;
      CrashGuard.version = '0.7.1';
      await AuraLog.init(folder: dir.path);

      // A step that ends (well or with an error) leaves nothing behind.
      expect(await CrashGuard.guard('scheda', () async => 1), 1);
      await expectLater(
        CrashGuard.guard<void>('scheda', () async => throw StateError('no')),
        throwsStateError,
      );
      expect(await CrashGuard.checkLastRun(), isEmpty);
      expect(await CrashGuard.isOff('scheda'), isFalse);

      // Closed normally in the middle: not a crash.
      await CrashGuard.open('scheda');
      await CrashGuard.closing();
      expect(await CrashGuard.checkLastRun(), isEmpty);

      // The app dies inside once: tried again (it may have been closed
      // from the Task Manager).
      await CrashGuard.open('scheda');
      expect(await CrashGuard.checkLastRun(), isEmpty);
      expect(await CrashGuard.isOff('scheda'), isFalse);

      // Twice in a row: switched off for this version.
      final close = await CrashGuard.open('scheda');
      expect(await CrashGuard.checkLastRun(), ['scheda']);
      expect(CrashGuard.crashedNow, ['scheda']);
      expect(await CrashGuard.isOff('scheda'), isTrue);
      await close();

      // A new version tries again.
      CrashGuard.version = '0.7.2';
      expect(await CrashGuard.isOff('scheda'), isFalse);
      final log = await File(AuraLog.path!).readAsString();
      expect(log, contains('CRASH durante "scheda"'));
      expect(log, contains('errore in scheda'));
      CrashGuard.dirOverride = null;
    },
  );
}
