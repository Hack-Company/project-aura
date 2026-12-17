/// The home link: a WebSocket on the PC (port 47700) found by the phone
/// with a broadcast on port 47701. Away from home the phone tries the
/// addresses the PC told it (a Tailscale address works from anywhere),
/// then the bridge on the gateway, if the build has one. What travels is
/// sealed with the pairing code ([LinkCipher]) on every path: the bridge
/// only passes sealed text along. The PC only listens while "Cervello per
/// il telefono" is on.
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

  /// Tailscale and other VPN addresses (100.64.0.0/10).
  static bool isTailnet(String ip) {
    final p = ip.split('.');
    if (p.length != 4 || p[0] != '100') return false;
    final b = int.tryParse(p[1]) ?? 0;
    return b >= 64 && b < 128;
  }

  /// This PC's IPv4 addresses, the ones reachable from away first.
  static Future<List<String>> addresses() async {
    try {
      final all = [
        for (final i in await NetworkInterface.list(
          type: InternetAddressType.IPv4,
        ))
          for (final a in i.addresses)
            if (!a.isLoopback && !a.isLinkLocal) a.address,
      ];
      all.sort((a, b) => (isTailnet(a) ? 0 : 1) - (isTailnet(b) ? 0 : 1));
      return all.take(6).toList();
    } catch (_) {
      return const [];
    }
  }

  /// The bridge address on the gateway for a pairing code's room.
  static Uri bridge(String gateway, String room, String role) {
    final g = Uri.parse(gateway);
    return g.replace(
      scheme: g.scheme == 'http' ? 'ws' : 'wss',
      path: '${g.path.replaceAll(RegExp(r'/$'), '')}/link/$room',
      queryParameters: {'role': role},
    );
  }

  /// Windows: lets the phone in through Tailscale too. When Windows asks,
  /// people pick "private networks", but the Tailscale adapter counts as a
  /// public one: the port stayed closed away from home. One rule, only for
  /// Aura's port and only from the home network and the tailnet; asked
  /// once with the usual Windows administrator prompt.
  static Future<void> openFirewall() async {
    if (!Platform.isWindows) return;
    final c = await saved() ?? {};
    if (c['fw'] == '2') return;
    const rule =
        "New-NetFirewallRule -DisplayName 'AuraOS collegamento telefono' "
        '-Direction Inbound -Protocol TCP -LocalPort $port '
        '-RemoteAddress LocalSubnet,100.64.0.0/10 -Action Allow -Profile Any; '
        "New-NetFirewallRule -DisplayName 'AuraOS ricerca telefono' "
        '-Direction Inbound -Protocol UDP -LocalPort $discoveryPort '
        '-RemoteAddress LocalSubnet -Action Allow -Profile Any';
    try {
      await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        "Start-Process powershell -Verb RunAs -WindowStyle Hidden -Wait "
            "-ArgumentList '-NoProfile','-Command',\"$rule\"",
      ]);
      await save({...c, 'fw': '2'});
    } catch (_) {}
  }

  static final _rooms = <String, Future<String>>{};
  static Future<String> room(String code) =>
      _rooms[code] ??= LinkCipher.fromCode(code).then((c) => c.room());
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
    this.gateway = '',
  });
  final HomeLinkHost host;

  /// Gateway base URL: when set, the PC also waits for its phone on the
  /// bridge, for when the phone is away from home.
  final String gateway;
  bool _bridgeOn = false;
  WebSocket? _bridge;

  /// The PC is reachable through the bridge right now.
  bool get bridged => _bridge != null;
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
    if (gateway.isNotEmpty) {
      _bridgeOn = true;
      unawaited(_keepBridge(code, cipher));
    }
  }

  /// One quiet socket to the gateway, opened again after a drop with a
  /// growing pause (5 s up to 5 min), so a PC offline costs nothing.
  Future<void> _keepBridge(String code, LinkCipher cipher) async {
    var wait = 5;
    final room = await HomeLinkNet.room(code);
    while (_bridgeOn) {
      try {
        final ws = _bridge = await WebSocket.connect(
          '${HomeLinkNet.bridge(gateway, room, 'pc')}',
        ).timeout(const Duration(seconds: 10));
        ws.pingInterval = const Duration(seconds: 45);
        wait = 5;
        await RelaySessions(host, cipher).run(_WsChannel(ws));
      } catch (_) {}
      _bridge = null;
      if (!_bridgeOn) break;
      await Future<void>.delayed(Duration(seconds: wait));
      wait = (wait * 2).clamp(5, 300);
    }
  }

  Future<void> stop() async {
    _bridgeOn = false;
    await _bridge?.close();
    _bridge = null;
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
    this.gateway = '',
  }) : _load = load ?? HomeLinkNet.saved,
       _store = store ?? HomeLinkNet.save;

  final Future<Map<String, String>?> Function() _load;
  final Future<void> Function(Map<String, String>) _store;
  final int port;
  final int discoveryPort;
  final String broadcast;

  /// Gateway base URL for the bridge (empty: no bridge in this build).
  final String gateway;
  String? _host;

  /// How the last connection went: 'casa', 'remoto' (Tailscale or another
  /// saved address) or 'ponte' (the gateway bridge).
  String? route;

  /// Keeps the addresses the PC told at its hello, for next time.
  Future<void> rememberAddresses(List<String> addrs) async {
    final c = await _load() ?? {};
    final joined = addrs.join(',');
    if (c['addrs'] != joined) await _store({...c, 'addrs': joined});
  }

  /// The first of [hosts] that answers within 2 seconds, all tried at once.
  Future<(String, WebSocket)?> _first(List<String> hosts) async {
    if (hosts.isEmpty) return null;
    final won = Completer<(String, WebSocket)?>();
    var left = hosts.length;
    for (final h in hosts) {
      WebSocket.connect('ws://$h:$port/link')
          .timeout(const Duration(seconds: 2))
          .then(
            (ws) {
              if (won.isCompleted) {
                ws.close();
              } else {
                won.complete((h, ws));
              }
            },
            onError: (Object _) {
              if (--left == 0 && !won.isCompleted) won.complete(null);
            },
          );
    }
    return won.future;
  }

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
    try {
      final saved = await _load() ?? {};
      final last = _host ?? saved['host'];
      final manual = saved['manual'];
      final known = [
        if (manual != null && manual.isNotEmpty) manual,
        if (last != manual) ?last,
        for (final a in (saved['addrs'] ?? '').split(','))
          if (a.isNotEmpty && a != last && a != manual) a,
      ];
      // 1. Where the PC was, and the addresses it told (Tailscale too).
      var hit = await _first(known);
      // 2. On the home Wi-Fi, the broadcast finds it after a change.
      if (hit == null) {
        final h = await _discover();
        if (h != null) hit = await _first([h]);
      }
      if (hit != null) {
        final (h, ws) = hit;
        route = HomeLinkNet.isTailnet(h) ? 'remoto' : 'casa';
        _host = h;
        if (saved['host'] != h) await _store({...saved, 'host': h});
        _failedAt = null;
        return _WsChannel(ws);
      }
      // 3. Away from home: the bridge on the gateway, if there is one.
      final code = saved['code'];
      if (gateway.isNotEmpty && code != null) {
        final ws = await WebSocket.connect(
          '${HomeLinkNet.bridge(gateway, await HomeLinkNet.room(code), 'phone')}',
        ).timeout(const Duration(seconds: 3));
        route = 'ponte';
        _failedAt = null;
        return _WsChannel(ws);
      }
      throw const SocketException('PC di casa non trovato');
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
