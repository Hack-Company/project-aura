import 'dart:convert';
import 'dart:io';

import 'package:aura_app/src/adapters/connections.dart';
import 'package:aura_app/src/adapters/home_assistant.dart';
import 'package:aura_app/src/adapters/ics_calendar.dart';
import 'package:aura_app/src/adapters/imap_mail.dart';
import 'package:aura_app/src/adapters/weather.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() => Connections.override = {});
  tearDown(() => Connections.override = null);

  test(
    'Home Assistant: finds the device by name and calls the service',
    () async {
      Connections.override![HomeAssistant.name] = {
        'url': 'http://ha.local:8123',
        'token': 'abc',
      };
      final calls = <http.Request>[];
      final ha = HomeAssistant(
        client: MockClient((r) async {
          calls.add(r);
          expect(r.headers['Authorization'], 'Bearer abc');
          if (r.url.path == '/api/states') {
            return http.Response(
              jsonEncode([
                {
                  'entity_id': 'light.studio',
                  'state': 'off',
                  'attributes': {'friendly_name': 'Luce studio'},
                },
                {
                  'entity_id': 'sensor.temp',
                  'state': '21',
                  'attributes': {'friendly_name': 'Luce studio sensore'},
                },
                {
                  'entity_id': 'climate.casa',
                  'state': 'heat',
                  'attributes': {
                    'friendly_name': 'Termostato',
                    'current_temperature': 19.5,
                  },
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );
      expect(
        await ha.control('luce dello studio', 'accendi'),
        'fatto: Luce studio',
      );
      expect(calls.last.url.path, '/api/services/light/turn_on');
      expect(jsonDecode(calls.last.body), {'entity_id': 'light.studio'});
      await ha.control('termostato', 'imposta', value: 21);
      expect(calls.last.url.path, '/api/services/climate/set_temperature');
      expect(jsonDecode(calls.last.body)['temperature'], 21);
      expect(await ha.control('termostato', 'stato'), contains('19.5 gradi'));
    },
  );

  test('email: headers decoded, servers known', () {
    const fetch =
        '* 3 FETCH (BODY[HEADER.FIELDS (FROM SUBJECT DATE)] {120}\r\n'
        'From: =?UTF-8?B?TWFyY28gUm9zc2k=?= <marco@example.com>\r\n'
        'Subject: =?iso-8859-1?Q?Preventivo_pronto_=E8_urgente?=\r\n'
        'Date: Sat, 12 Dec 2026 09:15:00 +0100\r\n\r\n)\r\n'
        '* 4 FETCH (BODY[HEADER.FIELDS (FROM SUBJECT DATE)] {90}\r\n'
        'From: "Banca" <info@banca.it>\r\n'
        'Subject: Estratto\r\n conto\r\n\r\n)\r\na4 OK done\r\n';
    final h = ImapMail.parseHeaders(fetch);
    expect(h.first.from, 'Marco Rossi');
    expect(h.first.subject, 'Preventivo pronto è urgente');
    expect(h.first.date!.toUtc().hour, 8);
    expect(h.last.subject, 'Estratto conto');
    expect(ImapMail.serverFor('x@gmail.com'), 'imap.gmail.com');
    expect(ImapMail.serverFor('x@libero.it'), 'imapmail.libero.it');
  });

  test('email: a new message is prepared with mailto, never sent', () async {
    Uri? opened;
    final m = ImapMail(
      openUri: (u) async {
        opened = u;
        return true;
      },
    );
    final out = await m.compose('a@b.it', 'Ciao è', 'Testo & altro');
    expect(out, contains('premi Invia'));
    expect(
      opened.toString(),
      'mailto:a@b.it?subject=Ciao%20%C3%A8&body=Testo%20%26%20altro',
    );
  });

  test('email: unread over IMAP, read only', () async {
    final log = <String>[];
    final server = await fakeImap(log);
    Future<Socket> local(String host) {
      expect(host, 'imap.gmail.com');
      return Socket.connect(InternetAddress.loopbackIPv4, server.port);
    }

    Connections.override![ImapMail.name] = {
      'email': 'io@gmail.com',
      'password': 'giusta',
    };
    final mail = ImapMail(connect: local);
    final unread = await mail.unread();
    expect(unread.map((m) => m.toString()), [
      'Luca: Cena stasera?',
      'Anna: Fattura',
    ]);
    expect(log.any((l) => l.contains('EXAMINE INBOX')), isTrue);
    expect(log.any((l) => l.contains('BODY.PEEK')), isTrue);
    Connections.override![ImapMail.name] = {
      'email': 'io@gmail.com',
      'password': 'sbagliata',
    };
    expect(await mail.test(), contains('password per le app'));
    await server.close();
  });

  test('calendar: events, repeats and exceptions', () {
    const ics =
        'BEGIN:VCALENDAR\r\n'
        'BEGIN:VEVENT\r\nDTSTART:20261214T090000Z\r\nDTEND:20261214T100000Z\r\n'
        'SUMMARY:Dentista\\, studio Bianchi\r\nEND:VEVENT\r\n'
        'BEGIN:VEVENT\r\nDTSTART;TZID=Europe/Rome:20261207T093000\r\n'
        'DTEND;TZID=Europe/Rome:20261207T100000\r\n'
        'RRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=6\r\n'
        'EXDATE;TZID=Europe/Rome:20261209T093000\r\n'
        'SUMMARY:Riunione\r\n  team\r\nEND:VEVENT\r\n'
        'BEGIN:VEVENT\r\nDTSTART;VALUE=DATE:20261225\r\nSUMMARY:Natale\r\nEND:VEVENT\r\n'
        'END:VCALENDAR\r\n';
    final all = IcsCalendar.parse(ics, until: DateTime(2027));
    final meetings = all.where((e) => e.title.startsWith('Riunione')).toList();
    expect(meetings.length, 5); // 6 minus the exception
    expect(meetings.first.title, 'Riunione team');
    expect(meetings.map((e) => e.start.day), [7, 14, 16, 21, 23]);
    expect(
      all.firstWhere((e) => e.title.startsWith('Dentista')).title,
      'Dentista, studio Bianchi',
    );
    expect(all.firstWhere((e) => e.title == 'Natale').allDay, isTrue);
  });

  test('calendar: alert before an event', () async {
    final soon = DateTime.now().add(const Duration(minutes: 5));
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${soon.year}${two(soon.month)}${two(soon.day)}T'
        '${two(soon.hour)}${two(soon.minute)}00';
    Connections.override![IcsCalendar.name] = {
      'url': 'webcal://cal.example/x.ics',
    };
    final cal = IcsCalendar(
      client: MockClient((r) async {
        expect(r.url.scheme, 'https');
        return http.Response(
          'BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART:$stamp\r\n'
          'SUMMARY:Chiamata con Luca\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n',
          200,
        );
      }),
    );
    expect(await cal.isAvailable(), isTrue);
    final first = await cal.signals.first;
    expect(first.summary, contains('Chiamata con Luca'));
    expect(await cal.agenda('oggi'), contains('Chiamata con Luca'));
  });

  test('weather: a short spoken forecast', () {
    final now = DateTime(2026, 12, 12, 8);
    Map<String, Object?> at(int h, double t, String sky) => {
      'time': DateTime(2026, 12, 12, h).toUtc().toIso8601String(),
      'data': {
        'instant': {
          'details': {'air_temperature': t},
        },
        'next_1_hours': {
          'summary': {'symbol_code': sky},
        },
      },
    };
    final text = Weather.summarize('Milano', {
      'properties': {
        'timeseries': [
          at(8, 2.4, 'clearsky_day'),
          at(12, 8.6, 'fair_day'),
          at(18, 5.0, 'lightrain'),
        ],
      },
    }, now: now);
    expect(text, contains('Milano: ora 2 gradi, sereno'));
    expect(text, contains('tra 2 e 9 gradi'));
    expect(text, contains('poco nuvoloso'));
  });
}

/// A tiny IMAP server speaking just what Aura uses.
Future<ServerSocket> fakeImap(List<String> log) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((c) {
    c.write('* OK fake ready\r\n');
    c
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          log.add(line);
          final tag = line.split(' ').first;
          final cmd = line.substring(tag.length + 1);
          if (cmd.startsWith('LOGIN')) {
            c.write(
              cmd.contains('"giusta"')
                  ? '$tag OK logged in\r\n'
                  : '$tag NO [AUTHENTICATIONFAILED] Invalid credentials\r\n',
            );
          } else if (cmd.startsWith('EXAMINE')) {
            c.write('* 5 EXISTS\r\n$tag OK [READ-ONLY] done\r\n');
          } else if (cmd.startsWith('SEARCH')) {
            c.write('* SEARCH 4 5\r\n$tag OK done\r\n');
          } else if (cmd.startsWith('FETCH')) {
            c.write(
              '* 5 FETCH (BODY[HEADER.FIELDS (FROM SUBJECT DATE)] {80}\r\n'
              'From: Luca <luca@x.it>\r\nSubject: Cena stasera?\r\n'
              'Date: Sat, 12 Dec 2026 10:00:00 +0100\r\n\r\n)\r\n'
              '* 4 FETCH (BODY[HEADER.FIELDS (FROM SUBJECT DATE)] {80}\r\n'
              'From: Anna <anna@x.it>\r\nSubject: Fattura\r\n'
              'Date: Sat, 12 Dec 2026 09:00:00 +0100\r\n\r\n)\r\n'
              '$tag OK done\r\n',
            );
          } else if (cmd.startsWith('LOGOUT')) {
            c.write('* BYE\r\n$tag OK bye\r\n');
            c.close();
          }
        });
  });
  return server;
}
