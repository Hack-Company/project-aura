import 'package:aura_app/src/adapters/connections.dart';
import 'package:aura_app/src/adapters/ics_calendar.dart';
import 'package:aura_app/src/prism/event_sheet.dart';
import 'package:aura_app/src/prism/look_palette.dart';
import 'package:aura_core/aura_core.dart' hide CalendarEvent;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _p = LookPalette(
  Color(0xFF5EE7FF),
  Color(0xFFB57CFF),
  Color(0x22FFFFFF),
  Color(0x44FFFFFF),
);

void main() {
  setUp(() => Connections.override = {});
  tearDown(() => Connections.override = null);

  test('edits lie over the online calendar; a saved twin shows once', () {
    final a = CalendarEvent(
      'Dentista',
      DateTime(2026, 12, 18, 10),
      DateTime(2026, 12, 18, 11),
      uid: 'u1',
    );
    final b = CalendarEvent(
      'Palestra',
      DateTime(2026, 12, 18, 18),
      DateTime(2026, 12, 18, 19),
      uid: 'u2',
    );
    final moved = a.copyWith(start: DateTime(2026, 12, 18, 16), local: true);
    final out = IcsCalendar.applyEdits(
      [a, b],
      {
        'changed': {
          a.id: {
            'u': 'u1',
            't': moved.title,
            's': moved.start.toIso8601String(),
            'e': moved.end.toIso8601String(),
            'a': false,
          },
        },
        'deleted': [b.id],
        'added': [
          {
            'u': 'aura-1',
            't': 'dentista',
            's': a.start.toIso8601String(),
            'e': a.end.toIso8601String(),
          },
          {
            'u': 'aura-2',
            't': 'Cena',
            's': '2026-12-18T20:00:00.000',
            'e': '2026-12-18T22:00:00.000',
          },
        ],
      },
    );
    expect([for (final e in out) '${e.title} ${e.start.hour}'], [
      'Dentista 16',
      'Cena 20',
    ]);
    // Changing it again finds it by its first id.
    expect(out.first.id, a.id);
  });

  test('voice: move, then remove an event kept in Aura', () async {
    final cal = IcsCalendar()..memory = InMemoryStore();
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day).add(
      const Duration(days: 2),
    );
    await cal.create(
      'Riunione con Marco',
      day.add(const Duration(hours: 10)),
      day.add(const Duration(hours: 11)),
    );
    final tools = {for (final t in cal.tools) t.name: t};
    final r = await tools['modifica_evento']!.run({
      'cerca': 'riunione',
      'inizio': day.add(const Duration(hours: 16)).toIso8601String(),
      'luogo': 'Via Roma 1',
    });
    expect(r, contains('16:00'));
    var found = await cal.find('riunione');
    expect(found.single.start.hour, 16);
    expect(found.single.end.hour, 17);
    expect(found.single.location, 'Via Roma 1');
    expect(
      await tools['elimina_evento']!.run({'cerca': 'riunione'}),
      startsWith('tolto'),
    );
    found = await cal.find('riunione');
    expect(found, isEmpty);
  });

  testWidgets('event sheet: details, then edit and save', (tester) async {
    final cal = IcsCalendar()..memory = InMemoryStore();
    final start = DateTime.now().add(const Duration(days: 1));
    final e = await tester.runAsync(
      () => cal.create(
        'Cena',
        start,
        start.add(const Duration(hours: 2)),
        location: 'Da Gino',
        notes: 'Prenotato per 4',
      ),
    );
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var changed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EventSheet(
            calendar: cal,
            palette: _p,
            event: e,
            onChanged: () => changed = true,
          ),
        ),
      ),
    );
    expect(find.text('Cena'), findsOneWidget);
    expect(find.text('Da Gino'), findsOneWidget);
    expect(find.text('Prenotato per 4'), findsOneWidget);
    await tester.tap(find.byKey(const Key('event-edit')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('event-field-title')),
      'Cena di Natale',
    );
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('event-save')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(changed, isTrue);
    expect(find.text('Cena di Natale'), findsOneWidget);
    final found = await tester.runAsync(() => cal.find('natale'));
    expect(found!.single.location, 'Da Gino');
  });
}
