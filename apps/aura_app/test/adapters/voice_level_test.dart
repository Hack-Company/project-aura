import 'dart:math' as math;
import 'dart:typed_data';

import 'package:aura_app/src/adapters/kokoro_tts.dart';
import 'package:flutter_test/flutter_test.dart';

double _rms(Float32List s) =>
    math.sqrt(s.fold<double>(0, (a, x) => a + x * x) / s.length);

void main() {
  test('a quiet voice is raised to a clear level without clipping', () {
    // A 220 Hz tone at about -30 dBFS, like the neural voice's output.
    final quiet = Float32List.fromList([
      for (var i = 0; i < 24000; i++)
        0.045 * math.sin(2 * math.pi * 220 * i / 24000),
    ]);
    final loud = louder(quiet);
    expect(_rms(loud), greaterThan(_rms(quiet) * 4));
    expect(loud.every((x) => x.abs() <= 1.0), isTrue);
  });

  test('an already loud voice is left alone, silence stays silence', () {
    final strong = Float32List.fromList([
      for (var i = 0; i < 2400; i++) 0.5 * math.sin(i / 3),
    ]);
    expect(identical(louder(strong), strong), isTrue);
    final silent = Float32List(100);
    expect(louder(silent).every((x) => x == 0), isTrue);
  });
}
