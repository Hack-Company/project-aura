/// Composition root. The only place that knows which adapter runs on which
/// platform. Adding desktop or web = adding adapters here, nothing else.
library;

import 'dart:async';

import 'package:aura_cloud/aura_cloud.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import 'adapters/audio_devices.dart';
import 'adapters/aura_wake_word.dart';
import 'adapters/device_context.dart';
import 'adapters/encrypted_memory.dart';
import 'adapters/kokoro_tts.dart';
import 'adapters/model_store.dart';
import 'adapters/native_speech.dart';
import 'adapters/offline_stt.dart';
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
  AuraServices._(
    this.brain,
    this.voice,
    this.contextSources, {
    this.models,
    this.tts,
    this.stt,
    this.systemTts,
    this.systemStt,
    EarbudButtonSource? button,
  }) : _button = button;

  final EarbudButtonSource? _button;

  MemoryStore get memory => brain.memory!;
  final AuraBrain brain;

  /// Null where no voice adapters exist yet (tests, desktop for now).
  final VoiceController? voice;
  final List<ContextSource> contextSources;

  /// On-device models (null in tests and on web).
  final ModelStore? models;

  /// Engines in use, switched by [applyVoice].
  final SwitchableTextToSpeech? tts;
  final SwitchableSpeechToText? stt;
  final TextToSpeech? systemTts;
  final SpeechToText? systemStt;
  KokoroTextToSpeech? _auraTts;
  OfflineSpeechToText? _offlineStt;
  final _subs = <StreamSubscription<Object?>>[];

  /// Production wiring for the current platform.
  static Future<AuraServices> forPlatform() async {
    final systemTts = _systemTts();
    final tts = SwitchableTextToSpeech(systemTts);
    final brain = _brain(tts: tts);
    final models = ModelStore();
    if (_desktop) {
      // PC: same wake word and loop; Linux has no system recognizer, so
      // listening needs the offline model there (downloaded from settings).
      final systemStt = defaultTargetPlatform == TargetPlatform.linux
          ? const NoSpeechToText()
          : NativeSpeechToText();
      final stt = SwitchableSpeechToText(systemStt);
      final voice = VoiceController(
        brain: brain,
        stt: stt,
        wakeWord: FallbackWakeWord(AuraWakeWord(), SherpaWakeWord()),
      );
      return AuraServices._(
        brain,
        voice,
        [BatterySource()],
        models: models,
        tts: tts,
        stt: stt,
        systemTts: systemTts,
        systemStt: systemStt,
      );
    }
    if (kIsWeb) {
      // Browser: no wake word and no downloadable models; the mic button
      // uses the browser's recognizer (in Chrome audio goes to Google, the
      // privacy page says so). Memory is still encrypted, in localStorage.
      final systemStt = NativeSpeechToText();
      final voice = VoiceController(brain: brain, stt: systemStt);
      return AuraServices._(
        brain,
        voice,
        const [],
        tts: tts,
        systemTts: systemTts,
        systemStt: systemStt,
      );
    }
    final button = await EarbudButtonSource.init();
    final watch = WatchBridge()..attach(brain);
    final systemStt = NativeSpeechToText();
    final stt = SwitchableSpeechToText(systemStt);
    final voice = VoiceController(
      brain: brain,
      stt: stt,
      wakeWord: FallbackWakeWord(AuraWakeWord(), SherpaWakeWord()),
      buttons: [?button, watch],
    );
    return AuraServices._(
      brain,
      voice,
      [
        AudioRouteSource(),
        CalendarSource(),
        BatterySource(),
        MotionSource(),
        HealthSource(),
        AndroidNotificationSource(),
      ],
      models: models,
      tts: tts,
      stt: stt,
      systemTts: systemTts,
      systemStt: systemStt,
      button: button,
    );
  }

  static TextToSpeech _systemTts() =>
      kIsWeb ||
          _mobile ||
          (_desktop && defaultTargetPlatform != TargetPlatform.linux)
      ? NativeTextToSpeech()
      : RecordingTts();

  /// Routes speech to the engines chosen in settings, falling back to the
  /// system ones while a model is not downloaded.
  Future<void> applyVoice(AuraSettings s) async {
    final m = models;
    if (m == null) return;
    if (tts != null && systemTts != null) {
      if (s.voice == VoiceEngine.aura &&
          await m.isReady(SpeechModel.auraVoice)) {
        final k = _auraTts ??= KokoroTextToSpeech(m);
        await tts!.use(k);
        unawaited(k.warmUp().catchError((Object _) => tts!.use(systemTts!)));
      } else {
        await tts!.use(systemTts!);
      }
    }
    if (stt != null && systemStt != null) {
      if (s.listen == ListenEngine.offline &&
          await m.isReady(SpeechModel.offlineListening)) {
        final o = _offlineStt ??= OfflineSpeechToText(m);
        await stt!.use(o);
        unawaited(o.warmUp().catchError((Object _) => stt!.use(systemStt!)));
      } else {
        await stt!.use(systemStt!);
      }
    }
  }

  /// Test / demo wiring with injectable fakes.
  factory AuraServices.create({
    LlmClient? llm,
    TextToSpeech? tts,
    SpeechToText? stt,
  }) {
    final brain = _brain(
      llm: llm,
      tts: tts ?? RecordingTts(),
      memory: InMemoryStore(),
    );
    final voice = stt == null ? null : VoiceController(brain: brain, stt: stt);
    return AuraServices._(brain, voice, const []);
  }

  static AuraBrain _brain({
    LlmClient? llm,
    TextToSpeech? tts,
    MemoryStore? memory,
  }) => AuraBrain(
    llm:
        llm ??
        (_gateway.isEmpty
            ? FakeLlm()
            : GatewayLlmClient(
                baseUrl: Uri.parse(_gateway),
                // Milestone 3: real subscription session token.
                tokenProvider: () async => _token,
              )),
    tts: tts ?? _systemTts(),
    memory: memory ?? EncryptedMemoryStore(),
  );

  /// Starts context sources and the hands-free loop.
  Future<void> start() async {
    await brain.init();
    await applyVoice(await AuraSettings.load(memory));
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
    if (voice != null) {
      try {
        await configureVoiceSession();
      } catch (_) {
        // Desktop / tests: no audio session to configure.
      }
    }
    await voice?.start();
    // Background listening: arm the media session (Android foreground
    // service with the microphone type) only once the mic is allowed,
    // otherwise Android 14 refuses to start the service.
    final button = _button;
    if (button != null && await AudioRecorder().hasPermission(request: false)) {
      await button.arm();
    }
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await voice?.dispose();
  }

  bool get demoMode => _gateway.isEmpty;
}
