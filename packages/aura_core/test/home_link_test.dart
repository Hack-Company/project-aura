import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

class _End implements LinkChannel {
  _End(this._in, this._out);
  final StreamController<String> _in, _out;
  @override
  Stream<String> get incoming => _in.stream;
  @override
  void send(String frame) => _out.add(frame);
  @override
  Future<void> close() async {
    await _out.close();
  }
}

(LinkChannel, LinkChannel) _pair() {
  final a = StreamController<String>(), b = StreamController<String>();
  return (_End(a, b), _End(b, a));
}

/// A PC brain that uses the first tool it is given, then answers.
class _ToolBrain implements LlmClient {
  @override
  Stream<LlmDelta> stream(LlmRequest r) async* {
    final out = r.tools.isEmpty
        ? 'nessuno strumento'
        : await r.tools.first.run({'secondi': 60});
    yield LlmDelta('Fatto: $out. ');
    yield LlmDelta('Ultima domanda: ${r.turns.last.text}');
  }
}

void main() {
  test(
    'the phone thinks with the PC and its actions run on the phone',
    () async {
      final (phone, pc) = _pair();
      final code = LinkCipher.newCode();
      final host = HomeLinkHost(brain: () => _ToolBrain(), name: 'PC di casa');
      unawaited(host.serve(pc, await LinkCipher.fromCode(code)));
      var ran = <String, Object?>{};
      final client = HomeLinkClient(
        connect: () async => phone,
        code: () async => code.toLowerCase(),
      );
      final req = LlmRequest(
        system: 'sei Aura',
        turns: [Turn(TurnRole.user, 'metti un timer di un minuto')],
        tools: [
          FunctionTool(
            name: 'timer',
            description: 'timer',
            inputSchema: const {'type': 'object'},
            run: (i) async {
              ran = i;
              return 'timer avviato';
            },
          ),
        ],
      );
      final text = await client.stream(req).map((d) => d.text).join();
      expect(ran, {'secondi': 60});
      expect(text, contains('Fatto: timer avviato.'));
      expect(text, contains('metti un timer di un minuto'));
      expect(client.pcName, 'PC di casa');
      // A second question on the same connection.
      final again = await client.stream(req).map((d) => d.text).join();
      expect(again, contains('Fatto'));
    },
  );

  test('a device without the pairing code gets nothing', () async {
    final (phone, pc) = _pair();
    final host = HomeLinkHost(brain: () => _ToolBrain(), name: 'PC');
    unawaited(host.serve(pc, await LinkCipher.fromCode('ABCDEFGHJK')));
    final client = HomeLinkClient(
      connect: () async => phone,
      code: () async => 'ZZZZZZZZZZ',
    );
    await expectLater(
      client.stream(const LlmRequest(system: '', turns: [])).toList(),
      throwsA(isA<StateError>()),
    );
  });

  test('sealed frames: wrong key and tampering are refused', () async {
    final a = await LinkCipher.fromCode('ABCDEFGHJK');
    final b = await LinkCipher.fromCode('ABCDEFGHJM');
    final s = await a.seal({'t': 'x'});
    expect((await a.open(s))!['t'], 'x');
    expect(await b.open(s), isNull);
    final bytes = s.codeUnits.toList()..[20] ^= 1;
    expect(await a.open(String.fromCharCodes(bytes)), isNull);
  });

  test('the PC can ring a connected phone ("trova il telefono")', () async {
    final (phone, pc) = _pair();
    final code = LinkCipher.newCode();
    final host = HomeLinkHost(brain: () => _ToolBrain(), name: 'PC');
    expect(await host.push('ring'), 0);
    unawaited(host.serve(pc, await LinkCipher.fromCode(code)));
    final client = HomeLinkClient(
      connect: () async => phone,
      code: () async => code,
    );
    final got = <String>[];
    final sub = client.commands.listen(got.add);
    await client.probe();
    expect(host.phones, 1);
    expect(await host.push('ring'), 1);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(got, ['ring']);
    await sub.cancel();
  });
}
