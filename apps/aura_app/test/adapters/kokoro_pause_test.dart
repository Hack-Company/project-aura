import 'dart:typed_data';

import 'package:aura_app/src/adapters/kokoro_tts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pauses follow punctuation', () {
    expect(pauseAfter('Ciao,'), lessThan(pauseAfter('Ciao.')));
    expect(pauseAfter('Davvero?'), greaterThan(pauseAfter('ok')));
  });

  test('silence at the edges is trimmed to the planned pause', () {
    const rate = 24000;
    final x = Float32List(rate); // 1 s: silence, 0.2 s of voice, silence
    for (var i = 12000; i < 16800; i++) {
      x[i] = 0.3;
    }
    final y = withNaturalPause(x, rate, 0.1, leadIn: 0);
    // Voice + 20 ms before + 40 ms after + 0.1 s pause.
    expect(y.length / rate, closeTo(0.2 + 0.02 + 0.04 + 0.1, 0.01));
    // Windows drops the start of a clip: 0.15 s of quiet goes first, and
    // comes off the pause at the end (never under 30 ms).
    final z = withNaturalPause(x, rate, 0.2);
    expect(z.sublist(0, (rate * 0.15).round()).every((v) => v == 0), isTrue);
    expect(z.length / rate, closeTo(0.15 + 0.2 + 0.02 + 0.04 + 0.05, 0.01));
  });
}
