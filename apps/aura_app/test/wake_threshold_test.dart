import 'package:aura_app/src/adapters/aura_wake_word.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a clearly recognized voice keeps a high threshold', () {
    expect(
      personalThreshold([0.99, 0.98, 0.99, 0.97, 0.99]),
      closeTo(0.784, 1e-9),
    );
  });

  test('a voice the model hears weakly gets a lower threshold', () {
    expect(personalThreshold([0.5, 0.45, 0.7, 0.2, 0.6]), closeTo(0.36, 1e-9));
  });

  test('never below 0.3 nor above 0.95', () {
    expect(personalThreshold([0.05, 0.1, 0.1, 0.1, 0.2]), 0.3);
    expect(personalThreshold([1, 1, 1, 1, 1]), closeTo(0.8, 1e-9));
    expect(personalThreshold([2, 2]), 0.95);
  });
}
