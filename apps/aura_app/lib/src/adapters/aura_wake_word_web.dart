/// Web stand-in: the browser build has no wake word (no dart:ffi), and the
/// composition root never wires one there. Same names so services.dart
/// compiles on every platform.
library;

import 'package:aura_core/aura_core.dart';

class AuraWakeWord implements WakeWordEngine {
  AuraWakeWord({this.threshold = 0.95, this.consecutive = 2});
  final double threshold;
  final int consecutive;

  @override
  Stream<ActivationSource> get activations => const Stream.empty();

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}
}

class FallbackWakeWord implements WakeWordEngine {
  FallbackWakeWord(this.primary, this.fallback);
  final WakeWordEngine primary;
  final WakeWordEngine fallback;

  @override
  Stream<ActivationSource> get activations => const Stream.empty();

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}
}
