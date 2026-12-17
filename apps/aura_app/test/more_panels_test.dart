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
}
