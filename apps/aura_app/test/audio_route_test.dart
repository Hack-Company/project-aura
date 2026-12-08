// ignore_for_file: experimental_member_use
import 'package:audio_session/audio_session.dart';
import 'package:aura_app/src/adapters/audio_devices.dart';
import 'package:flutter_test/flutter_test.dart';

AudioDevice _out(AudioDeviceType t) =>
    AudioDevice(id: '1', name: 'x', isInput: false, isOutput: true, type: t);

void main() {
  test('LE Audio earbuds (decoded as unknown) count as earbuds', () {
    expect(
      AudioRouteSource.isPersonalOutput(_out(AudioDeviceType.unknown)),
      isTrue,
    );
    expect(
      AudioRouteSource.isPersonalOutput(_out(AudioDeviceType.bluetoothA2dp)),
      isTrue,
    );
    expect(
      AudioRouteSource.isPersonalOutput(_out(AudioDeviceType.builtInSpeaker)),
      isFalse,
    );
  });
}
