import 'package:aura_app/src/adapters/home_link_net.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('phone finds the PC on the network and thinks with it', () async {
    final code = LinkCipher.newCode();
    final server = HomeLinkServer(
      HomeLinkHost(
        brain: () => FakeLlm(delay: Duration.zero, reply: (_) => 'Dal PC.'),
        name: 'PC-PROVA',
      ),
      port: 47710,
      discoveryPort: 47711,
    );
    await server.start(code);
    addTearDown(server.stop);
    var saved = <String, String>{'code': code};
    final connector = HomeLinkConnector(
      load: () async => saved,
      store: (v) async => saved = v,
      port: 47710,
      discoveryPort: 47711,
      broadcast: '127.0.0.1',
    );
    final client = HomeLinkClient(
      connect: connector.connect,
      code: () async => saved['code'],
    );
    expect(await client.probe(), 'PC-PROVA');
    expect(saved['host'], '127.0.0.1');
    final text = await client
        .stream(LlmRequest(system: '', turns: [Turn(TurnRole.user, 'ciao')]))
        .map((d) => d.text)
        .join();
    expect(text.trim(), 'Dal PC.');
  });

  test('away from home it gives up fast and then waits a minute', () async {
    final connector = HomeLinkConnector(
      load: () async => {'code': 'ABCDEFGHJK', 'host': '127.0.0.1'},
      store: (_) async {},
      port: 47712,
      discoveryPort: 47713,
      broadcast: '127.0.0.1',
    );
    final w = Stopwatch()..start();
    await expectLater(connector.connect(), throwsA(anything));
    expect(w.elapsed, lessThan(const Duration(seconds: 5)));
    w.reset();
    await expectLater(connector.connect(), throwsA(anything));
    expect(w.elapsedMilliseconds, lessThan(50));
  });
}
