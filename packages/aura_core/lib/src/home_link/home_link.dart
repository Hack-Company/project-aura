/// Home link: the phone uses Aura's brain on the PC at home, over the
/// local network. Everything is encrypted end to end with a key derived
/// from the pairing code shown on the PC (AES-256-GCM); a device without
/// the code cannot read or send anything. The phone's own actions (timers,
/// calls, messages) still run on the phone: when the PC brain calls one,
/// the call travels back and the phone answers with the result.
///
/// Pure Dart: the transport is any text channel (a WebSocket in the app).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../models.dart';
import '../ports.dart';

/// A text channel between phone and PC (a WebSocket in the app).
abstract interface class LinkChannel {
  Stream<String> get incoming;
  void send(String frame);
  Future<void> close();
}

/// Frames sealed with the pairing key.
class LinkCipher {
  LinkCipher._(this._key);
  final SecretKey _key;
  static final _aes = AesGcm.with256bits();

  /// Pairing codes: 10 characters, no look-alikes (0/O, 1/I/L).
  static const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  static String newCode([Random? r]) {
    final rnd = r ?? Random.secure();
    return List.generate(
      10,
      (_) => alphabet[rnd.nextInt(alphabet.length)],
    ).join();
  }

  static String normalize(String code) =>
      code.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static Future<LinkCipher> fromCode(String code) async {
    final key =
        await Pbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: 60000,
          bits: 256,
        ).deriveKeyFromPassword(
          password: normalize(code),
          nonce: utf8.encode('aura-home-link-v1'),
        );
    return LinkCipher._(key);
  }

  /// The bridge room on the gateway: a hash of the key, so the gateway
  /// can match phone and PC without being able to rebuild the key.
  Future<String> room() async {
    final bytes = await _key.extractBytes();
    final h = await Sha256().hash([...utf8.encode('aura-link-room'), ...bytes]);
    return base64Url.encode(h.bytes).replaceAll('=', '');
  }

  Future<String> seal(Map<String, Object?> frame) async {
    final box = await _aes.encrypt(
      utf8.encode(
        jsonEncode({...frame, 'ts': DateTime.now().millisecondsSinceEpoch}),
      ),
      secretKey: _key,
    );
    return base64.encode(box.concatenation());
  }

  /// The frame, or null if it was not sealed with this key or is stale
  /// (older than two minutes: a replayed recording).
  Future<Map<String, Object?>?> open(String sealed) async {
    try {
      final box = SecretBox.fromConcatenation(
        base64.decode(sealed),
        nonceLength: 12,
        macLength: 16,
      );
      final clear = await _aes.decrypt(box, secretKey: _key);
      final m = (jsonDecode(utf8.decode(clear)) as Map).cast<String, Object?>();
      final ts = (m['ts'] as num?)?.toInt() ?? 0;
      if ((DateTime.now().millisecondsSinceEpoch - ts).abs() > 120000) {
        return null;
      }
      return m;
    } catch (_) {
      return null;
    }
  }
}

Map<String, Object?> _requestToJson(LlmRequest r) => {
  'system': r.system,
  'turns': [
    for (final t in r.turns)
      {'r': t.role.name, 'x': t.text, 'at': t.at.toIso8601String()},
  ],
  'tier': r.tier.name,
  'max': r.maxTokens,
  'notes': r.notes,
  'tools': [
    for (final t in r.tools)
      {'n': t.name, 'd': t.description, 's': t.inputSchema},
  ],
  'off': r.toolsDisabled,
  'pref': r.preferredTools,
};

