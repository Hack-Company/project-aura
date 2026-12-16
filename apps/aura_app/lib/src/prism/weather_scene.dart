// Animated 3D-looking weather picture and coloured readout for the
// weather widget. Painted by hand (no images, no shaders): a lit sphere
// for the sun or moon, layered shaded puffs for clouds, falling rain or
// snow, a flash for storms. About 20 frames per second, nothing at rest
// when the system asks for reduced motion.

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// What the sky looks like, from the Italian summary text.
enum Sky { clear, partly, cloudy, fog, drizzle, rain, snow, storm }

/// The parts of "Roma: ora 12 gradi, sereno; oggi tra 8 e 15 gradi,
/// più tardi pioggia (dati ...)".
class WeatherReading {
  const WeatherReading({
    this.now,
    this.min,
    this.max,
    this.condition,
    this.later,
    required this.sky,
  });

  final int? now, min, max;
  final String? condition, later;
  final Sky sky;

  static WeatherReading? parse(String text) {
    final m = RegExp(r'ora (-?\d+) gradi, ([^;]*)').firstMatch(text);
    if (m == null) return null;
    final range = RegExp(r'tra (-?\d+) e (-?\d+) gradi').firstMatch(text);
    final later = RegExp(r'più tardi ([^(]+)').firstMatch(text);
    final cond = m.group(2)!.trim();
    return WeatherReading(
      now: int.parse(m.group(1)!),
      min: range == null ? null : int.parse(range.group(1)!),
      max: range == null ? null : int.parse(range.group(2)!),
      condition: cond.isEmpty ? null : cond,
      later: later?.group(1)!.trim(),
      sky: skyOf(cond),
    );
  }

  static Sky skyOf(String s) {
    final t = s.toLowerCase();
    if (t.contains('tempor')) return Sky.storm;
    if (t.contains('neve') || t.contains('nevi')) return Sky.snow;
    if (t.contains('pioviggine')) return Sky.drizzle;
    if (t.contains('piog') || t.contains('rovesc')) return Sky.rain;
    if (t.contains('nebbia') || t.contains('foschia')) return Sky.fog;
    if (t.contains('poco') || t.contains('parz') || t.contains('variab')) {
      return Sky.partly;
    }
    if (t.contains('nuvol') || t.contains('copert')) return Sky.cloudy;
    return Sky.clear;
  }
}

/// Colour for a temperature: icy blue, fresh teal, mild green, warm amber,
/// hot red.
Color tempColor(int c) {
  const stops = <(double, Color)>[
    (-5, Color(0xFF8EC9FF)),
    (5, Color(0xFF7FE0E6)),
    (15, Color(0xFFA8E68A)),
    (24, Color(0xFFFFC15E)),
    (33, Color(0xFFFF6B4A)),
  ];
  final v = c.toDouble();
  if (v <= stops.first.$1) return stops.first.$2;
  for (var i = 1; i < stops.length; i++) {
    if (v <= stops[i].$1) {
      final a = stops[i - 1], b = stops[i];
      return Color.lerp(a.$2, b.$2, (v - a.$1) / (b.$1 - a.$1))!;
    }
  }
  return stops.last.$2;
}

/// Colour for the sky words.
Color skyColor(Sky s) => switch (s) {
  Sky.clear => const Color(0xFFFFD36B),
  Sky.partly => const Color(0xFFFFE3A3),
  Sky.cloudy => const Color(0xFFC9D3E0),
  Sky.fog => const Color(0xFFB8C0C8),
  Sky.drizzle || Sky.rain => const Color(0xFF7DB8FF),
  Sky.snow => const Color(0xFFE6F3FF),
  Sky.storm => const Color(0xFFC59BFF),
};

/// Picture plus coloured readout. Falls back to plain text when the
/// summary has an unknown shape.
class WeatherView extends StatelessWidget {
  const WeatherView({super.key, required this.text, this.night});
  final String text;

  /// Forced for tests; otherwise from the clock.
  final bool? night;

