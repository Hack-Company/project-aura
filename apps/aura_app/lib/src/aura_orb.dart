import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// The raymarched core (shaders/aura_core.frag), loaded once. Null until
/// loaded or where shaders are unavailable: the flat painter stands in.
ui.FragmentProgram? _program;
bool _programTried = false;
Future<void> _loadProgram() async {
  if (_programTried) return;
  _programTried = true;
  try {
    _program = await ui.FragmentProgram.fromAsset('shaders/aura_core.frag');
  } catch (_) {
    _program = null;
  }
}

/// Aura's visual identity: a luminous core inside tilted orbits and a
/// rotating instrument ring, drawn in real 3D perspective. Original design:
/// no faces, no references to existing characters.
///
/// At rest everything stands still (a frame redrawn all day long warms the
/// phone for nothing); while listening, thinking or speaking it moves.
class AuraOrb extends StatefulWidget {
  const AuraOrb({super.key, required this.phase, this.size = 160});
  final AuraPhase phase;
  final double size;

  static Color colorOf(AuraPhase phase) => switch (phase) {
    AuraPhase.idle => const Color(0xFF4FD8FF),
    AuraPhase.listening => const Color(0xFF3CFFB4),
    AuraPhase.thinking => const Color(0xFFA77BFF),
    AuraPhase.speaking => const Color(0xFFFFB45C),
  };

  @override
  State<AuraOrb> createState() => _AuraOrbState();
}

class _AuraOrbState extends State<AuraOrb> with SingleTickerProviderStateMixin {
  // One master clock in seconds. It runs faster when Aura is engaged and
  // slower at rest, without jumps when the pace changes.
  final _t = _Clock();
  late final _ticker = createTicker(_onTick);
  Duration _last = Duration.zero;

