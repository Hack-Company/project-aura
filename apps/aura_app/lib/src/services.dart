/// Composition root. The only place that knows which adapter runs on which
/// platform. Adding desktop or web = adding adapters here, nothing else.
library;

import 'dart:async';

import 'package:aura_cloud/aura_cloud.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';

import 'adapters/audio_devices.dart';
import 'adapters/device_context.dart';
import 'adapters/encrypted_memory.dart';
import 'adapters/native_speech.dart';
import 'adapters/sherpa_wake_word.dart';
import 'adapters/watch_bridge.dart';

/// Gateway URL passed at build time: --dart-define=AURA_GATEWAY=https://...
const _gateway = String.fromEnvironment('AURA_GATEWAY');

/// Test token until subscriptions (M6): --dart-define=AURA_TOKEN=...
const _token = String.fromEnvironment('AURA_TOKEN', defaultValue: 'dev');

bool get _desktop =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux);

bool get _mobile =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

class AuraServices {
  AuraServices._(this.brain, this.voice, this.contextSources);

  MemoryStore get memory => brain.memory!;
  final AuraBrain brain;

  /// Null where no voice adapters exist yet (tests, desktop for now).
  final VoiceController? voice;
  final List<ContextSource> contextSources;
  final _subs = <StreamSubscription<Object?>>[];

  /// Production wiring for the current platform.
  static Future<AuraServices> forPlatform() async {
    final brain = _brain();
    if (!_mobile) return AuraServices._(brain, null, const []);
    final button = await EarbudButtonSource.init();
    await button?.arm();
    final watch = WatchBridge()..attach(brain);
    final voice = VoiceController(
      brain: brain,
      stt: NativeSpeechToText(),
      wakeWord: SherpaWakeWord(),
      buttons: [?button, watch],
    );
    return AuraServices._(brain, voice, [
      AudioRouteSource(),
      CalendarSource(),
      BatterySource(),
      MotionSource(),
      HealthSource(),
      AndroidNotificationSource(),
    ]);
  }

  /// Test / demo wiring with injectable fakes.
  factory AuraServices.create({
    LlmClient? llm,
    TextToSpeech? tts,
    SpeechToText? stt,
  }) {
    final brain = _brain(llm: llm, tts: tts ?? RecordingTts(), memory: InMemoryStore());
    final voice = stt == null ? null : VoiceController(brain: brain, stt: stt);
    return AuraServices._(brain, voice, const []);
  }

  static AuraBrain _brain({LlmClient? llm, TextToSpeech? tts, MemoryStore? memory}) => AuraBrain(
        llm: llm ??
            (_gateway.isEmpty
                ? FakeLlm()
                : GatewayLlmClient(
                    baseUrl: Uri.parse(_gateway),
                    // Milestone 3: real subscription session token.
                    tokenProvider: () async => _token)),
        // Desktop: same encrypted memory; OS TTS on Windows/macOS. Desktop
        // voice input and wake word are M7b (same ports, new adapters).
        tts: tts ??
            (_mobile || (_desktop && defaultTargetPlatform != TargetPlatform.linux)
                ? NativeTextToSpeech()
                : RecordingTts()),
        memory: memory ?? (_mobile || _desktop ? EncryptedMemoryStore() : InMemoryStore()),
      );

  /// Starts context sources and the hands-free loop.
  Future<void> start() async {
    await brain.init();
    // Sequential on purpose: one permission prompt at a time.
    for (final source in contextSources) {
      try {
        if (await source.isAvailable()) {
          _subs.add(source.signals.listen(brain.onSignal));
        }
      } catch (_) {
        // A failing source must never stop Aura from starting.
      }
    }
    await voice?.start();
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await voice?.dispose();
  }

  bool get demoMode => _gateway.isEmpty;
}
