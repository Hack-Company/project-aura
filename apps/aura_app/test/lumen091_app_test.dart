import 'dart:async';

import 'package:aura_app/src/adapters/ics_calendar.dart';
import 'package:aura_app/src/adapters/imap_mail.dart';
import 'package:aura_app/src/adapters/weather.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('calendar: the place of an event', () {
    final ev = IcsCalendar.parse(
      'BEGIN:VEVENT\r\nDTSTART:20261215T153000\r\nDTEND:20261215T163000\r\n'
      'SUMMARY:Colloquio\r\nLOCATION:Via Roma 1\\, Rimini\r\nEND:VEVENT',
      until: DateTime(2027),
    ).single;
    expect(ev.location, 'Via Roma 1, Rimini');
  });

  test('email: readable text from quoted-printable', () {
    const raw =
        '* 3 FETCH (BODY[TEXT] {80}\r\n'
        'Content-Type: text/plain; charset=utf-8\r\n'
        'Content-Transfer-Encoding: quoted-printable\r\n\r\n'
        'Ciao, ci vediamo alle 15 per il caff=C3=A8.\r\n--b\r\n';
    expect(ImapMail.plainText(raw), contains('caffè'));
  });

  test('weather: whole degrees do not break the forecast', () {
    final text = Weather.summarize('Cattolica', {
      'properties': {
        'timeseries': [
          {
            'time': DateTime(2026, 12, 15, 9).toUtc().toIso8601String(),
            'data': {
              'instant': {
                'details': {'air_temperature': 2},
              },
              'next_1_hours': {
                'summary': {'symbol_code': 'clearsky_day'},
              },
            },
          },
        ],
      },
    }, now: DateTime(2026, 12, 15, 8));
    expect(text, contains('Cattolica: ora 2 gradi, sereno'));
  });

  test('weather town changes reach the home widget', () async {
    final got = Completer<void>();
    final sub = Weather.townChanged.stream.listen((_) => got.complete());
    Weather.townChanged.add(null);
    await got.future.timeout(const Duration(seconds: 1));
    await sub.cancel();
  });
}
