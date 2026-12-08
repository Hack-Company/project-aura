import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('encodes outputs and phases for the watch', () {
    final m = WatchMessage.say(
        const AuraOutput('Call tra 5 minuti.', OutputChannel.silent, proactive: true));
    expect(m.path, '/aura/say');
    expect(m.json, '{"text":"Call tra 5 minuti.","proactive":true}');
    expect(WatchMessage.phase(AuraPhase.listening).json, '{"phase":"listening"}');
  });

  test('decodes watch taps, tolerates junk', () {
    expect(WatchMessage.decode('/aura/activate', '{}')!.path, WatchPaths.activate);
    expect(WatchMessage.decode('/aura/activate', ''), isNotNull);
    expect(WatchMessage.decode('/aura/activate', 'not json'), isNull);
  });
}
