import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

/// Colors of the interface around each look, turned by the user's hue so
/// panels and text match the core.
class LookPalette {
  const LookPalette(this.a, this.b, this.panel, this.edge);

  /// Accent gradient ends.
  final Color a, b;

  /// Panel fill and edge.
  final Color panel, edge;

  static LookPalette of(AuraLook look, double hue) {
    final base = switch (look) {
      AuraLook.prism => const LookPalette(
        Color(0xFF5EE7FF),
        Color(0xFFA78BFA),
        Color(0x6B0E162C),
        Color(0x2EA0C8FF),
      ),
      AuraLook.plasma => const LookPalette(
        Color(0xFFFF6AD5),
        Color(0xFF8C7BFF),
        Color(0x611E0C30),
        Color(0x33C896FF),
      ),
      AuraLook.fire => const LookPalette(
        Color(0xFFFFD27A),
        Color(0xFFFF7A2E),
        Color(0x6B1E0E08),
        Color(0x33FFA05A),
      ),
      AuraLook.nebula => const LookPalette(
        Color(0xFF6EA8FF),
        Color(0xFFE070FF),
        Color(0x6B0E142C),
        Color(0x2EA0B4FF),
      ),
    };
    if (hue == 0) return base;
    Color turn(Color c) {
      final h = HSVColor.fromColor(c);
      return h.withHue((h.hue + hue * 360) % 360).toColor();
    }

    return LookPalette(
      turn(base.a),
      turn(base.b),
      turn(base.panel),
      turn(base.edge),
    );
  }

  LinearGradient get gradient => LinearGradient(colors: [a, b]);
}