  @override
  Widget build(BuildContext context) {
    final r = WeatherReading.parse(text);
    if (r == null) return Text(text, style: const TextStyle(height: 1.4));
    final h = DateTime.now().hour;
    final dark = night ?? (h >= 20 || h < 7);
    return Row(
      children: [
        WeatherScene(sky: r.sky, night: dark, size: 84),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (r.now case final n?)
                Text(
                  '$n°',
                  key: const Key('weather-now'),
                  style: TextStyle(
                    fontSize: 34,
                    height: 1.05,
                    fontWeight: FontWeight.w300,
                    color: tempColor(n),
                    shadows: [
                      Shadow(color: tempColor(n).withAlpha(90), blurRadius: 14),
                    ],
                  ),
                ),
              if (r.condition case final c?)
                Text(
                  c[0].toUpperCase() + c.substring(1),
                  style: TextStyle(
                    color: skyColor(r.sky),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              if (r.min != null && r.max != null)
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '↓ ${r.min}°',
                        style: TextStyle(color: tempColor(r.min!)),
                      ),
                      const TextSpan(text: '   '),
                      TextSpan(
                        text: '↑ ${r.max}°',
                        style: TextStyle(color: tempColor(r.max!)),
                      ),
                    ],
                  ),
                  style: const TextStyle(height: 1.5),
                ),
              if (r.later case final l?)
                Text(
                  'Più tardi $l',
                  style: TextStyle(
                    color: skyColor(WeatherReading.skyOf(l)),
                    fontSize: 12.5,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The animated picture. Throttled to ~20 fps and still when animations
/// are off.
class WeatherScene extends StatefulWidget {
  const WeatherScene({
    super.key,
    required this.sky,
    this.night = false,
    this.size = 84,
  });
  final Sky sky;
  final bool night;
  final double size;

  @override
  State<WeatherScene> createState() => _WeatherSceneState();
}

class _WeatherSceneState extends State<WeatherScene>
    with SingleTickerProviderStateMixin {
  late final _ticker = createTicker(_tick);
  final _t = ValueNotifier<double>(0);
  Duration _last = Duration.zero;

  void _tick(Duration d) {
    if (d - _last < const Duration(milliseconds: 50)) return;
    _last = d;
    _t.value = d.inMicroseconds / 1e6;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still && _ticker.isActive) _ticker.stop();
    if (!still && !_ticker.isActive) _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox.square(
      dimension: widget.size,
      child: CustomPaint(
        key: const Key('weather-scene'),
        painter: _ScenePainter(widget.sky, widget.night, _t),
      ),
    ),
  );
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.sky, this.night, this.t) : super(repaint: t);
  final Sky sky;
  final bool night;
  final ValueNotifier<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final time = t.value;
    final heavy = switch (sky) {
      Sky.cloudy || Sky.rain || Sky.storm || Sky.snow || Sky.drizzle => true,
      _ => false,
    };
    // Sun or moon, behind the clouds.
    if (sky == Sky.clear || sky == Sky.partly || sky == Sky.drizzle) {
      final c = heavy || sky == Sky.partly
          ? Offset(s * 0.34, s * 0.34)
          : Offset(s * 0.5, s * 0.46);
      final r = heavy || sky == Sky.partly ? s * 0.2 : s * 0.25;
      night ? _moon(canvas, c, r) : _sun(canvas, c, r, time);
    }
    switch (sky) {
      case Sky.clear:
        break;
      case Sky.partly:
        _cloud(canvas, Offset(s * 0.58, s * 0.62), s * 0.34, time, 0);
      case Sky.cloudy:
        _cloud(
          canvas,
          Offset(s * 0.38, s * 0.42),
          s * 0.28,
          time,
          1.3,
          shade: 0.78,
        );
        _cloud(canvas, Offset(s * 0.56, s * 0.6), s * 0.38, time, 0);
      case Sky.fog:
        _fog(canvas, s, time);
      case Sky.drizzle || Sky.rain:
        _cloud(
          canvas,
          Offset(s * 0.52, s * 0.42),
          s * 0.4,
          time,
          0,
          shade: 0.72,
        );
        _rain(canvas, s, time, sky == Sky.rain ? 9 : 5);
      case Sky.snow:
        _cloud(
          canvas,
          Offset(s * 0.52, s * 0.4),
          s * 0.4,
          time,
          0,
          shade: 0.85,
        );
        _snow(canvas, s, time);
      case Sky.storm:
        _cloud(
          canvas,
          Offset(s * 0.52, s * 0.4),
          s * 0.42,
          time,
          0,
          shade: 0.5,
        );
        _rain(canvas, s, time, 7);
        _bolt(canvas, s, time);
    }
  }

  void _sun(Canvas canvas, Offset c, double r, double time) {
    final pulse = 1 + 0.06 * math.sin(time * 1.6);
    canvas.drawCircle(
      c,
      r * 1.9 * pulse,
      Paint()
        ..shader = RadialGradient(
          colors: const [Color(0x66FFC34D), Color(0x00FFB020)],
        ).createShader(Rect.fromCircle(center: c, radius: r * 1.9 * pulse)),
    );
    // Slowly turning rays.
    final rays = Paint()
      ..color = const Color(0x55FFD27A)
      ..strokeWidth = r * 0.09
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 10; i++) {
      final a = time * 0.25 + i * math.pi / 5;
      final d = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + d * r * 1.25, c + d * r * 1.55, rays);
    }
    // The ball: lit from the top left, darker rim.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.4),
          radius: 1.0,
          colors: const [
            Color(0xFFFFF6C8),
            Color(0xFFFFD150),
            Color(0xFFF59A1E),
            Color(0xFFC2560C),
          ],
          stops: const [0, 0.35, 0.8, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
  }

