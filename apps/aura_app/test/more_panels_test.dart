import 'package:aura_app/src/adapters/wifi.dart';
import 'package:aura_app/src/prism/dashboard.dart';
import 'package:aura_app/src/prism/look_palette.dart';
import 'package:aura_app/src/prism/more_panels.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _p = LookPalette(
  Color(0xFF5EE7FF),
  Color(0xFFB57CFF),
  Color(0x22FFFFFF),
  Color(0x44FFFFFF),
);

Future<void> _show(WidgetTester t, Widget w) async {
  t.view.physicalSize = const Size(1200, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SizedBox(width: 900, height: 680, child: w)),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('notes: write, search, pin, delete', (t) async {
    final notes = QuickNotes(InMemoryStore());
    await notes.add('Chiamare la banca');
    await _show(t, NotesPanel(notes: notes, palette: _p));
    expect(find.text('Chiamare la banca'), findsOneWidget);
    await t.enterText(
      find.byKey(const Key('notes-write')),
      'Regalo per Giulia',
    );
    await t.tap(find.byKey(const Key('notes-add')));
    await t.pumpAndSettle();
    expect((await notes.all()).first.text, 'Regalo per Giulia');
    await t.enterText(find.byKey(const Key('notes-find')), 'banca');
    await t.pumpAndSettle();
    expect(find.text('Regalo per Giulia'), findsNothing);
    await t.tap(find.byTooltip('Fissa in alto'));
    await t.pumpAndSettle();
    expect((await notes.all()).first.pinned, isTrue);
    await t.tap(find.byTooltip('Elimina'));
    await t.pumpAndSettle();
    expect(await notes.all(), hasLength(1));
  });
  testWidgets('places: tie the Wi-Fi to home, add a reminder', (t) async {
    final m = InMemoryStore();
    final life = LifeKit(m, Reminders(m))
      ..currentWifi = (() async => 'Rete-Casa');
    await _show(t, PlacesPanel(life: life, palette: _p));
    expect(find.text('Rete-Casa'), findsOneWidget);
    await t.tap(find.byKey(const Key('places-tie-casa')));
    await t.pumpAndSettle();
    expect(await life.wifiPlaces(), {'casa': 'Rete-Casa'});
    expect(find.text('Sei a: casa'), findsOneWidget);
    await t.enterText(find.byKey(const Key('places-text')), 'Innaffia');
    await t.tap(find.byKey(const Key('places-add')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('places-item-0')), findsOneWidget);
    expect((await life.placeReminders()).single.place, 'casa');
  });

  test('wifi name from netsh', () {
    expect(
      WifiName.parse(
        '    Nome                   : Wi-Fi\n'
        '    SSID                   : Casa Rossi 5G\n'
        '    BSSID                  : aa:bb:cc:dd:ee:ff\n',
      ),
      'Casa Rossi 5G',
    );
    expect(WifiName.parse('    Stato : disconnesso\n'), isNull);
  });
  testWidgets('focus: start a pomodoro with the shield, then stop', (t) async {
    final m = InMemoryStore();
    final focus = <int>[];
    DateTime? until;
    final d = Dashboard()
      ..pomodoro = Pomodoro(Reminders(m))
      ..setFocus = ((min) async {
        focus.add(min);
        until = min == 0 ? null : DateTime.now();
        return 'ok';
      })
      ..focusUntil = (() => until);
    await _show(t, FocusPanel(dashboard: d, palette: _p));
    expect(find.text('25:00'), findsOneWidget);
    await t.tap(find.text('2'));
    await t.tap(find.byKey(const Key('focus-start')));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(seconds: 1));
    expect(focus, [55]);
    expect(find.text('blocco 1 di 2'), findsOneWidget);
    await t.tap(find.byKey(const Key('focus-stop')));
    await t.pump(const Duration(milliseconds: 50));
    expect(focus, [55, 0]);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('evening: pending things, diary line saved', (t) async {
    final m = InMemoryStore();
    final now = DateTime.now();
    final d = Dashboard()
      ..diary = Diary(m)
      ..pendingReminders = (() async => [
        (
          key: 'k',
          at: now.add(const Duration(minutes: 30)),
          text: 'Chiama mamma',
          timer: false,
        ),
      ]);
    await _show(t, EveningPanel(dashboard: d, palette: _p));
    expect(find.textContaining('Chiama mamma'), findsOneWidget);
    await t.enterText(find.byKey(const Key('evening-diary')), 'Giornata piena');
    await t.tap(find.byKey(const Key('evening-diary-save')));
    await t.pumpAndSettle();
    expect(await Diary(m).read(now), contains('Giornata piena'));
  });
}
