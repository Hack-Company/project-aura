import 'package:aura_app/src/prism/live_wallpaper.dart';
import 'package:aura_app/src/prism/look_palette.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('wallpaper: drawn at the screen size', (t) async {
    final img = await t.runAsync(
      () => drawWallpaper(
        WallpaperScene(
          palette: LookPalette.of(AuraLook.prism, 0),
          now: DateTime(2026, 12, 17, 9),
          mood: 'mattina',
          weather: 'Sereno, 8 gradi',
          next: 'Prossimo: 10:00 Riunione',
        ),
        const Size(1280, 720),
      ),
    );
    expect((img!.width, img.height), (1280, 720));
  });

  test('wallpaper: remembers the old one and puts it back', () async {
    final calls = <String>[];
    final w = LiveWallpaper(
      InMemoryStore(),
      scene: () => WallpaperScene(
        palette: LookPalette.of(AuraLook.prism, 0),
        now: DateTime.now(),
      ),
      shell: (script, {arg = ''}) async {
        calls.add(arg);
        return script.contains('Get-ItemProperty') ? r'C:\foto\mare.jpg' : '';
      },
    );
    expect(await w.setOn(true), 'sfondo di Aura attivo');
    expect(await w.setOn(false), "sfondo tornato com'era");
    expect(calls.last, r'C:\foto\mare.jpg');
  });
}