  double get _pace => switch (widget.phase) {
    AuraPhase.idle => 0.4,
    AuraPhase.listening => 1.0,
    AuraPhase.thinking => 0.8,
    AuraPhase.speaking => 0.9,
  };

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    _t.advance(dt.clamp(0, 0.1) * _pace);
  }

  @override
  void initState() {
    super.initState();
    _animate();
    if (!_programTried) {
      _loadProgram().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  /// On phones the core rests still while idle (battery and heat); on a PC
  /// it keeps drifting, like something alive.
  static bool get _alwaysLive =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  /// Accessibility "less motion": the core stands still.
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still != _still) {
      _still = still;
      _animate();
    }
  }

  void _animate() {
    if (_still || (widget.phase == AuraPhase.idle && !_alwaysLive)) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(AuraOrb old) {
    super.didUpdateWidget(old);
    if (old.phase != widget.phase) _animate();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final target = AuraOrb.colorOf(widget.phase);
    return SizedBox.square(
      dimension: size,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: target),
        duration: const Duration(milliseconds: 450),
        builder: (context, color, _) {
          final c = color ?? target;
          final program = _program;
          if (program != null) {
            return RepaintBoundary(
              child: CustomPaint(
                painter: _ShaderCorePainter(
                  program: program,
                  t: _t,
                  color: c,
                  phase: widget.phase,
                ),
              ),
            );
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              // The halo is the costly part (blur): it repaints only when
              // the color changes, never per frame.
              RepaintBoundary(
                child: Center(
                  child: Container(
                    width: size * 0.42,
                    height: size * 0.42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: c.withValues(alpha: 0.55),
                          blurRadius: size * 0.22,
                          spreadRadius: size * 0.02,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              RepaintBoundary(
                child: CustomPaint(
                  painter: _CorePainter(t: _t, color: c, phase: widget.phase),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Real 3D core from the shader, with the HUD instrument ring around it.
class _ShaderCorePainter extends CustomPainter {
  _ShaderCorePainter({
    required this.program,
    required this.t,
    required this.color,
    required this.phase,
  }) : _hud = _CorePainter(t: t, color: color, phase: phase, hudOnly: true),
       super(repaint: t);

  final ui.FragmentProgram program;
  final _Clock t;
  final Color color;
  final AuraPhase phase;
  final _CorePainter _hud;

  double get _energy => switch (phase) {
    AuraPhase.idle => 0.15,
    AuraPhase.listening => 1,
    AuraPhase.thinking => 0.7,
    AuraPhase.speaking => 0.85,
  };

  @override
  void paint(Canvas canvas, Size size) {
    final inner = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: size.width * 0.82,
      height: size.height * 0.82,
    );
    final shader = program.fragmentShader()
      ..setFloat(0, inner.width)
      ..setFloat(1, inner.height)
      ..setFloat(2, t.seconds)
      ..setFloat(3, color.r)
      ..setFloat(4, color.g)
      ..setFloat(5, color.b)
      ..setFloat(6, _energy);
    // The core fills an inner square; the HUD ring sits around it.
    canvas.save();
    canvas.translate(inner.left, inner.top);
    canvas.drawRect(Offset.zero & inner.size, Paint()..shader = shader);
    canvas.restore();
    _hud.paint(canvas, size);
  }

  @override
  bool shouldRepaint(_ShaderCorePainter old) =>
      old.color != color || old.phase != phase;
}

class _Clock extends ChangeNotifier {
  double seconds = 0;
  void advance(double dt) {
    seconds += dt;
    notifyListeners();
  }
}

class _Orbit {
  const _Orbit(this.radius, this.tiltX, this.tiltZ, this.speed, this.dashes);
  final double radius; // fraction of half the size
  final double tiltX, tiltZ; // radians
  final double speed; // turns per minute (negative: the other way)
  final int dashes; // 0 = solid
}

class _CorePainter extends CustomPainter {
  _CorePainter({
    required this.t,
    required this.color,
    required this.phase,
    this.hudOnly = false,
  }) : super(repaint: t);

  /// Only the instrument ring (the shader draws the core).
  final bool hudOnly;

  final _Clock t;
  final Color color;
  final AuraPhase phase;

  static const _orbits = [
    _Orbit(0.62, 1.15, 0.35, 9, 0),
    _Orbit(0.70, 1.30, -0.55, -6, 28),
    _Orbit(0.54, 0.95, 1.20, 13, 0),
  ];

  double get _energy => switch (phase) {
    AuraPhase.idle => 0,
    AuraPhase.listening => 1,
    AuraPhase.thinking => 0.7,
    AuraPhase.speaking => 0.85,
  };

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    final c = size.center(Offset.zero);
    final time = t.seconds;
    final pulse = phase == AuraPhase.idle
        ? 0.0
        : (math.sin(time * (phase == AuraPhase.speaking ? 9 : 5)) + 1) / 2;

    _instrumentRing(canvas, c, r, time);
    if (hudOnly) return;

    // Orbits: the far half behind the core, the near half in front.
    final segments = [for (final o in _orbits) ..._orbit(c, r, o, time)];
    for (final s in segments.where((s) => s.z > 0)) {
      _drawSegment(canvas, s);
    }
    _core(canvas, c, r * (0.30 + 0.025 * pulse * _energy));
    for (final s in segments.where((s) => s.z <= 0)) {
      _drawSegment(canvas, s);
    }
  }

  /// Outer HUD ring: fine ticks, three arcs turning at their own pace.
  void _instrumentRing(Canvas canvas, Offset c, double r, double time) {
    final tick = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..strokeWidth = 1;
    final outer = r * 0.97;
    for (var i = 0; i < 72; i++) {
      final a = i * math.pi / 36 + time * 0.05;
      final inner = outer - (i % 6 == 0 ? r * 0.06 : r * 0.03);
      final d = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + d * inner, c + d * outer, tick);
    }
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final rect = Rect.fromCircle(center: c, radius: r * 0.86);
    const arcs = [(0.0, 1.1, 0.35), (2.3, 0.6, -0.55), (4.0, 1.4, 0.22)];
    for (final (start, sweep, speed) in arcs) {
      arc
        ..strokeWidth = r * 0.025
        ..color = color.withValues(alpha: 0.55 + 0.35 * _energy);
      canvas.drawArc(rect, start + time * speed, sweep, false, arc);
    }
  }

  void _core(Canvas canvas, Offset c, double radius) {
    // Lit from the upper left: a bright highlight, a deep colored body
    // and a thin rim, which is what reads as a sphere and not a disc.
    final body = Rect.fromCircle(center: c, radius: radius);
    canvas.drawCircle(
      c,
      radius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.4),
          radius: 1.05,
          colors: [
            Colors.white,
            Color.lerp(color, Colors.white, 0.35)!,
            color,
            Color.lerp(color, const Color(0xFF050814), 0.75)!,
          ],
          stops: const [0.0, 0.18, 0.55, 1.0],
        ).createShader(body),
    );
    canvas.drawCircle(
      c,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = radius * 0.05
        ..color = Colors.white.withValues(alpha: 0.35),
    );
    // Latitude lines give the core its volume.
    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.18);
    for (final k in [-0.5, 0.0, 0.5]) {
      final y = c.dy + k * radius;
      final w = radius * math.sqrt(1 - k * k);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(c.dx, y), width: w * 2, height: w * 0.5),
        grid,
      );
    }
  }

  List<_Seg> _orbit(Offset c, double r, _Orbit o, double time) {
    const n = 72;
    final spin = time * o.speed / 60 * 2 * math.pi;
    final radius = o.radius * r;
    final cx = math.cos(o.tiltX), sx = math.sin(o.tiltX);
    final cz = math.cos(o.tiltZ), sz = math.sin(o.tiltZ);
    const focal = 3.2; // in radii: mild perspective
    (Offset, double) project(double a) {
      // Circle in its own plane, tilted around X then around Z.
      var x = math.cos(a) * radius, y = math.sin(a) * radius, z = 0.0;
      final y1 = y * cx - z * sx, z1 = y * sx + z * cx;
      y = y1;
      z = z1;
      final x2 = x * cz - y * sz, y2 = x * sz + y * cz;
      x = x2;
      y = y2;
      final p = focal * r / (focal * r + z);
      return (c + Offset(x * p, y * p), z / radius);
    }

    final out = <_Seg>[];
    var (prev, prevZ) = project(spin);
    for (var i = 1; i <= n; i++) {
      final (p, z) = project(spin + i * 2 * math.pi / n);
      final dashed = o.dashes > 0 && (i * o.dashes ~/ n).isOdd;
      if (!dashed) {
        out.add(_Seg(prev, p, (z + prevZ) / 2, color, r * 0.012));
      }
      prev = p;
      prevZ = z;
    }
    // A bright node travelling on the orbit.
    final (node, nz) = project(spin * 2.5);
    out.add(_Seg(node, node, nz, Colors.white, r * 0.035));
    return out;
  }

  void _drawSegment(Canvas canvas, _Seg s) {
    // Far = dim and thin, near = bright and thick.
    final near = (1 - s.z) / 2; // 0 far .. 1 near
    final paint = Paint()
      ..color = s.color.withValues(alpha: 0.18 + 0.7 * near)
      ..strokeWidth = s.width * (0.6 + 0.8 * near)
      ..strokeCap = StrokeCap.round;
    if (s.a == s.b) {
      canvas.drawCircle(s.a, s.width * (0.6 + 0.6 * near), paint);
    } else {
      canvas.drawLine(s.a, s.b, paint);
    }
  }

  @override
  bool shouldRepaint(_CorePainter old) =>
      old.color != color || old.phase != phase;
}

class _Seg {
  _Seg(this.a, this.b, this.z, this.color, this.width);
  final Offset a, b;
  final double z;
  final Color color;
  final double width;
}

/// Backdrop: deep space gradient and a perspective grid floor fading into
/// the horizon. Painted once; it never animates.
class AuraBackdrop extends StatelessWidget {
  const AuraBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const RepaintBoundary(child: CustomPaint(painter: _BackdropPainter())),
        child,
      ],
    );
  }
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -0.45),
          radius: 1.2,
          colors: [Color(0xFF13203A), Color(0xFF070A14), Color(0xFF03040A)],
          stops: [0.0, 0.6, 1.0],
        ).createShader(rect),
    );
    // Grid floor on the lower third, lines converging to a vanishing point.
    final horizon = size.height * 0.68;
    final vp = Offset(size.width / 2, horizon);
    final line = Paint()..strokeWidth = 1;
    for (var i = -12; i <= 12; i++) {
      final x = size.width / 2 + i * size.width / 8;
      line.color = const Color(0xFF4FD8FF).withValues(alpha: 0.07);
      canvas.drawLine(vp, Offset(x, size.height), line);
    }
    for (var k = 1; k <= 9; k++) {
      final f = math.pow(k / 9, 2.2).toDouble();
      final y = horizon + (size.height - horizon) * f;
      line.color = const Color(0xFF4FD8FF).withValues(alpha: 0.03 + 0.07 * f);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter old) => false;
}