LlmRequest _requestFromJson(
  Map<String, Object?> j,
  Future<String> Function(String name, Map<String, Object?> input) callBack,
) => LlmRequest(
  system: '${j['system'] ?? ''}',
  turns: [
    for (final t in (j['turns'] as List? ?? const []))
      Turn(
        TurnRole.values.byName('${(t as Map)['r']}'),
        '${t['x']}',
        at: DateTime.tryParse('${t['at']}'),
      ),
  ],
  tier: ModelTier.values.byName('${j['tier'] ?? 'fast'}'),
  maxTokens: (j['max'] as num?)?.toInt() ?? 300,
  notes: '${j['notes'] ?? ''}',
  tools: [
    for (final t in (j['tools'] as List? ?? const []))
      FunctionTool(
        name: '${(t as Map)['n']}',
        description: '${t['d']}',
        inputSchema: (t['s'] as Map).cast<String, Object?>(),
        run: (input) => callBack('${t['n']}', input),
      ),
  ],
  toolsDisabled: j['off'] == true,
  preferredTools: [for (final p in (j['pref'] as List? ?? const [])) '$p'],
);

/// PC side: answers the phone's requests with [brain].
class HomeLinkHost {
  HomeLinkHost({
    required this.brain,
    required this.name,
    this.onPhoneTurn,
    this.recent,
    this.syncShared,
    this.addresses,
  });

  /// The PC's addresses (home network, Tailscale...), told to the phone at
  /// every hello so it can find the PC again away from home.
  final Future<List<String>> Function()? addresses;

  /// The PC's brain (the local model).
  final LlmClient Function() brain;
  final String name;

  /// A question asked on the phone and the PC's answer: the PC keeps the
  /// conversation, so it can go on there.
  final void Function(String question, String answer)? onPhoneTurn;

  /// The PC's last turns, for the phone to go on from there.
  final List<Turn> Function()? recent;

  /// Shared documents (lists, expenses...): merges the phone's copies and
  /// returns the newest of each.
  final Future<Map<String, String>> Function(Map<String, String> phone)?
  syncShared;

  final _live = <(LinkChannel, LinkCipher)>{};

  /// Phones connected right now.
  int get phones => _live.length;

  /// Sends a command to every connected phone (e.g. 'ring' = "find my
  /// phone"); returns how many got it.
  Future<int> push(String command) async {
    var sent = 0;
    for (final (ch, cipher) in _live.toList()) {
      try {
        ch.send(await cipher.seal({'t': 'cmd', 'cmd': command}));
        sent++;
      } catch (_) {
        _live.remove((ch, cipher));
      }
    }
    return sent;
  }

  /// Serves one phone connection until it closes. Frames not sealed with
  /// [cipher] (a stranger on the network) close the connection.
  Future<void> serve(LinkChannel ch, LinkCipher cipher) async {
    final pending = <String, Completer<String>>{};
    var calls = 0;
    final done = Completer<void>();
    late StreamSubscription<String> sub;
    sub = ch.incoming.listen(
      (raw) async {
        final f = await cipher.open(raw);
        if (f == null) {
          await sub.cancel();
          await ch.close();
          if (!done.isCompleted) done.complete();
          return;
        }
        switch (f['t']) {
          case 'hello':
            _live.add((ch, cipher));
            ch.send(
              await cipher.seal({
                't': 'hello',
                'name': name,
                if (addresses != null) 'addrs': await addresses!(),
              }),
            );
          case 'tool_result':
            pending.remove('${f['call']}')?.complete('${f['out']}');
          case 'recent':
            final turns = recent?.call() ?? const <Turn>[];
            ch.send(
              await cipher.seal({
                't': 'recent',
                'id': f['id'],
                'turns': [
                  for (final t
                      in turns.length > 10
                          ? turns.sublist(turns.length - 10)
                          : turns)
                    {
                      'r': t.role.name,
                      'x': t.text,
                      'at': t.at.toIso8601String(),
                    },
                ],
              }),
            );
          case 'sync':
            final phone = ((f['data'] as Map?) ?? const {}).map(
              (k, v) => MapEntry('$k', '$v'),
            );
            final merged = await syncShared?.call(phone) ?? const {};
            ch.send(
              await cipher.seal({'t': 'synced', 'id': f['id'], 'data': merged}),
            );
          case 'req':
            final id = f['id'];
            Future<String> callBack(String tool, Map<String, Object?> input) {
              final c = '${calls++}';
              final wait = pending[c] = Completer<String>();
              cipher
                  .seal({
                    't': 'tool',
                    'id': id,
                    'call': c,
                    'name': tool,
                    'input': input,
                  })
                  .then(ch.send);
              return wait.future.timeout(
                const Duration(seconds: 60),
                onTimeout: () => 'il telefono non ha risposto',
              );
            }

            try {
              final req = _requestFromJson(
                (f['req'] as Map).cast<String, Object?>(),
                callBack,
              );
              final answer = StringBuffer();
              await for (final d in brain().stream(req)) {
                if (d.text.isNotEmpty) {
                  answer.write(d.text);
                  ch.send(
                    await cipher.seal({'t': 'delta', 'id': id, 'x': d.text}),
                  );
                }
              }
              ch.send(await cipher.seal({'t': 'done', 'id': id}));
              final last = req.turns.isEmpty ? null : req.turns.last;
              if (last != null &&
                  last.role == TurnRole.user &&
                  answer.isNotEmpty) {
                onPhoneTurn?.call(last.text, answer.toString().trim());
              }
            } catch (e) {
              ch.send(await cipher.seal({'t': 'error', 'id': id, 'm': '$e'}));
            }
        }
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      onError: (Object _) {
        if (!done.isCompleted) done.complete();
      },
    );
    await done.future;
    _live.remove((ch, cipher));
  }
}

/// Phone side: an [LlmClient] that thinks with the PC at home.
class HomeLinkClient implements LlmClient {
  HomeLinkClient({required this.connect, required this.code, this.onAddresses});

