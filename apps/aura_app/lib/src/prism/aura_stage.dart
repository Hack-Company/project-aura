import 'dart:ui' as ui;

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import '../adapters/local_llm.dart' show gameMode;
import 'glass.dart';

/// Loaded look shaders, one per look, kept for the life of the app.
final _programs = <AuraLook, ui.FragmentProgram?>{};

Future<ui.FragmentProgram?> _load(AuraLook look) async {
  if (_programs.containsKey(look)) return _programs[look];
  ui.FragmentProgram? p;
  try {
    p = await ui.FragmentProgram.fromAsset('shaders/look_${look.name}.frag');
  } catch (_) {
    p = null;
  }
  return _programs[look] = p;
}

/// Full-screen home backdrop with Aura's core, rendered on the graphics
/// card by the look's shader (raymarched glass, plasma, fire, nebula).
///
/// It must never weigh on the PC: frames are capped (fewer at rest and
/// while the brain is thinking), the render resolution adapts to how long
/// the card takes, and everything stops while the window is hidden.
class AuraStage extends StatefulWidget {
  const AuraStage({
    super.key,
    required this.look,
    required this.hue,
    required this.phase,
    required this.core,
  });

  final AuraLook look;
  final double hue;
  final AuraPhase phase;

  /// Where the core sits: center (pixels) and its pixels per scene unit.
  final ({Offset center, double scale}) Function(Size size) core;

  @override
  State<AuraStage> createState() => _AuraStageState();
}

class _AuraStageState extends State<AuraStage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _clock = _StageClock();
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero, _lastFrame = Duration.zero;
  ui.FragmentProgram? _program;
  double _energy = 0;
  bool _visible = true;

  /// Render scale (share of the physical pixels), adapted to raster time.
  double _res = _phone ? 0.4 : 0.45;

  /// Phones and tablets: smaller GPUs, battery and heat. The scene is
  /// soft light, so fewer pixels and frames are not visible.
  static bool get _phone =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Weak graphics (no card, software drawing): fewer frames, so the
  /// app and the PC stay responsive.
  bool _slow = false;

  int get _fps => switch (widget.phase) {
    AuraPhase.idle => _slow ? 6 : 12,
    // The local brain shares the graphics card: leave it room.
    AuraPhase.thinking => _slow ? 6 : 10,
    AuraPhase.listening || AuraPhase.speaking => _slow ? 10 : 24,
  };

  static const _minRes = 0.2;

  /// Soft light needs no more: above this the card works for nothing.
  static const _maxRes = 0.7;

  double get _targetEnergy => switch (widget.phase) {
    AuraPhase.idle => 0,
    AuraPhase.thinking => .45,
    AuraPhase.listening => .8,
    AuraPhase.speaking => 1,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SchedulerBinding.instance.addTimingsCallback(_timings);
    _use(widget.look);
    _ticker.start();
    gameMode.addListener(_game);
  }

  /// Game mode: the core stands still so the card is the game's.
  void _game() {
    if (gameMode.value) {
      _ticker.stop();
    } else if (_visible && !_still && !_ticker.isActive) {
      _last = Duration.zero;
      _lastFrame = Duration.zero;
      _ticker.start();
    }
  }

  Future<void> _use(AuraLook look) async {
    final p = await _load(look);
    if (mounted && widget.look == look) setState(() => _program = p);
  }

  void _tick(Duration elapsed) {
    final min = Duration(microseconds: 1000000 ~/ _fps);
    if (elapsed - _lastFrame < min) return;
    final dt = ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = elapsed;
    _lastFrame = elapsed;
    // Energy eases toward the phase so the core never jumps.
    _energy += (_targetEnergy - _energy) * (dt * 3).clamp(0.0, 1.0);
    _clock.advance(dt * (0.55 + 0.45 * _energy), _energy);
  }

  void _timings(List<ui.FrameTiming> timings) {
    if (timings.isEmpty) return;
    final ms =
        timings
            .map((t) => t.rasterDuration.inMicroseconds)
            .reduce((a, b) => a > b ? a : b) /
        1000;
    final budget = 1000 / _fps;
    if (ms > budget * 1.5) {
      // Far too slow: a big step down, and fewer frames once at the floor.
      if (_res <= _minRes) {
        _slow = true;
        // No room for blurred glass either: tinted panels instead.
        glassBlur.value = false;
      }
      _res = (_res * 0.7).clamp(_minRes, _maxRes);
    } else if (ms > budget * 0.35 && _res > _minRes) {
      // Keep the card mostly idle, so games, video and the brain stay free.
      _res = (_res - 0.05).clamp(_minRes, _maxRes);
    } else if (ms < budget * 0.15 && _res < _maxRes) {
      _res = (_res + 0.05).clamp(_minRes, _maxRes);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final show =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (show == _visible) return;
    _visible = show;
    if (show) {
      _last = Duration.zero;
      _lastFrame = Duration.zero;
      if (!_ticker.isActive && !_still && !gameMode.value) _ticker.start();
    } else {
      _ticker.stop();
    }
  }

  /// Accessibility "less motion": the core stands still (a single frame).
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still == _still) return;
    _still = still;
    if (still) {
      _ticker.stop();
    } else if (_visible && !_ticker.isActive) {
      _last = Duration.zero;
      _lastFrame = Duration.zero;
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(AuraStage old) {
    super.didUpdateWidget(old);
    if (old.look != widget.look) _use(widget.look);
  }

  @override
  void dispose() {
    gameMode.removeListener(_game);
    WidgetsBinding.instance.removeObserver(this);
    SchedulerBinding.instance.removeTimingsCallback(_timings);
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final program = _program;
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: program == null
            ? const _FallbackPainter()
            : _StagePainter(
                program: program,
                clock: _clock,
                hue: widget.hue,
                core: widget.core,
                res: () => _res,
                dpr: MediaQuery.devicePixelRatioOf(context),
              ),
      ),
    );
  }
}

