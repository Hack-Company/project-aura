/// Web stand-in: the browser build has no wake word (no dart:ffi), and the
/// composition root never wires one there. Same names so services.dart
/// compiles on every platform.
library;

import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';

class AuraWakeWord implements WakeWordEngine {
  AuraWakeWord({this.threshold = 0.95, this.consecutive = 2});
  final double threshold;
  final int consecutive;
  bool training = false;
  bool shareMic = false;
  Stream<Float32List> get audio => const Stream.empty();
  bool get running => false;
  List<Float32List> takeSinceWake() => const [];

  Stream<double> get levels => const Stream.empty();
  Stream<void> get detections => const Stream.empty();
  Future<double?> loadVoice() async => null;
  Future<double> saveVoice(List<double> takes) async => threshold;
  Future<double?> capture([Duration? time]) async => null;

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
