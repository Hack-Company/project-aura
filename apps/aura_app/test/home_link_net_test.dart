import 'dart:io';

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

  test('the addresses the PC told are tried, and remembered', () async {
    final code = LinkCipher.newCode();
    final server = HomeLinkServer(
      HomeLinkHost(
        brain: () => FakeLlm(delay: Duration.zero, reply: (_) => 'ok'),
        name: 'PC',
        addresses: () async => ['100.100.1.1', '127.0.0.1'],
      ),
      port: 47714,
      discoveryPort: 47715,
    );
    await server.start(code);
    addTearDown(server.stop);
    // No last address and no broadcast reply: only the told addresses.
    var saved = <String, String>{
      'code': code,
      'manual': '10.255.255.1',
      'addrs': '127.0.0.1',
    };
    final connector = HomeLinkConnector(
      load: () async => saved,
      store: (v) async => saved = v,
      port: 47714,
      discoveryPort: 47799,
      broadcast: '127.0.0.1',
    );
    final client = HomeLinkClient(
      connect: connector.connect,
      code: () async => saved['code'],
      onAddresses: connector.rememberAddresses,
    );
    expect(await client.probe(), 'PC');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(saved['addrs'], '100.100.1.1,127.0.0.1');
    expect(HomeLinkNet.isTailnet('100.100.1.1'), isTrue);
    expect(HomeLinkNet.isTailnet('100.10.1.1'), isFalse);
  });

  test('away from home the phone reaches the PC through the bridge', () async {
    // A stand-in for the gateway bridge: pairs the PC and phone sockets.
    final pcs = <String, WebSocket>{};
    final gw = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => gw.close(force: true));
    gw.listen((req) async {
      final room = req.uri.pathSegments.last;
      final role = req.uri.queryParameters['role'];
      final ws = await WebSocketTransformer.upgrade(req);
      if (role == 'pc') {
        pcs[room] = ws;
        return;
      }
      final pc = pcs[room];
      if (pc == null) return ws.close(4404);
      pc.add('\u0000open');
      final toPhone = pc.listen(ws.add);
      ws.listen(
        pc.add,
        onDone: () {
          toPhone.cancel();
          pc.add('\u0000close');
        },
      );
    });
    final gateway = 'http://127.0.0.1:${gw.port}';
    final code = LinkCipher.newCode();
    final server = HomeLinkServer(
      HomeLinkHost(
        brain: () => FakeLlm(delay: Duration.zero, reply: (_) => 'Dal ponte.'),
        name: 'PC-PONTE',
      ),
      port: 47716,
      discoveryPort: 47717,
      gateway: gateway,
    );
    await server.start(code);
    addTearDown(server.stop);
    for (var i = 0; i < 50 && !server.bridged; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(server.bridged, isTrue);
    final connector = HomeLinkConnector(
      load: () async => {'code': code},
      store: (_) async {},
      port: 47798,
      discoveryPort: 47797,
      broadcast: '127.0.0.1',
      gateway: gateway,
    );
    final client = HomeLinkClient(
      connect: connector.connect,
      code: () async => code,
    );
    expect(await client.probe(), 'PC-PONTE');
    expect(connector.route, 'ponte');
    final text = await client
        .stream(LlmRequest(system: '', turns: [Turn(TurnRole.user, 'ciao')]))
        .map((d) => d.text)
        .join();
    expect(text.trim(), 'Dal ponte.');
  });
}
