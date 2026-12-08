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

  @override
  SignalKind get kind => SignalKind.audioRoute;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Stream<ContextSignal> get signals async* {
    final session = await AudioSession.instance;
    Future<ContextSignal> current() async {
      final outs = await session.getDevices(includeInputs: false);
      final earbuds = outs.any((d) => _personal.contains(d.type));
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

/// Earbud tap / play-pause → activation. Uses the OS media session
/// (MediaSession on Android, remote commands on iOS).
class EarbudButtonSource extends BaseAudioHandler implements MediaButtonSource {
  final _presses = StreamController<ActivationSource>.broadcast();

  @override
  Stream<ActivationSource> get presses => _presses.stream;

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
  Future<void> arm() async {
    playbackState.add(PlaybackState(
      controls: const [MediaControl.play, MediaControl.pause],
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
}
