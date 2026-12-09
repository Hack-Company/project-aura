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
  // Breathing is a pure scale of a cached picture: the glow is painted once
  // per color, not every frame (the blur is the expensive part on phones).
  // At rest the orb stands still: a screen redrawn 120 times a second
  // all day long warms the phone for nothing.
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: _period,
    value: 1,
  );

  @override
  void initState() {
    super.initState();
    _animate();
  }

  void _animate() {
    if (widget.phase == AuraPhase.idle) {
      _c
        ..stop()
        ..value = 1;
    } else {
      _c
        ..duration = _period
        ..repeat(reverse: true);
    }
  }

  late final Animation<double> _scale = Tween(
    begin: 0.85,
    end: 1.0,
  ).chain(CurveTween(curve: Curves.easeInOut)).animate(_c);

  Duration get _period => widget.phase == AuraPhase.idle
      ? const Duration(milliseconds: 1600)
      : const Duration(milliseconds: 500);

  @override
  void didUpdateWidget(AuraOrb old) {
    super.didUpdateWidget(old);
    if (old.phase != widget.phase) _animate();
  }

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
    final size = widget.size;
    return SizedBox.square(
      dimension: size,
      child: ScaleTransition(
        scale: _scale,
        child: RepaintBoundary(
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: _color),
            duration: const Duration(milliseconds: 400),
            builder: (context, color, _) {
              final c = color ?? _color;
              return Container(
                margin: EdgeInsets.all(size * 0.06),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      Colors.white.withValues(alpha: 0.9),
                      c,
                      c.withValues(alpha: 0.0),
                    ],
                    stops: const [0.0, 0.45, 1.0],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: c.withValues(alpha: 0.5),
                      blurRadius: 36,
                      spreadRadius: 4,
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
