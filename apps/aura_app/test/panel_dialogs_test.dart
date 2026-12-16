import 'package:aura_app/src/prism/dashboard.dart';
import 'package:aura_app/src/prism/look_palette.dart';
import 'package:aura_app/src/prism/panel_dialogs.dart';
import 'package:aura_core/aura_core.dart';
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
}
