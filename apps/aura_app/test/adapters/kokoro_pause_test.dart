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
    final y = withNaturalPause(x, rate, 0.1);
    // Voice + 20 ms before + 40 ms after + 0.1 s pause.
    expect(y.length / rate, closeTo(0.2 + 0.02 + 0.04 + 0.1, 0.01));
  });
}
