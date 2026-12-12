import 'dart:io';

import 'package:aura_app/src/adapters/desktop_actions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory menu;
  final launched = <List<String>>[];
  setUp(() async {
    launched.clear();
    menu = await Directory.systemTemp.createTemp('start_menu');
    await Directory('${menu.path}/Spotify').create();
    await File('${menu.path}/Spotify/Spotify.lnk').writeAsString('');
    await File('${menu.path}/Spotify/Spotify Uninstall.lnk').writeAsString('');
    await File('${menu.path}/Word.lnk').writeAsString('');
  });
  tearDown(() => menu.delete(recursive: true));

  DesktopActions actions(String os) => DesktopActions(
    os: os,
    startMenus: [menu],
    launch: (exe, args) async {
      launched.add([exe, ...args]);
      return true;
    },
  );

  test('Windows opens the Start menu shortcut that matches best', () async {
    expect(await actions('windows').openApp('spotify'), 'apro Spotify');
    expect(launched.single.first, 'explorer.exe');
    expect(launched.single.last, endsWith('Spotify.lnk'));
  });

  test('Windows built-ins and unknown apps', () async {
    expect(
      await actions('windows').openApp('Calcolatrice'),
      'apro Calcolatrice',
    );
    expect(launched.single, ['explorer.exe', 'calc.exe']);
    expect(await actions('windows').openApp('Boh'), contains('non trovo'));
  });

  test(
    'web pages and directions open in the browser, never via a shell',
    () async {
      final a = actions('windows');
      expect(await a.openUrl('example.com'), 'apro example.com');
      expect(launched.last, [
        'rundll32.exe',
        'url.dll,FileProtocolHandler',
        'https://example.com',
      ]);
      expect(await a.openUrl('file:///C:/x'), 'indirizzo non valido');
      final nav = a.tools.firstWhere((t) => t.name == 'naviga');
      await nav.run({'destinazione': 'Duomo di Milano & co'});
      expect(
        launched.last.last,
        contains('destination=Duomo+di+Milano+%26+co'),
      );
    },
  );
}
