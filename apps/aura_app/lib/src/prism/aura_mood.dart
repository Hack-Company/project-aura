/// Aura's mood: the core takes a colour from what is going on (focus, a
/// game, the hour, rain, something urgent), then goes back to the user's
/// own colour. Switched off, the user's colour stays.
library;

import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

import 'look_palette.dart';

enum AuraMood {
  normal('come sempre', null),
  morning('mattina: calda', 38),
  evening('sera: rilassata', 300),
  night('notte: calma', 262),
  focus('concentrata', 222),
  game('in partita', 145),
  rain('piove', 205),
  alert('attenta: c\'è qualcosa di urgente', 8);

  const AuraMood(this.label, this.hueDeg);
  final String label;

  /// The colour of the core in this mood (degrees), null: the user's own.
  final double? hueDeg;

  static AuraMood of({
    required DateTime now,
    bool focus = false,
    bool game = false,
    bool urgent = false,
    bool rain = false,
  }) {
    if (urgent) return alert;
    if (game) return AuraMood.game;
    if (focus) return AuraMood.focus;
    final h = now.hour;
    if (h >= 23 || h < 6) return night;
    if (rain) return AuraMood.rain;
    if (h >= 6 && h < 10) return morning;
    if (h >= 19) return evening;
    return normal;
  }

  /// The hue setting (0..1) that turns [look]'s accent to this mood's
  /// colour; [userHue] when the mood has none.
  double hueFor(AuraLook look, double userHue) {
    final target = hueDeg;
    if (target == null) return userHue;
    final base = HSVColor.fromColor(LookPalette.of(look, 0).a).hue;
    return (((target - base) / 360) % 1 + 1) % 1;
  }
}