  /// The PC's addresses, as it told them at the last hello.
  final void Function(List<String> addrs)? onAddresses;

  /// Opens a channel to the PC, or throws if it is not reachable.
  final Future<LinkChannel> Function() connect;

  /// The pairing code (null: not paired, every request fails at once).
  final Future<String?> Function() code;

  LinkCipher? _cipher;
  String? _cipherCode;
  LinkChannel? _ch;
  Stream<Map<String, Object?>>? _frames;
  int _ids = 0;
  final _commands = StreamController<String>.broadcast();

  /// Commands the PC sends while connected (e.g. 'ring').
  Stream<String> get commands => _commands.stream;

  /// Name of the PC once connected, for the settings.
  String? pcName;

  Future<LinkCipher> _key() async {
    final c = await code();
    if (c == null || c.isEmpty) throw StateError('telefono non abbinato al PC');
    if (_cipher == null || _cipherCode != c) {
      _cipher = await LinkCipher.fromCode(c);
      _cipherCode = c;
    }
    return _cipher!;
  }

  Future<(LinkChannel, Stream<Map<String, Object?>>)> _open() async {
    final cipher = await _key();
    final ch = _ch;
    final frames = _frames;
    if (ch != null && frames != null) return (ch, frames);
    final next = await connect();
    final stream = next.incoming
        .asyncMap(cipher.open)
        .where((f) => f != null)
        .cast<Map<String, Object?>>()
        .asBroadcastStream();
    final hello = stream.firstWhere((f) => f['t'] == 'hello');
    next.send(await cipher.seal({'t': 'hello'}));
    try {
      final h = await hello.timeout(const Duration(seconds: 4));
      pcName = '${h['name']}';
      if (h['addrs'] case final List<Object?> a) {
        onAddresses?.call([for (final x in a) '$x']);
      }
    } catch (_) {
      await next.close();
      throw StateError('il PC non risponde (codice di abbinamento diverso?)');
    }
    _ch = next;
    _frames = stream;
    stream.listen(
      (f) {
        if (f['t'] == 'cmd') _commands.add('${f['cmd']}');
      },
      onDone: _drop,
      onError: (Object _) => _drop(),
    );
    return (next, stream);
  }

  void _drop() {
    _ch = null;
    _frames = null;
  }

  /// Checks the link (settings: "Prova").
  Future<String> probe() async {
    await _open();
    return pcName ?? 'PC';
  }

