import 'dart:async';
import 'dart:io';

import 'package:aura_gateway/aura_gateway.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late Gateway gateway;
  final room = 'a' * 43;

  setUp(() async {
    gateway = Gateway(GatewayConfig(anthropicKey: 'k'));
    server = await io.serve(gateway.handler, InternetAddress.loopbackIPv4, 0);
  });
  tearDown(() => server.close(force: true));

  Future<WebSocket> join(String role, [String? r]) => WebSocket.connect(
    'ws://127.0.0.1:${server.port}/link/${r ?? room}?role=$role',
  );

  test('a phone with no PC online is turned away', () async {
    final phone = await join('phone');
    await phone.drain<void>();
    expect(phone.closeCode, 4404);
  });

  test(
    'frames pass both ways; the PC hears when a phone comes and goes',
    () async {
      final pc = await join('pc');
      final atPc = StreamIterator(pc);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final phone = await join('phone');
      final atPhone = StreamIterator(phone);
      expect(await atPc.moveNext(), isTrue);
      expect(atPc.current, '\u0000open');
      phone.add('sealed-from-phone');
      expect(await atPc.moveNext(), isTrue);
      expect(atPc.current, 'sealed-from-phone');
      pc.add('sealed-from-pc');
      expect(await atPhone.moveNext(), isTrue);
      expect(atPhone.current, 'sealed-from-pc');
      await phone.close();
      expect(await atPc.moveNext(), isTrue);
      expect(atPc.current, '\u0000close');
      await pc.close();
    },
  );

  test('a bad room name is refused', () async {
    await expectLater(join('pc', 'short'), throwsA(isA<WebSocketException>()));
  });
}