class _StageClock extends ChangeNotifier {
  double seconds = 0, energy = 0;
  void advance(double dt, double e) {
    seconds += dt;
    energy = e;
    notifyListeners();
  }
}

class _StagePainter extends CustomPainter {
  _StagePainter({
    required this.program,
    required this.clock,
    required this.hue,
    required this.core,
    required this.res,
    required this.dpr,
  }) : super(repaint: clock);

  final ui.FragmentProgram program;
  final _StageClock clock;
  final double hue;
  final ({Offset center, double scale}) Function(Size) core;
  final double Function() res;
  final double dpr;

  // One shader object for the life of the painter: no allocation per frame.
  late final ui.FragmentShader _frag = program.fragmentShader();

  ui.FragmentShader _shader(Size s, Offset c, double scale) => _frag
    ..setFloat(0, s.width)
    ..setFloat(1, s.height)
    ..setFloat(2, clock.seconds)
    ..setFloat(3, hue)
    ..setFloat(4, clock.energy)
    ..setFloat(5, c.dx)
    ..setFloat(6, c.dy)
    ..setFloat(7, scale);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final place = core(size);
    // Render at a share of the physical pixels, then scale up smoothly:
    // the scene is soft light, so the eye does not see the difference.
    final k = (res() * dpr).clamp(0.2, dpr);
    final w = (size.width * k).ceil(), h = (size.height * k).ceil();
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()
        ..shader = _shader(
          Size(w.toDouble(), h.toDouble()),
          place.center * k,
          place.scale * k,
        ),
    );
    final pic = rec.endRecording();
    final img = pic.toImageSync(w, h);
    pic.dispose();
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
    img.dispose();
  }

  @override
  bool shouldRepaint(_StagePainter old) =>
      old.program != program || old.hue != hue || old.dpr != dpr;
}

/// Before the shader is ready (or where shaders are not available): the
/// deep-space gradient.
class _FallbackPainter extends CustomPainter {
  const _FallbackPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -0.2),
          radius: 1.2,
          colors: [Color(0xFF13203A), Color(0xFF070A14), Color(0xFF03040A)],
          stops: [0.0, 0.6, 1.0],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_FallbackPainter old) => false;
}
