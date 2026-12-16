/// The home link bridge: when phone and PC cannot reach each other
/// directly (away from home, no shared network), the gateway passes their
/// frames along. The frames are already sealed with the pairing key, which
/// only the two devices have: the gateway sees opaque text, never content.
///
/// A room is named by a hash derived from the pairing key. The PC keeps
/// one quiet socket open in its room; a phone joins when it needs the PC.
/// Control messages to the PC start with a NUL character, which a sealed
/// (base64) frame can never contain.
library;

import 'dart:async';

import 'package:shelf/shelf.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class LinkRelay {
  LinkRelay({this.maxRooms = 20000, this.maxFrame = 512 * 1024});

  final int maxRooms;
  final int maxFrame;
  final _pcs = <String, WebSocketChannel>{};
  final _phones = <String, WebSocketChannel>{};

  static final _room = RegExp(r'^[A-Za-z0-9_-]{43}$');

  /// Rooms with a PC online right now.
  int get rooms => _pcs.length;

  /// Handles `GET /link/<room>?role=pc|phone` (WebSocket upgrade).
  FutureOr<Response> handle(Request req, String room) {
    final role = req.url.queryParameters['role'];
    if (!_room.hasMatch(room) || (role != 'pc' && role != 'phone')) {
      return Response.badRequest(body: 'bad room');
    }
    return webSocketHandler(
      (WebSocketChannel ws, String? _) =>
          role == 'pc' ? _pc(room, ws) : _phone(room, ws),
      pingInterval: const Duration(seconds: 30),
    )(req);
  }

  void _pc(String room, WebSocketChannel ws) {
    if (_pcs.length >= maxRooms && !_pcs.containsKey(room)) {
      ws.sink.close(4429, 'full');
      return;
    }
    // A newer PC connection replaces the old one (restart, new network).
    _pcs.remove(room)?.sink.close(4000, 'replaced');
    _pcs[room] = ws;
    ws.stream.listen(
      (m) {
        if (m is! String || m.length > maxFrame) return;
        _phones[room]?.sink.add(m);
      },
      onDone: () {
        if (identical(_pcs[room], ws)) {
          _pcs.remove(room);
          _phones.remove(room)?.sink.close(4404, 'pc gone');
        }
      },
      cancelOnError: true,
    );
  }

  void _phone(String room, WebSocketChannel ws) {
    final pc = _pcs[room];
    if (pc == null) {
      ws.sink.close(4404, 'pc offline');
      return;
    }
    // One phone at a time: the newest wins.
    _phones.remove(room)?.sink.close(4000, 'replaced');
    _phones[room] = ws;
    pc.sink.add('\u0000open');
    ws.stream.listen(
      (m) {
        if (m is! String || m.length > maxFrame) return;
        _pcs[room]?.sink.add(m);
      },
      onDone: () {
        if (identical(_phones[room], ws)) {
          _phones.remove(room);
          _pcs[room]?.sink.add('\u0000close');
        }
      },
      cancelOnError: true,
    );
  }
}
