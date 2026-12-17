import 'package:aura_app/src/prism/aura_mood.dart';
import 'package:aura_app/src/prism/look_palette.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('mood from the context, the most important first', () {
    final noon = DateTime(2026, 12, 17, 13);
    expect(AuraMood.of(now: noon), AuraMood.normal);
    expect(AuraMood.of(now: DateTime(2026, 12, 17, 8)), AuraMood.morning);
    expect(AuraMood.of(now: DateTime(2026, 12, 17, 2)), AuraMood.night);
    expect(AuraMood.of(now: noon, rain: true), AuraMood.rain);
    expect(AuraMood.of(now: noon, focus: true, game: true), AuraMood.game);
    expect(
      AuraMood.of(now: noon, focus: true, urgent: true),
      AuraMood.alert,
    );
  });

  test('the hue it gives turns the accent to the mood colour', () {
    for (final look in AuraLook.values) {
      final h = AuraMood.focus.hueFor(look, 0.3);
      final a = HSVColor.fromColor(LookPalette.of(look, h).a).hue;
      expect((a - 222).abs() < 2 || (a - 222).abs() > 358, isTrue);
    }
    expect(AuraMood.normal.hueFor(AuraLook.prism, 0.3), 0.3);
  });
}
