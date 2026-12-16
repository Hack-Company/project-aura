/// The browser extension talks to Aura on this PC through a tiny HTTP
/// server bound to 127.0.0.1 only (never reachable from the network), with
/// a secret token the user copies from Settings into the extension.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:aura_core/aura_core.dart';

import 'secure_store.dart';

class BrowserBridge {
  BrowserBridge(this.brain, {this.port = defaultPort});

  static const defaultPort = 47703;
  static const _tokenName = 'aura_browser_token';

  final AuraBrain brain;
  final int port;
  HttpServer? _server;
  String? _token;

  bool get running => _server != null;

  /// The secret the extension must send; made once and kept encrypted.
  static Future<String> token() async {
    final old = await secureStorage.read(key: _tokenName);
    if (old != null && old.length >= 24) return old;
    final r = Random.secure();
    const abc = 'abcdefghijkmnpqrstuvwxyz23456789';
    final t = List.generate(28, (_) => abc[r.nextInt(abc.length)]).join();
    await secureStorage.write(key: _tokenName, value: t);
    return t;
  }

  Future<void> start() async {
    if (_server != null) return;
    _token = await token();
    try {
      final s = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      _server = s;
      s.listen((r) => unawaited(_handle(r)));
    } catch (_) {
      // Port taken (another Aura?): the extension says it can't reach us.
    }
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final origin = req.headers.value('origin') ?? '';
    // Only extensions (and tests without an origin) may call.
    final okOrigin =
        origin.isEmpty ||
        origin.startsWith('chrome-extension://') ||
        origin.startsWith('moz-extension://') ||
        origin.startsWith('extension://');
    if (okOrigin && origin.isNotEmpty) {
      res.headers
        ..set('access-control-allow-origin', origin)
        ..set('access-control-allow-headers', 'content-type, x-aura-token')
        ..set('access-control-allow-methods', 'GET, POST, OPTIONS');
    }
    try {
      if (req.method == 'OPTIONS') {
        res.statusCode = okOrigin ? 204 : 403;
        return;
      }
      if (!okOrigin || req.headers.value('x-aura-token') != _token) {
        res.statusCode = 401;
        _json(res, {'error': 'codice non valido: copialo dalle Impostazioni'});
        return;
      }
      if (req.method == 'GET' && req.uri.path == '/ping') {
        _json(res, {'ok': true, 'name': 'Aura'});
        return;
      }
      if (req.method == 'POST' && req.uri.path == '/ask') {
        final body = await utf8.decoder.bind(req).join();
        final j = (jsonDecode(body) as Map).cast<String, Object?>();
        final q = '${j['q'] ?? ''}'.trim();
        if (q.isEmpty) {
          res.statusCode = 400;
          _json(res, {'error': 'domanda vuota'});
          return;
        }
        final page = [
          if ('${j['title'] ?? ''}'.isNotEmpty) 'titolo: ${j['title']}',
          if ('${j['url'] ?? ''}'.isNotEmpty) 'indirizzo: ${j['url']}',
          if ('${j['selection'] ?? ''}'.isNotEmpty)
            'testo selezionato: ${j['selection']}',
          if ('${j['text'] ?? ''}'.isNotEmpty) 'pagina: ${j['text']}',
        ].join('\n');
        final answer = await brain
            .answerInWriting(q, page: page)
            .timeout(const Duration(seconds: 90));
        _json(res, {'answer': answer});
        return;
      }
      res.statusCode = 404;
    } catch (e) {
      res.statusCode = 500;
      _json(res, {'error': '$e'});
    } finally {
      await res.close();
    }
  }

  static void _json(HttpResponse res, Map<String, Object?> body) {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
  }
}
