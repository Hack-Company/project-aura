import 'dart:math';

import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

/// Aura's visual identity: an abstract breathing light. Original design,
/// no faces, no references to existing characters.
class AuraOrb extends StatefulWidget {
  const AuraOrb({super.key, required this.phase, this.size = 160});
  final AuraPhase phase;
  final double size;

  @override
  State<AuraOrb> createState() => _AuraOrbState();
}

class _AuraOrbState extends State<AuraOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 3))
        ..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Color get _color => switch (widget.phase) {
        AuraPhase.idle => const Color(0xFF6C7BFF),
        AuraPhase.listening => const Color(0xFF29E0C0),
        AuraPhase.thinking => const Color(0xFFB57BFF),
        AuraPhase.speaking => const Color(0xFFFFB46C),
      };

  @override
  Widget build(BuildContext context) {
    final speed = widget.phase == AuraPhase.idle ? 1.0 : 3.0;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = sin(_c.value * 2 * pi * speed) * 0.5 + 0.5;
        final scale = 0.85 + 0.15 * t;
        return SizedBox.square(
          dimension: widget.size,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              width: widget.size * scale,
              height: widget.size * scale,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [
                  Colors.white.withValues(alpha: 0.9),
                  _color,
                  _color.withValues(alpha: 0.0),
                ], stops: const [0.0, 0.45, 1.0]),
                boxShadow: [
                  BoxShadow(
                      color: _color.withValues(alpha: 0.5),
                      blurRadius: 40 * scale,
                      spreadRadius: 4)
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
