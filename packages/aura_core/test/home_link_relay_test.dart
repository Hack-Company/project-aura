import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

/// One side of a socket; [sent] collects what this side sends.
class _Sock implements LinkChannel {
  final inbox = StreamController<String>();
  final sent = StreamController<String>();
  @override
  Stream<String> get incoming => inbox.stream;
  @override
  void send(String frame) => sent.add(frame);
  @override
  Future<void> close() async {
    await sent.close();
  }
}

class _Echo implements LlmClient {
  @override
  Stream<LlmDelta> stream(LlmRequest r) async* {
    yield LlmDelta('dal PC: ${r.turns.last.text}');
  }
}

void main() {
  test('away from home, the phone reaches the PC through the bridge and '
      'learns its addresses', () async {
    final code = LinkCipher.newCode();
    final cipher = await LinkCipher.fromCode(code);
    final room = await cipher.room();
    expect(room, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    // Same code, same room; another code, another room.
    expect(await (await LinkCipher.fromCode(code)).room(), room);
    expect(
      await (await LinkCipher.fromCode(LinkCipher.newCode())).room(),
      isNot(room),
    );

    final host = HomeLinkHost(
      brain: () => _Echo(),
      name: 'PC di casa',
      addresses: () async => ['100.101.1.2', '192.168.1.20'],
    );
    // The gateway, simulated: PC socket and phone socket wired together.
    final pcSock = _Sock(), phoneSock = _Sock();
    unawaited(RelaySessions(host, cipher).run(pcSock));
    pcSock.sent.stream.listen(phoneSock.inbox.add);
    phoneSock.sent.stream.listen(pcSock.inbox.add);
    pcSock.inbox.add('\u0000open');

    List<String>? told;
    final client = HomeLinkClient(
      connect: () async => phoneSock,
      code: () async => code,
      onAddresses: (a) => told = a,
    );
    final req = LlmRequest(system: 's', turns: [Turn(TurnRole.user, 'ciao')]);
    expect(await client.stream(req).map((d) => d.text).join(), 'dal PC: ciao');
    expect(told, ['100.101.1.2', '192.168.1.20']);
  });

  test('a stranger on the bridge closes only its own session', () async {
    final cipher = await LinkCipher.fromCode(LinkCipher.newCode());
    final host = HomeLinkHost(brain: () => _Echo(), name: 'PC');
    final pcSock = _Sock();
    var closed = false;
    pcSock.sent.stream.listen((_) {}, onDone: () => closed = true);
    unawaited(RelaySessions(host, cipher).run(pcSock));
    pcSock.inbox
      ..add('\u0000open')
      ..add('not-a-sealed-frame');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(closed, isFalse);
  });
}
