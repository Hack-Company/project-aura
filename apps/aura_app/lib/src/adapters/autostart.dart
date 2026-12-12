/// Windows: Aura starts with the PC (the user's own Run key, no admin
/// rights), so she is there from the first minute and can say good morning.
library;

import 'dart:io';

class Autostart {
  static const _key = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const _name = 'AuraOS';

  /// Connections entry with the user's choice ({'on': 'false'} when off).
  static const choice = 'avvio';

  static Future<bool> isOn() async {
    if (!Platform.isWindows) return false;
    final r = await Process.run('reg.exe', ['query', _key, '/v', _name]);
    return r.exitCode == 0 &&
        '${r.stdout}'.toLowerCase().contains(
          Platform.resolvedExecutable.toLowerCase(),
        );
  }

  static Future<bool> set(bool on) async {
    if (!Platform.isWindows) return false;
    final r = await Process.run(
      'reg.exe',
      on
          ? [
              'add',
              _key,
              '/v',
              _name,
              '/t',
              'REG_SZ',
              '/d',
              '"${Platform.resolvedExecutable}" --avvio',
              '/f',
            ]
          : ['delete', _key, '/v', _name, '/f'],
    );
    return r.exitCode == 0;
  }
}