  Future<Map<String, Object?>> _ask(Map<String, Object?> frame) async {
    final (ch, frames) = await _open();
    final cipher = await _key();
    final id = 'x${_ids++}';
    final reply = frame['t'] == 'sync' ? 'synced' : frame['t'];
    final answer = frames
        .firstWhere((f) => f['id'] == id && f['t'] == reply)
        .timeout(const Duration(seconds: 15));
    ch.send(await cipher.seal({...frame, 'id': id}));
    return answer;
  }

  /// The PC's last turns, to go on with a conversation started there.
  Future<List<Turn>> recent() async {
    final f = await _ask({'t': 'recent'});
    return [
      for (final t in (f['turns'] as List? ?? const []))
        Turn(
          TurnRole.values.byName('${(t as Map)['r']}'),
          '${t['x']}',
          at: DateTime.tryParse('${t['at']}'),
        ),
    ];
  }

  /// Sends the phone's shared documents and gets back the newest of each.
  Future<Map<String, String>> sync(Map<String, String> mine) async {
    final f = await _ask({'t': 'sync', 'data': mine});
    return ((f['data'] as Map?) ?? const {}).map(
      (k, v) => MapEntry('$k', '$v'),
    );
  }

  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    final (ch, frames) = await _open();
    final cipher = (await _key());
    final id = _ids++;
    final tools = {for (final t in request.tools) t.name: t};
    final out = StreamController<LlmDelta>();
    final sub = frames
        .where((f) => f['id'] == id)
        .listen(
          (f) async {
            switch (f['t']) {
              case 'delta':
                out.add(LlmDelta('${f['x']}'));
              case 'tool':
                final t = tools['${f['name']}'];
                var result = 'azione non disponibile sul telefono';
                if (t != null) {
                  try {
                    result = await t.run(
                      (f['input'] as Map).cast<String, Object?>(),
                    );
                  } catch (e) {
                    result = 'non riuscito: $e';
                  }
                }
                ch.send(
                  await cipher.seal({
                    't': 'tool_result',
                    'id': id,
                    'call': f['call'],
                    'out': result,
                  }),
                );
              case 'done':
                out.add(const LlmDelta('', done: true));
                await out.close();
              case 'error':
                out.addError(StateError('${f['m']}'));
                await out.close();
            }
          },
          onDone: () {
            if (!out.isClosed) {
              out.addError(StateError('collegamento col PC interrotto'));
              out.close();
            }
          },
        );
    ch.send(
      await cipher.seal({'t': 'req', 'id': id, 'req': _requestToJson(request)}),
    );
    try {
      yield* out.stream;
    } finally {
      await sub.cancel();
    }
  }
}

/// PC side of the gateway bridge: one socket to the gateway carries one
/// phone at a time. The gateway says when a phone joins ("\u0000open")
/// and leaves ("\u0000close"); in between, every frame belongs to that
/// phone's session, served like a phone on the home network.
class RelaySessions {
  RelaySessions(this.host, this.cipher);
  final HomeLinkHost host;
  final LinkCipher cipher;
  _RelaySession? _current;

  /// Serves [gateway] until it closes.
  Future<void> run(LinkChannel gateway) async {
    await for (final m in gateway.incoming) {
      if (m == '\u0000open') {
        _current?.end();
        final s = _current = _RelaySession(gateway);
        unawaited(host.serve(s, cipher));
      } else if (m == '\u0000close') {
        _current?.end();
        _current = null;
      } else {
        _current?.frames.add(m);
      }
    }
    _current?.end();
    _current = null;
  }
}

class _RelaySession implements LinkChannel {
  _RelaySession(this._gateway);
  final LinkChannel _gateway;
  final frames = StreamController<String>();
  bool _open = true;

  @override
  Stream<String> get incoming => frames.stream;

  @override
  void send(String frame) {
    if (_open) _gateway.send(frame);
  }

  void end() {
    if (!_open) return;
    _open = false;
    unawaited(frames.close());
  }

  /// A stranger's frame closes only this session, never the PC's socket.
  @override
  Future<void> close() async => end();
}
