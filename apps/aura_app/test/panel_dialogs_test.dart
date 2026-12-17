import 'package:aura_app/src/adapters/ics_calendar.dart';
import 'package:aura_app/src/adapters/weather.dart';
import 'package:aura_app/src/prism/dashboard.dart';
import 'package:aura_app/src/prism/look_palette.dart';
import 'package:aura_app/src/prism/panel_dialogs.dart';
import 'package:aura_core/aura_core.dart' hide CalendarEvent;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _p = LookPalette(
  Color(0xFF5EE7FF),
  Color(0xFFB57CFF),
  Color(0x22FFFFFF),
  Color(0x44FFFFFF),
);

Future<void> _show(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SizedBox(width: 900, height: 800, child: child)),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('calendar: month by default, switches to week and day', (
    tester,
  ) async {
    await _show(
      tester,
      CalendarPanel(calendar: null, palette: _p, today: DateTime(2026, 12, 17)),
    );
    expect(find.text('dicembre 2026'), findsOneWidget);
    await tester.tap(find.text('Settimana'));
    await tester.pump();
    expect(find.textContaining('14 dicembre'), findsOneWidget);
    await tester.tap(find.text('Giorno'));
    await tester.pump();
    expect(find.text('gio 17 dicembre 2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Avanti'));
    await tester.pump();
    expect(find.text('ven 18 dicembre 2026'), findsOneWidget);
  });

  testWidgets('shopping list: written by hand, edited, removed exactly', (
    tester,
  ) async {
    final store = InMemoryStore();
    final life = LifeKit(store, Reminders(store));
    await life.addToList('spesa', ['latte di soia']);
    final d = Dashboard()..life = life;
    await _show(tester, ShoppingPanel(dashboard: d, palette: _p));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();

    await tester.enterText(
      find.byKey(const Key('shopping-field')),
      'latte, pane e uova',
    );
    await tester.tap(find.byKey(const Key('shopping-add')));
    await tester.pump();
    expect(await life.listItems('spesa'), [
      'latte di soia',
      'latte',
      'pane',
      'uova',
    ]);
    await tester.pump();

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('shopping-latte')),
        matching: find.byTooltip('Elimina'),
      ),
    );
    await tester.pump();
    // "latte" goes, "latte di soia" stays.
    expect(await life.listItems('spesa'), ['latte di soia', 'pane', 'uova']);
  });

  testWidgets('alarms: two tabs, a timer is added and cancelled', (
    tester,
  ) async {
    final store = InMemoryStore();
    final r = Reminders(store);
    final d = Dashboard()..reminders = r;
    await _show(tester, AlarmsPanel(dashboard: d, palette: _p));
    expect(find.text('Sveglie'), findsOneWidget);
    expect(find.text('Timer'), findsOneWidget);

    await tester.tap(find.text('Timer'));
    await tester.pump();
    await tester.tap(find.text('5 min'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('alarm-add')));
    await tester.pump();
    final pending = await r.pending();
    expect(pending, hasLength(1));
    expect(pending.single.timer, isTrue);
    expect(pending.single.text, 'timer di 5 minuti');
    await tester.pump();
    expect(find.text('timer di 5 minuti'), findsOneWidget);

    await tester.tap(find.byTooltip('Annulla'));
    await tester.pump();
    expect(await r.pending(), isEmpty);
  });

  testWidgets('alarm clock: hour on the face, then minutes, then set', (
    tester,
  ) async {
    final store = InMemoryStore();
    final r = Reminders(store);
    final d = Dashboard()..reminders = r;
    await _show(tester, AlarmsPanel(dashboard: d, palette: _p));
    final face = find.byKey(const Key('clock-face'));
    final box = tester.getRect(face);
    // Outer ring, at 3 o'clock: hour 3.
    await tester.tapAt(box.center + Offset(box.width * 0.4, 0));
    await tester.pump();
    // Now minutes: at the bottom, 30.
    await tester.tapAt(box.center + Offset(0, box.height * 0.4));
    await tester.pump();
    expect(find.text('Imposta sveglia alle 03:30'), findsOneWidget);
    await tester.tap(find.byKey(const Key('alarm-add')));
    await tester.pump();
    final a = (await r.pending()).single;
    expect((a.at.hour, a.at.minute, a.timer), (3, 30, false));
  });

  test('grid hours: 8 to 20, widened by the events', () {
    final day = DateTime(2026, 12, 17);
    expect(gridHours(const []), (8, 20));
    expect(
      gridHours([
        CalendarEvent(
          'a',
          day.add(const Duration(hours: 6, minutes: 30)),
          day.add(const Duration(hours: 7)),
        ),
        CalendarEvent(
          'b',
          day.add(const Duration(hours: 21)),
          day.add(const Duration(hours: 22, minutes: 15)),
        ),
      ]),
      (6, 23),
    );
  });

  testWidgets('week view: hours down the side, event in its slot', (
    tester,
  ) async {
    final day = DateTime(2026, 12, 17);
    await _show(
      tester,
      TimeGrid(
        days: [for (var i = 0; i < 7; i++) day.add(Duration(days: i - 3))],
        events: [
          CalendarEvent(
            'Colloquio',
            day.add(const Duration(hours: 11, minutes: 30)),
            day.add(const Duration(hours: 12)),
          ),
        ],
        today: day,
        palette: _p,
      ),
    );
    expect(find.text('08:00'), findsOneWidget);
    expect(find.text('19:00'), findsOneWidget);
    expect(find.textContaining('Colloquio'), findsOneWidget);
    final ev = tester.getRect(find.textContaining('Colloquio'));
    final at11 = tester.getRect(find.text('11:00'));
    final at12 = tester.getRect(find.text('12:00'));
    expect(ev.top, greaterThan(at11.top));
    expect(ev.top, lessThan(at12.top));
  });

  test('weather outlook from Open-Meteo', () {
    final o = WeatherOutlook.parse('Cattolica', {
      'current': {
        'temperature_2m': 5.2,
        'apparent_temperature': 2.1,
        'relative_humidity_2m': 80,
        'wind_speed_10m': 12.4,
        'weather_code': 3,
        'is_day': 0,
      },
      'hourly': {
        'time': ['2026-12-17T00:00', '2026-12-17T01:00', '2026-12-17T02:00'],
        'temperature_2m': [5.0, 4.6, 4.1],
        'weather_code': [3, 61, 61],
        'precipitation_probability': [5, 60, 70],
      },
      'daily': {
        'time': ['2026-12-17', '2026-12-18'],
        'temperature_2m_min': [4.0, 3.0],
        'temperature_2m_max': [12.0, 10.0],
        'weather_code': [3, 61],
        'precipitation_probability_max': [20, 80],
        'sunrise': ['2026-12-17T07:30', '2026-12-18T07:31'],
        'sunset': ['2026-12-17T16:40', '2026-12-18T16:40'],
      },
    }, now: DateTime(2026, 12, 17, 1, 10));
    expect(o.condition, 'nuvoloso');
    expect(o.day, isFalse);
    expect(o.hours.map((h) => h.at.hour), [1, 2]);
    expect(o.days, hasLength(2));
    expect(o.days[1].rain, 80);
  });

  testWidgets('weather panel: now, hours and days', (tester) async {
    final o = WeatherOutlook.parse('Cattolica', {
      'current': {'temperature_2m': 5.2, 'weather_code': 3},
      'daily': {
        'time': ['2026-12-17', '2026-12-18', '2026-12-19'],
        'temperature_2m_min': [4.0, 3.0, 2.0],
        'temperature_2m_max': [12.0, 10.0, 9.0],
        'weather_code': [3, 61, 0],
        'precipitation_probability_max': [20, 80, 0],
      },
    });
    await _show(tester, WeatherPanel(load: () async => o, palette: _p));
    await tester.pump();
    expect(find.text('5°'), findsOneWidget);
    expect(find.text('Nuvoloso'), findsOneWidget);
    expect(find.text('Oggi'), findsOneWidget);
    expect(find.text('Domani'), findsOneWidget);
    expect(find.text('80%'), findsOneWidget);
  });

  testWidgets('home shopping list in columns', (tester) async {
    await _show(
      tester,
      SizedBox(
        width: 360,
        child: ShoppingColumns(
          items: const ['a', 'b', 'c', 'd', 'e', 'f'],
          palette: _p,
        ),
      ),
    );
    // Three columns of two: "b" under "a", "c" to the right of "a".
    final a = tester.getRect(find.text('a'));
    final c = tester.getRect(find.text('c'));
    final b = tester.getRect(find.text('b'));
    expect(c.left, greaterThan(a.left));
    expect(c.top, a.top);
    expect(b.top, greaterThan(a.top));
  });
}