  void _moon(Canvas canvas, Offset c, double r) {
    canvas.drawCircle(
      c,
      r * 1.7,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x33CFE3FF), Color(0x00CFE3FF)],
        ).createShader(Rect.fromCircle(center: c, radius: r * 1.7)),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.4, -0.4),
          colors: [Color(0xFFF4F7FF), Color(0xFFC9D2E6), Color(0xFF7D8AA8)],
          stops: [0, 0.6, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    final crater = Paint()..color = const Color(0x22404A66);
    canvas.drawCircle(c + Offset(r * 0.25, r * 0.1), r * 0.18, crater);
    canvas.drawCircle(c + Offset(-r * 0.2, r * 0.35), r * 0.11, crater);
    canvas.drawCircle(c + Offset(-r * 0.05, -r * 0.35), r * 0.08, crater);
  }

  /// A cloud as overlapping lit spheres, drifting a little.
  void _cloud(
    Canvas canvas,
    Offset c,
    double w,
    double time,
    double phase, {
    double shade = 1,
  }) {
    final dx = math.sin(time * 0.5 + phase) * w * 0.06;
    final o = c + Offset(dx, 0);
    final puffs = <(Offset, double)>[
      (Offset(-w * 0.55, w * 0.12), w * 0.34),
      (Offset(-w * 0.15, -w * 0.12), w * 0.46),
      (Offset(w * 0.3, -w * 0.02), w * 0.38),
      (Offset(w * 0.62, w * 0.16), w * 0.3),
      (Offset(0, w * 0.22), w * 0.36),
    ];
    // Soft shadow under the cloud.
    canvas.drawOval(
      Rect.fromCenter(
        center: o + Offset(0, w * 0.55),
        width: w * 2.1,
        height: w * 0.28,
      ),
      Paint()
        ..color = const Color(0x33000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    Color tone(int v) {
      final k = (v * shade).round().clamp(0, 255);
      return Color.fromARGB(255, k, k, (k + 8).clamp(0, 255));
    }

    for (final (d, r) in puffs) {
      final p = o + d;
      canvas.drawCircle(
        p,
        r,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-0.3, -0.5),
            radius: 1.05,
            colors: [tone(255), tone(226), tone(150)],
            stops: const [0, 0.55, 1],
          ).createShader(Rect.fromCircle(center: p, radius: r)),
      );
    }
  }

  void _rain(Canvas canvas, double s, double time, int n) {
    final p = Paint()
      ..strokeWidth = s * 0.022
      ..strokeCap = StrokeCap.round
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x007DB8FF), Color(0xFF9CCBFF)],
      ).createShader(Rect.fromLTWH(0, s * 0.55, s, s * 0.45));
    for (var i = 0; i < n; i++) {
      final x = s * (0.24 + 0.55 * i / (n - 1));
      final f = (time * 1.4 + i * 0.37) % 1;
      final y = s * (0.62 + 0.34 * f);
      canvas.drawLine(Offset(x - s * 0.02, y), Offset(x, y + s * 0.09), p);
    }
  }

  void _snow(Canvas canvas, double s, double time) {
    final p = Paint()..color = const Color(0xF2FFFFFF);
    for (var i = 0; i < 8; i++) {
      final f = (time * 0.35 + i * 0.29) % 1;
      final x = s * (0.24 + 0.08 * i) + math.sin(time * 2 + i) * s * 0.03;
      final y = s * (0.62 + 0.36 * f);
      canvas.drawCircle(Offset(x, y), s * (0.022 + 0.008 * (i % 3)), p);
    }
  }

  void _bolt(Canvas canvas, double s, double time) {
    final phase = time % 3.2;
    if (phase > 0.28) return;
    final a = (1 - phase / 0.28);
    final path = Path()
      ..moveTo(s * 0.55, s * 0.58)
      ..lineTo(s * 0.45, s * 0.76)
      ..lineTo(s * 0.53, s * 0.76)
      ..lineTo(s * 0.44, s * 0.96)
      ..lineTo(s * 0.62, s * 0.72)
      ..lineTo(s * 0.54, s * 0.72)
      ..lineTo(s * 0.62, s * 0.58)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = Color.fromRGBO(255, 230, 120, a)
        ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 3),
    );
  }

  void _fog(Canvas canvas, double s, double time) {
    for (var i = 0; i < 4; i++) {
      final dx = math.sin(time * 0.4 + i * 1.7) * s * 0.08;
      final y = s * (0.3 + 0.16 * i);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(s * 0.12 + dx, y, s * 0.76, s * 0.08),
          Radius.circular(s * 0.04),
        ),
        Paint()
          ..shader = LinearGradient(
            colors: [
              const Color(0x00DDE3EA),
              Color.fromRGBO(221, 227, 234, 0.75 - i * 0.12),
              const Color(0x00DDE3EA),
            ],
          ).createShader(Rect.fromLTWH(s * 0.12 + dx, y, s * 0.76, s * 0.08)),
      );
    }
  }

  @override
  bool shouldRepaint(_ScenePainter old) => old.sky != sky || old.night != night;
}
