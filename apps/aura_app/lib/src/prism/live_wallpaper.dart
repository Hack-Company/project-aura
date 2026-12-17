/// Aura on the desktop: a wallpaper drawn by Aura with the core in the
/// colour of the moment, the day, the weather and what comes next,
/// redrawn every quarter of an hour. Switched off, the user's own
/// wallpaper comes back.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../adapters/pc_tools.dart' show runPowerShell;
import 'look_palette.dart';

/// What the wallpaper shows.
class WallpaperScene {
  const WallpaperScene({
    required this.palette,
    required this.now,
    this.mood = '',
    this.weather,
    this.next,
  });
  final LookPalette palette;
  final DateTime now;
  final String mood;
  final String? weather, next;
}

/// Draws [s] in a [size] picture.
Future<ui.Image> drawWallpaper(WallpaperScene s, Size size) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec, Offset.zero & size);
  final p = s.palette;
  final w = size.width, h = size.height;
  // Deep space with a hint of the accent.
  c.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = ui.Gradient.radial(
        Offset(w * 0.5, h * 0.42),
        math.max(w, h) * 0.75,
        [
          Color.lerp(const Color(0xFF070912), p.b, 0.18)!,
          const Color(0xFF03040A),
        ],
      ),
  );
  // Stars, always in the same places.
  final rnd = math.Random(7);
  for (var i = 0; i < 260; i++) {
    final o = Offset(rnd.nextDouble() * w, rnd.nextDouble() * h);
    c.drawCircle(
      o,
      rnd.nextDouble() * 1.3 + 0.2,
      Paint()..color = Colors.white.withValues(alpha: rnd.nextDouble() * 0.5),
    );
  }
  // The core: glow, rings and a bright heart.
  final center = Offset(w * 0.5, h * 0.42);
  final r = math.min(w, h) * 0.16;
  c.drawCircle(
    center,
    r * 2.6,
    Paint()
      ..shader = ui.Gradient.radial(
        center,
        r * 2.6,
        [
          p.a.withValues(alpha: 0.30),
          p.b.withValues(alpha: 0.10),
          Colors.transparent,
        ],
        const [0, 0.45, 1],
      ),
  );
  for (var k = 0; k < 3; k++) {
    final rr = r * (1.25 + k * 0.32);
    c.drawOval(
      Rect.fromCenter(center: center, width: rr * 2, height: rr * 0.62),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Color.lerp(
          p.a,
          p.b,
          k / 2,
        )!.withValues(alpha: 0.35 - k * 0.08),
    );
  }
  c.drawCircle(
    center,
    r,
    Paint()
      ..shader = ui.Gradient.radial(
        center - Offset(r * 0.3, r * 0.35),
        r * 1.3,
        [Colors.white, p.a, p.b, Color.lerp(p.b, Colors.black, 0.6)!],
        const [0, 0.25, 0.7, 1],
      ),
  );
  c.drawCircle(
    center,
    r,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.04
      ..color = Colors.white.withValues(alpha: 0.25)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.05),
  );
  // The words under it.
  const days = [
    'Lunedì',
    'Martedì',
    'Mercoledì',
    'Giovedì',
    'Venerdì',
    'Sabato',
    'Domenica',
  ];
  const months = [
    'gennaio',
    'febbraio',
    'marzo',
    'aprile',
    'maggio',
    'giugno',
    'luglio',
    'agosto',
    'settembre',
    'ottobre',
    'novembre',
    'dicembre',
  ];
  void text(String t, double y, double size, Color color, {FontWeight? fw}) {
    final tp = TextPainter(
      text: TextSpan(
        text: t,
        style: TextStyle(
          color: color,
          fontSize: size,
          fontWeight: fw,
          letterSpacing: size > 30 ? 1 : 0.5,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: w * 0.8);
    tp.paint(c, Offset((w - tp.width) / 2, y));
  }

  final base = h * 0.42 + r * 2.0;
  final unit = h / 1080;
  text(
    '${days[s.now.weekday - 1]} ${s.now.day} ${months[s.now.month - 1]}',
    base,
    44 * unit,
    Colors.white,
    fw: FontWeight.w200,
  );
  var y = base + 64 * unit;
  if (s.weather case final wt? when wt.isNotEmpty) {
    text(wt, y, 20 * unit, Colors.white70);
    y += 34 * unit;
  }
  if (s.next case final n? when n.isNotEmpty) {
    text(n, y, 20 * unit, p.a);
    y += 34 * unit;
  }
  if (s.mood.isNotEmpty) {
    text(
      'AURA · ${s.mood.toUpperCase()}',
      h - 70 * unit,
      13 * unit,
      Colors.white38,
    );
  }
  return rec.endRecording().toImage(w.round(), h.round());
}

class LiveWallpaper {
  LiveWallpaper(
    this._memory, {
    required this.scene,
    Future<String> Function(String, {String arg})? shell,
  }) : _shell = shell ?? runPowerShell;

  final MemoryStore _memory;

  /// What to draw now.
  final WallpaperScene Function() scene;
  final Future<String> Function(String script, {String arg}) _shell;

  static const _onKey = 'wallpaper:on';
  static const _originalKey = 'wallpaper:original';

  final on = ValueNotifier(false);
  Timer? _timer;
  var _flip = false;

  Future<void> start() async {
    on.value = await _memory.recall(_onKey) == 'true';
    if (on.value) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    unawaited(refresh());
    _timer = Timer.periodic(const Duration(minutes: 15), (_) => refresh());
  }

  Future<String> setOn(bool value) async {
    if (value == on.value) return value ? 'già attivo' : 'già spento';
    if (value) {
      final current = (await _shell(
        r"(Get-ItemProperty 'HKCU:\Control Panel\Desktop').WallPaper",
      )).trim();
      if (!current.contains('aura_sfondo')) {
        await _memory.remember(_originalKey, current);
      }
      await _memory.remember(_onKey, 'true');
      on.value = true;
      _schedule();
      return 'sfondo di Aura attivo';
    }
    _timer?.cancel();
    _timer = null;
    on.value = false;
    await _memory.remember(_onKey, 'false');
    final original = await _memory.recall(_originalKey) ?? '';
    await _set(original);
    return 'sfondo tornato com\'era';
  }

  /// Draws and sets the wallpaper now.
  Future<void> refresh() async {
    if (!on.value) return;
    try {
      await _draw();
    } catch (e) {
      debugPrint('Sfondo: $e');
    }
  }

  Future<void> _draw() async {
    final view = ui.PlatformDispatcher.instance.displays.firstOrNull;
    final size = view == null ? const Size(1920, 1080) : view.size;
    final img = await drawWallpaper(scene(), size);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    if (png == null) return;
    final dir = await getApplicationSupportDirectory();
    // A new name each time: Windows keeps showing a cached file otherwise.
    _flip = !_flip;
    final f = File('${dir.path}/aura_sfondo_${_flip ? 'a' : 'b'}.png');
    await f.writeAsBytes(png.buffer.asUint8List(), flush: true);
    await _set(f.path);
  }

  Future<void> _set(String path) => _shell(r'''
Add-Type -TypeDefinition @"
using System.Runtime.InteropServices;
public class AuraWall {
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  public static extern int SystemParametersInfo(int a, int b, string c, int d);
}
"@
[void][AuraWall]::SystemParametersInfo(20, 0, $env:AURA_ARG, 3)
''', arg: path);

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'sfondo_aura',
      description:
          'Accende o spegne lo sfondo del desktop disegnato da Aura (il '
          'nucleo col colore del momento, il giorno, il meteo e il prossimo '
          'impegno). Spento, torna lo sfondo di prima.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'attivo': {'type': 'boolean'},
        },
        'required': ['attivo'],
      },
      run: (i) => setOn(i['attivo'] != false),
    ),
  ];
}
