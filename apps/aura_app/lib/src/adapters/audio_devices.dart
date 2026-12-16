// ignore_for_file: experimental_member_use
/// Earbuds detection and earbud button.
library;

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:aura_core/aura_core.dart';

/// Emits an audioRoute signal whenever headphones connect or disconnect.
class AudioRouteSource implements ContextSource {
  static const _personal = {
    AudioDeviceType.bluetoothA2dp,
    AudioDeviceType.bluetoothLe,
    AudioDeviceType.bluetoothSco,
    AudioDeviceType.wiredHeadset,
    AudioDeviceType.wiredHeadphones,
    AudioDeviceType.hearingAid,
  };

  /// Bluetooth LE Audio earbuds (e.g. Galaxy Buds 3 on Android 13+) report
  /// TYPE_BLE_HEADSET (26), which audio_session decodes as `unknown`:
  /// an unknown output is never the built-in speaker, so count it too.
  static bool isPersonalOutput(AudioDevice d) =>
      _personal.contains(d.type) || d.type == AudioDeviceType.unknown;

  @override
  SignalKind get kind => SignalKind.audioRoute;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Stream<ContextSignal> get signals async* {
    final session = await AudioSession.instance;
    Future<ContextSignal> current() async {
      final outs = await session.getDevices(includeInputs: false);
      final earbuds = outs.any(isPersonalOutput);
      return ContextSignal(
        kind: SignalKind.audioRoute,
        at: DateTime.now(),
        summary: earbuds ? 'Auricolari collegati' : 'Auricolari scollegati',
        sensitivity: Sensitivity.low,
        data: {'earbuds': earbuds},
      );
    }

    yield await current();
    await for (final _ in session.devicesChangedEventStream) {
      yield await current();
    }
  }
}

/// Audio session for an always-listening assistant: record and play at the
/// same time, earbuds (Bluetooth) allowed, kept active so iOS lets the wake
/// word run in the background (UIBackgroundModes: audio).
Future<void> configureVoiceSession() async {
  final session = await AudioSession.instance;
  await session.configure(AudioSessionConfiguration(
    avAudioSessionCategory: AVAudioSessionCategory.playAndRecord,
    avAudioSessionCategoryOptions: AVAudioSessionCategoryOptions.allowBluetooth |
        AVAudioSessionCategoryOptions.allowBluetoothA2dp |
        AVAudioSessionCategoryOptions.mixWithOthers,
    avAudioSessionMode: AVAudioSessionMode.spokenAudio,
    androidAudioAttributes: const AndroidAudioAttributes(
      contentType: AndroidAudioContentType.speech,
      usage: AndroidAudioUsage.assistant,
    ),
    androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransientMayDuck,
    androidWillPauseWhenDucked: false,
  ));
  await session.setActive(true);
}

/// Earbud tap / play-pause → activation. Uses the OS media session
/// (MediaSession on Android, remote commands on iOS).
class EarbudButtonSource extends BaseAudioHandler implements MediaButtonSource {
  final _presses = StreamController<ActivationSource>.broadcast();
  final _double = StreamController<void>.broadcast();

  @override
  Stream<ActivationSource> get presses => _presses.stream;

  /// Double tap (most earbuds send "next track" for it): silence or repeat.
  Stream<void> get doubleTaps => _double.stream;

  static Future<EarbudButtonSource?> init() async {
    try {
      return await AudioService.init(
        builder: EarbudButtonSource.new,
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.hackcompany.aura.voice',
          androidNotificationChannelName: 'Aura',
          androidNotificationOngoing: true,
        ),
      );
    } catch (_) {
      return null; // unsupported platform (tests, web for now)
    }
  }

  /// Mark Aura as the active media app so the OS routes buttons to it.
  /// On Android this also starts the foreground service (media + microphone)
  /// that keeps listening with the screen off: call it only once the
  /// microphone permission is granted, with the app on screen.
  Future<void> arm() async {
    playbackState.add(PlaybackState(
      controls: const [
        MediaControl.skipToPrevious,
        MediaControl.play,
        MediaControl.pause,
        MediaControl.skipToNext,
      ],
      playing: true,
      processingState: AudioProcessingState.ready,
    ));
    mediaItem.add(const MediaItem(id: 'aura', title: 'Aura è in ascolto'));
  }

  void _fire() => _presses.add(ActivationSource.earbudButton);

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async => _fire();
  @override
  Future<void> play() async => _fire();
  @override
  Future<void> pause() async => _fire();
  @override
  Future<void> skipToNext() async => _double.add(null);
  @override
  Future<void> skipToPrevious() async => _double.add(null);
}
