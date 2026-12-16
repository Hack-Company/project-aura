import 'package:aura_app/src/adapters/updater.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the Windows swap waits for Aura, copies, restarts', () {
    final bat = Updater.windowsScript(
      pid: 4242,
      from: r'C:\Temp\updates\unpacked\Release',
      to: r'C:\Program Files\AuraOS',
      exe: r'C:\Program Files\AuraOS\aura_app.exe',
    );
    final lines = bat.split('\r\n');
    expect(
      lines,
      contains('tasklist /FI "PID eq 4242" 2>NUL | find "4242" >NUL'),
    );
    final copy = lines.indexWhere((l) => l.startsWith('robocopy'));
    final restart = lines.indexWhere((l) => l.startsWith('start ""'));
    expect(copy, greaterThan(1));
    expect(restart, greaterThan(copy));
    expect(lines[copy], contains(r'"C:\Program Files\AuraOS"'));
  });
}
