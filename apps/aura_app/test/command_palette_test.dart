import 'package:aura_app/src/prism/command_palette.dart';
import 'package:aura_app/src/prism/look_palette.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _p = LookPalette(
  Color(0xFF5EE7FF),
  Color(0xFFB57CFF),
  Color(0x22FFFFFF),
  Color(0x44FFFFFF),
);

void main() {
  final ran = <String>[];
  PaletteEntry e(String t, {String k = ''}) => PaletteEntry(
    title: t,
    icon: Icons.star,
    keywords: k,
    run: () => ran.add(t),
  );
  final all = [
    e('Impostazioni', k: 'voce cervello'),
    e('Meteo', k: 'previsioni città'),
    e('Sveglie e timer'),
  ];

  test('filter: accents, words, best first', () {
    expect(paletteFilter(all, 'citta').map((x) => x.title), ['Meteo']);
    expect(paletteFilter(all, 'tim').map((x) => x.title), ['Sveglie e timer']);
    expect(paletteFilter(all, 'voce').map((x) => x.title), ['Impostazioni']);
    expect(paletteFilter(all, 'zzz'), isEmpty);
    expect(paletteFilter(all, ''), hasLength(3));
  });

  testWidgets('type, arrows, Enter runs; unknown text asks Aura', (t) async {
    String? asked;
    Future<void> open() async {
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () => showCommandPalette(
                c,
                palette: _p,
                entries: all,
                onAsk: (q) => asked = q,
              ),
              child: const Text('apri'),
            ),
          ),
        ),
      );
      await t.tap(find.text('apri'));
      await t.pumpAndSettle();
    }

    await open();
    await t.enterText(find.byKey(const Key('palette-field')), 'e');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    final second = paletteFilter(all, 'e')[1].title;
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(ran.last, second);

    await open();
    await t.enterText(find.byKey(const Key('palette-field')), 'che ore sono');
    await t.pump();
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(asked, 'che ore sono');
  });
}
