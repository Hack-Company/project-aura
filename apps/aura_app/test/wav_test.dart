import 'dart:typed_data';

import 'package:aura_app/src/adapters/kokoro_tts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('WAV header and samples', () {
    final w = wavBytes(Float32List.fromList([0, 1, -1]), 24000);
    final b = ByteData.sublistView(w);
    expect(String.fromCharCodes(w.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(w.sublist(8, 12)), 'WAVE');
    expect(b.getUint32(24, Endian.little), 24000);
    expect(b.getUint32(40, Endian.little), 6);
    expect(b.getInt16(46, Endian.little), 32767);
    expect(b.getInt16(48, Endian.little), -32767);
  });
}
