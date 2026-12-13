/// The home link over the local network: a WebSocket on the PC (port
/// 47700) found by the phone with a broadcast on port 47701. What travels
/// is sealed with the pairing code ([LinkCipher]); the PC only listens
/// while "Cervello per il telefono" is on.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';

import 'connections.dart';

class HomeLinkNet {
  static const port = 47700;
  static const discoveryPort = 47701;
  static const name = 'homelink';
  static const _ask = 'AURA-LINK?';

  /// Saved pairing: {'code': ..., 'on': 'true'} on the PC, {'code': ...,
  /// 'host': last address} on the phone.
  static Future<Map<String, String>?> saved() => Connections.read(name);
  static Future<void> save(Map<String, String>? v) =>
      Connections.write(name, v);
}

class _WsChannel implements LinkChannel {
  _WsChannel(this._ws)
    : incoming = _ws.where((m) => m is String).cast<String>();
  final WebSocket _ws;
  @override
  final Stream<String> incoming;
  @override
  void send(String frame) => _ws.add(frame);
  @override
  Future<void> close() => _ws.close();
}

/// PC side: listens for phones while switched on.
class HomeLinkServer {
  HomeLinkServer(
    this.host, {
    this.port = HomeLinkNet.port,
    this.discoveryPort = HomeLinkNet.discoveryPort,
  });
  final HomeLinkHost host;
  final int port;
  final int discoveryPort;
  HttpServer? _http;
  RawDatagramSocket? _udp;

  bool get running => _http != null;

  Future<void> start(String code) async {
    await stop();
    final cipher = await LinkCipher.fromCode(code);
    final http = _http = await HttpServer.bind(InternetAddress.anyIPv4, port);
    http.listen((req) async {
      if (req.uri.path != '/link' ||
          !WebSocketTransformer.isUpgradeRequest(req)) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      unawaited(host.serve(_WsChannel(ws), cipher));
    });
    final udp = _udp = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      discoveryPort,
    );
    udp.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = udp.receive();
      if (d == null ||
          utf8.decode(d.data, allowMalformed: true) != HomeLinkNet._ask) {
        return;
      }
      udp.send(utf8.encode('AURA-LINK $port'), d.address, d.port);
    });
  }

  Future<void> stop() async {
    await _http?.close(force: true);
    _http = null;
    _udp?.close();
    _udp = null;
  }
}

/// Phone side: finds the PC on the Wi-Fi and opens the channel. After a
/// failure (away from home) it does not try again for a minute, so the
/// other brains answer at once.
class HomeLinkConnector {
  HomeLinkConnector({
    Future<Map<String, String>?> Function()? load,
    Future<void> Function(Map<String, String>)? store,
    this.port = HomeLinkNet.port,
    this.discoveryPort = HomeLinkNet.discoveryPort,
    this.broadcast = '255.255.255.255',
  }) : _load = load ?? HomeLinkNet.saved,
       _store = store ?? HomeLinkNet.save;

  final Future<Map<String, String>?> Function() _load;
  final Future<void> Function(Map<String, String>) _store;
  final int port;
  final int discoveryPort;
  final String broadcast;
  String? _host;
  DateTime? _failedAt;

  Future<String?> _discover() async {
    final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)
      ..broadcastEnabled = true;
    final found = Completer<String?>();
    s.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = s.receive();
      if (d != null &&
          utf8.decode(d.data, allowMalformed: true).startsWith('AURA-LINK ') &&
          !found.isCompleted) {
        found.complete(d.address.address);
      }
    });
    for (var i = 0; i < 3 && !found.isCompleted; i++) {
      s.send(
        utf8.encode(HomeLinkNet._ask),
        InternetAddress(broadcast),
        discoveryPort,
      );
      await Future.any([
        found.future,
        Future<void>.delayed(const Duration(milliseconds: 400)),
      ]);
    }
    s.close();
    return found.isCompleted ? found.future : null;
  }

  Future<LinkChannel> connect() async {
    final f = _failedAt;
    if (f != null && DateTime.now().difference(f).inSeconds < 60) {
      throw const SocketException('PC di casa non raggiungibile ora');
    }
    Future<WebSocket> open(String h) => WebSocket.connect(
      'ws://$h:$port/link',
    ).timeout(const Duration(seconds: 2));
    try {
      final saved = _host ?? (await _load())?['host'];
      if (saved != null) {
        try {
          final ws = await open(saved);
          _failedAt = null;
          return _WsChannel(ws);
        } catch (_) {}
      }
      final h = await _discover();
      if (h == null) throw const SocketException('PC di casa non trovato');
      final ws = await open(h);
      _host = h;
      final c = await _load() ?? {};
      if (c['host'] != h) await _store({...c, 'host': h});
      _failedAt = null;
      return _WsChannel(ws);
    } catch (e) {
      _failedAt = DateTime.now();
      rethrow;
    }
  }

  /// A new attempt right away (settings: "Prova").
  void reset() => _failedAt = null;
}

/// What the settings need, on either side.
class HomeLinkControl {
  HomeLinkControl.pc({required this.enable})
    : pair = null,
      probe = null,
      isPc = true;
  HomeLinkControl.phone({required this.pair, required this.probe})
    : enable = null,
      isPc = false;

  final bool isPc;

  /// PC: on (returns the pairing code to type on the phone) or off.
  final Future<String?> Function(bool on)? enable;

  /// Phone: saves the code (null forgets the PC).
  final Future<void> Function(String? code)? pair;

  /// Phone: tries the link now; the PC's name, or throws why not.
  final Future<String> Function()? probe;
}
