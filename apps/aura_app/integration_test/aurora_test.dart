// 0.7.0 "Aurora" inside the real Windows app (CI: windows-latest):
//   flutter test integration_test/aurora_test.dart -d windows
// Every PC function runs for real: programs, windows, typing in another
// program, screen capture, media keys, PC state, files, web, weather,
// calendar, routines, do-not-disturb, start with Windows. Accounts the CI
// cannot have (a real Home Assistant, a real mailbox) run against local
// servers that speak the same protocol.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:aura_app/main.dart';
import 'package:aura_app/src/adapters/autostart.dart';
import 'package:aura_app/src/adapters/connections.dart';
import 'package:aura_app/src/adapters/home_assistant.dart';
import 'package:aura_app/src/adapters/ics_calendar.dart';
import 'package:aura_app/src/adapters/imap_mail.dart';
import 'package:aura_app/src/adapters/pc_monitor.dart';
import 'package:aura_app/src/adapters/pc_tools.dart';
import 'package:aura_app/src/adapters/weather.dart';
import 'package:aura_app/src/services.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<String> ps(String script) async {
  final r = await Process.run('powershell.exe', [
    '-NoProfile',
    '-Command',
    script,
  ]);
  return '${r.stdout}'.trim();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Aurora: every PC function for real', (t) async {
    if (!Platform.isWindows) return;
    AuraServices.autoInstall = false;
    final services = await AuraServices.forPlatform();
    final memory = services.memory;
    await memory.eraseAll();
    final settings = (await AuraSettings.load(
      memory,
    )).copyWith(onboarded: true, permissionsAsked: true);
    await settings.save(memory);
    await t.pumpWidget(AuraApp(services: services));
    await t.pump(const Duration(seconds: 1));
    final brain = services.brain;
    final said = <String>[];
    final sub = brain.outputs.listen((o) => said.add(o.text));
    final tools = {for (final x in brain.tools) x.name: x};
    Future<String> run(String name, [Map<String, Object?> i = const {}]) async {
      final out = await tools[name]!.run(i);
      print(
        '$name ${jsonEncode(i)} -> '
        '${out.length > 300 ? '${out.substring(0, 300)}…' : out}',
      );
      return out;
    }

    print('Strumenti: ${tools.keys.toList()}');
    expect(
      tools.keys,
      containsAll([
        'apri_app', 'apri_sito', 'naviga', 'cerca_file', 'apri_file', //
        'leggi_file', 'elenca_finestre', 'mostra_finestra', 'media',
        'imposta_volume', 'cosa_suona', 'scrivi_testo', 'stato_pc',
        'guarda_schermo', 'cerca_web', 'leggi_pagina', 'crea_routine',
        'avvia_routine', 'non_disturbare', 'casa', 'agenda', 'nuovo_evento',
        'email_non_lette', 'scrivi_email', 'meteo', 'calcola', 'notizie',
      ]),
    );
    // A PC speaks through its speakers.
    expect(brain.state.channel, OutputChannel.speaker);

    // --- State of the PC ---
    final status = await run('stato_pc');
    expect(status, contains('disco C:'));
    expect(status, contains('memoria libera'));

    // --- Files in the user's folders ---
    final docs = Directory('${Platform.environment['USERPROFILE']}\\Documents')
      ..createSync(recursive: true);
    final note = File('${docs.path}\\aura_prova_aurora.txt')
      ..writeAsStringSync('Lista della spesa: latte, uova, caffè.');
    final found = await run('cerca_file', {'nome': 'prova aurora'});
    expect(found, contains('aura_prova_aurora.txt'));
    expect(await run('leggi_file', {'percorso': note.path}), contains('uova'));

    // --- Windows, dictation into another program ---
    final pad = File('${docs.path}\\aura_dettatura.txt')..writeAsStringSync('');
    await Process.start('notepad.exe', [pad.path]);
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(
      (await run('elenca_finestre')).toLowerCase(),
      contains('aura_dettatura'),
    );
    expect(
      await run('mostra_finestra', {'nome': 'aura_dettatura'}),
      startsWith('porto avanti'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(
      await run('scrivi_testo', {'testo': 'Ciao da Aura 123, è tutto ok'}),
      'scritto',
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await ps(r"(New-Object -ComObject WScript.Shell).SendKeys('^s')");
    await Future<void>.delayed(const Duration(seconds: 2));
    final typed = utf8.decode(pad.readAsBytesSync(), allowMalformed: true);
    print('Scritto nel Blocco note: "$typed"');
    expect(typed, contains('Ciao da Aura 123'));
    await Process.run('taskkill', ['/F', '/IM', 'notepad.exe']);

    // --- Screen ---
    final shot = await run('guarda_schermo');
    expect(shot, startsWith(toolImagePrefix));
    final jpeg = base64.decode(shot.substring(toolImagePrefix.length));
    print('Schermata: ${jpeg.length} byte');
    expect(jpeg.sublist(0, 2), [0xFF, 0xD8]);
    expect(jpeg.length, greaterThan(5000));

    // --- Media keys and volume ---
    expect(await run('media', {'azione': 'volume_su'}), 'fatto');
    expect(await run('imposta_volume', {'percentuale': 40}), 'volume al 40%');
    expect(await run('cosa_suona'), isNotEmpty);

    // --- Web ---
    final news = await run('notizie', {'argomento': 'tecnologia'});
    expect(news, contains('Ultime notizie su tecnologia'));
    expect('\n'.allMatches(news).length, greaterThanOrEqualTo(2));
    expect(
      await run('cerca_web', {'domanda': 'Torre di Pisa'}),
      contains('Pisa'),
    );
    expect(
      await run('leggi_pagina', {'indirizzo': 'https://example.com'}),
      contains('Example Domain'),
    );

    // --- Weather (MET Norway, OpenStreetMap) ---
    expect(await Weather().setTown('Milano'), 'Meteo per Milano.');
    final meteo = await run('meteo');
    expect(meteo, contains('Milano: ora'));
    expect(meteo, contains('gradi'));

    // --- Calendar: a real public Google calendar (Italian holidays) ---
    await Connections.write(IcsCalendar.name, {
      'url':
          'https://calendar.google.com/calendar/ical/'
          'it.italian%23holiday%40group.v.calendar.google.com/public/basic.ics',
    });
    final cal = IcsCalendar();
    final year = await cal.events(
      DateTime.now(),
      DateTime.now().add(const Duration(days: 60)),
    );
    print('Festività nei prossimi 60 giorni: ${year.map((e) => e.title)}');
    expect(year, isNotEmpty);
    // ...and an event in 5 minutes from a local calendar: Aura says it.
    final soon = DateTime.now().add(const Duration(minutes: 5));
    String two(int v) => v.toString().padLeft(2, '0');
    final ics = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    ics.listen((r) {
      r.response
        ..headers.contentType = ContentType('text', 'calendar')
        ..write(
          'BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART:${soon.year}'
          '${two(soon.month)}${two(soon.day)}T${two(soon.hour)}'
          '${two(soon.minute)}00\r\nSUMMARY:Chiamata con Luca\r\n'
          'END:VEVENT\r\nEND:VCALENDAR\r\n',
        )
        ..close();
    });
    await Connections.write(IcsCalendar.name, {
      'url': 'http://127.0.0.1:${ics.port}/cal.ics',
    });
    services.restartSources();
    for (var i = 0; i < 40 && !said.join(' ').contains('Luca'); i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    print('Aura ha detto: $said');
    expect(said.join(' '), contains('Chiamata con Luca'));
    expect(
      await run('agenda', {'quando': 'oggi'}),
      contains('Chiamata con Luca'),
    );
    await ics.close(force: true);

    // --- Home Assistant (local server speaking its REST API) ---
    final haCalls = <String>[];
    final ha = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    ha.listen((r) async {
      haCalls.add('${r.method} ${r.uri.path} ${await utf8.decodeStream(r)}');
      final ok = r.headers.value('authorization') == 'Bearer prova';
      r.response.statusCode = ok ? 200 : 401;
      r.response.write(
        r.uri.path == '/api/states'
            ? jsonEncode([
                {
                  'entity_id': 'light.studio',
                  'state': 'off',
                  'attributes': {'friendly_name': 'Luce studio'},
                },
              ])
            : '[]',
      );
      await r.response.close();
    });
    await Connections.write(HomeAssistant.name, {
      'url': 'http://127.0.0.1:${ha.port}',
      'token': 'prova',
    });
    expect(await HomeAssistant().test(), 'Collegata: 1 dispositivi.');
    expect(
      await run('casa', {'dispositivo': 'luce studio', 'azione': 'accendi'}),
      'fatto: Luce studio',
    );
    expect(haCalls.last, contains('/api/services/light/turn_on'));
    await ha.close(force: true);

    // --- Email (local IMAP server; a real mailbox needs the user's) ---
    final imap = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    imap.listen((c) {
      c.write('* OK pronto\r\n');
      c
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            final tag = line.split(' ').first;
            final cmd = line.substring(tag.length + 1);
            if (cmd.startsWith('SEARCH')) {
              c.write('* SEARCH 7\r\n$tag OK\r\n');
            } else if (cmd.startsWith('FETCH')) {
              c.write(
                '* 7 FETCH (BODY[HEADER.FIELDS (FROM SUBJECT DATE)] {60}\r\n'
                'From: Anna <anna@x.it>\r\nSubject: Riunione spostata\r\n\r\n)\r\n'
                '$tag OK\r\n',
              );
            } else {
              c.write('$tag OK\r\n');
              if (cmd.startsWith('LOGOUT')) c.close();
            }
          });
    });
    await Connections.write(ImapMail.name, {
      'email': 'prova@gmail.com',
      'password': 'x',
    });
    final mail = ImapMail(
      connect: (_) => Socket.connect(InternetAddress.loopbackIPv4, imap.port),
    );
    expect((await mail.unread()).single.toString(), 'Anna: Riunione spostata');
    await imap.close();

    // --- Routines and do-not-disturb ---
    expect(
      await run('crea_routine', {
        'nome': 'modalità prova',
        'passi': ['apri_app: Blocco note', 'non_disturbare: on'],
      }),
      contains('salvata'),
    );
    final routine = await run('avvia_routine', {'nome': 'prova'});
    expect(routine, contains('non disturbare attivo'));
    expect(brain.state.focusMode, isTrue);
    final toasts = await Process.run('reg.exe', [
      'query',
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\PushNotifications',
      '/v',
      'ToastEnabled',
    ]);
    expect('${toasts.stdout}', contains('0x0'));
    await Future<void>.delayed(const Duration(seconds: 2));
    final tasks = await Process.run('tasklist', [
      '/FI',
      'IMAGENAME eq notepad.exe',
    ]);
    expect('${tasks.stdout}'.toLowerCase(), contains('notepad.exe'));
    await Process.run('taskkill', ['/F', '/IM', 'notepad.exe']);
    // An alert while busy waits, then comes when the user is free again.
    brain.estimator.set(brain.state.copyWith(speakerAllowed: true));
    final held = await brain.onSignal(
      ContextSignal(
        kind: SignalKind.custom,
        at: DateTime.now(),
        summary: 'Il disco D: è quasi pieno.',
        urgency: 0.6,
      ),
    );
    expect(held.action, InterventionAction.hold);
    print('Fase di Aura prima della fine del non disturbare: ${brain.phase}');
    await run('non_disturbare', {'attivo': false});
    expect(brain.state.focusMode, isFalse);
    expect(said.last, contains('disco D'));
    print('Detto alla fine del non disturbare: ${said.last}');
    final toastsOn = await Process.run('reg.exe', [
      'query',
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\PushNotifications',
      '/v',
      'ToastEnabled',
    ]);
    expect('${toastsOn.stdout}', contains('0x1'));

    // --- Smart do-not-disturb probes and PC monitor ---
    final state = PcMonitor.notificationState();
    print(
      'Stato notifiche Windows: $state, microfono usato da altri: '
      '${await PcMonitor.microphoneInUseByOthers()}, occupato: '
      '${await PcMonitor.busyNow()}',
    );
    expect(state, inInclusiveRange(1, 7));
    print('passo: stato del PC');
    final pcStatus = await PcTools().status();
    expect(pcStatus.text, contains('disco'));

    print('passo: avvio con Windows');
    // --- Start with Windows ---
    expect(await Autostart.set(true), isTrue);
    expect(await Autostart.isOn(), isTrue);
    expect(await Autostart.set(false), isTrue);
    expect(await Autostart.isOn(), isFalse);

    for (final n in [
      IcsCalendar.name,
      HomeAssistant.name,
      ImapMail.name,
      Weather.name,
    ]) {
      await Connections.write(n, null);
    }
    print('passo: pulizia');
    note.deleteSync();
    pad.deleteSync();
    await sub.cancel();
    print('passo: chiusura servizi');
    await services.dispose();
    print('passo: fine');
    await memory.eraseAll();
  }, timeout: const Timeout(Duration(minutes: 15)));
}
