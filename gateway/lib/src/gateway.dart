/// The gateway handler. Pure shelf, no framework.
///
/// Privacy: request and response bodies are never logged or stored. Only
/// token usage per request is logged, for cost tracking.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart';

import 'config.dart';
import 'relay.dart';

class Gateway {
  Gateway(this.config, {http.Client? client, DateTime Function()? now})
      : _client = client ?? http.Client(),
        _now = now ?? DateTime.now;

  final GatewayConfig config;
  final http.Client _client;
  final DateTime Function() _now;
  final _windows = <String, List<DateTime>>{};

  /// Phone <-> PC bridge for the home link away from home.
  final relay = LinkRelay();

  /// Usage log sink (stdout in production, captured in tests).
  void Function(Map<String, Object?>) log =
      (m) => print(jsonEncode(m)); // ignore: avoid_print

  Handler get handler => const Pipeline().addHandler(_route);

  Future<Response> _route(Request req) async {
    if (req.method == 'GET' && req.url.path == 'healthz') {
      return Response.ok('ok');
    }
    if (req.method == 'POST' && req.url.path == 'v1/chat') return _chat(req);
    final seg = req.url.pathSegments;
    if (req.method == 'GET' && seg.length == 2 && seg.first == 'link') {
      return await relay.handle(req, seg[1]);
    }
    return Response.notFound('not found');
  }

  String? _authorize(Request req) {
    final h = req.headers['authorization'] ?? '';
    if (!h.startsWith('Bearer ')) return null;
    final token = h.substring(7).trim();
    // M6: verify the subscription session token (RevenueCat entitlement).
    return config.devTokens.contains(token) ? token : null;
  }

  bool _allow(String user) {
    final now = _now();
    final w = _windows.putIfAbsent(user, () => [])
      ..removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
    if (w.length >= config.requestsPerMinute) return false;
    w.add(now);
    return true;
  }

  Future<Response> _chat(Request req) async {
    final user = _authorize(req);
    if (user == null) return Response(401, body: 'unauthorized');
    if (!_allow(user)) return Response(429, body: 'slow down');

    final Map<String, Object?> body;
    try {
      body = jsonDecode(await req.readAsString()) as Map<String, Object?>;
    } catch (_) {
      return Response(400, body: 'bad json');
    }
    final upstreamBody = buildUpstreamRequest(body, config);
    if (upstreamBody == null) return Response(400, body: 'bad request');

    final upReq = http.Request('POST', Uri.parse('${config.upstream}/v1/messages'))
      ..headers.addAll({
        'content-type': 'application/json',
        'x-api-key': config.anthropicKey,
        'anthropic-version': '2026-10-21',
        if (upstreamBody.containsKey('fallbacks'))
          'anthropic-beta': 'server-side-fallback-2026-07-01',
      })
      ..body = jsonEncode(upstreamBody);

    final started = _now();
    final http.StreamedResponse up;
    try {
      up = await _client.send(upReq).timeout(const Duration(seconds: 10));
    } catch (_) {
      return Response(502, body: 'upstream unavailable');
    }
    if (up.statusCode != 200) {
      await up.stream.drain<void>();
      log({'event': 'upstream_error', 'status': up.statusCode});
      return Response(up.statusCode == 429 ? 503 : 502, body: 'upstream error');
    }

    final out = translate(up.stream.transform(utf8.decoder), onUsage: (u) {
      log({
        'event': 'usage',
        'user': user.hashCode,
        'model': upstreamBody['model'],
        'ms': _now().difference(started).inMilliseconds,
        ...u,
      });
    });
    return Response.ok(
      out.map(utf8.encode),
      headers: {
        'content-type': 'text/event-stream',
        'cache-control': 'no-cache',
        'x-accel-buffering': 'no',
      },
      context: {'shelf.io.buffer_output': false},
    );
  }
}

/// Maps the app's small request format to the Messages API.
/// Returns null when the input is invalid.
Map<String, Object?>? buildUpstreamRequest(
    Map<String, Object?> body, GatewayConfig config) {
  final tier = body['tier'] == 'smart' ? 'smart' : 'fast';
  final system = body['system'];
  final messages = body['messages'];
  if (system is! String || messages is! List || messages.isEmpty) return null;
  final clean = <Map<String, String>>[];
  for (final m in messages) {
    if (m is! Map) return null;
    final role = m['role'];
    final content = m['content'];
    if ((role != 'user' && role != 'assistant') || content is! String) {
      return null;
    }
    clean.add({'role': role as String, 'content': content});
  }
  if (clean.last['role'] != 'user') return null;
  final requested = (body['max_tokens'] as num?)?.toInt() ?? 300;
  final model = tier == 'smart' ? config.modelSmart : config.modelFast;
  return {
    'model': model,
    'max_tokens': requested.clamp(32, config.maxTokensCap),
    'stream': true,
    // Stable persona prompt first, cached: near-free after the first call.
    'system': [
      {
        'type': 'text',
        'text': system,
        'cache_control': {'type': 'ephemeral'},
      }
    ],
    'messages': clean,
    'output_config': {
      'effort': tier == 'smart' ? config.effortSmart : config.effortFast,
    },
    // Server-side refusal fallback; Haiku has none, so only for others.
    if (!model.contains('haiku')) 'fallbacks': 'default',
  };
}

/// Converts the Messages API SSE stream into the app's minimal SSE format:
///   data: {"text": "..."}  ...  data: [DONE]
Stream<String> translate(Stream<String> upstream,
    {void Function(Map<String, Object?> usage)? onUsage}) async* {
  final usage = <String, Object?>{};
  var buffer = '';
  var done = false;
  await for (final chunk in upstream) {
    buffer += chunk.replaceAll('\r\n', '\n');
    int idx;
    while ((idx = buffer.indexOf('\n\n')) >= 0) {
      final event = buffer.substring(0, idx);
      buffer = buffer.substring(idx + 2);
      for (final line in const LineSplitter().convert(event)) {
        if (!line.startsWith('data:')) continue;
        final Object? json;
        try {
          json = jsonDecode(line.substring(5).trim());
        } catch (_) {
          continue;
        }
        if (json is! Map) continue;
        switch (json['type']) {
          case 'message_start':
            final u = (json['message'] as Map?)?['usage'];
            if (u is Map) usage.addAll(u.cast<String, Object?>());
          case 'content_block_delta':
            final delta = json['delta'];
            if (delta is Map && delta['type'] == 'text_delta') {
              final text = delta['text'];
              if (text is String && text.isNotEmpty) {
                yield 'data: ${jsonEncode({'text': text})}\n\n';
              }
            }
          case 'message_delta':
            final u = json['usage'];
            if (u is Map) usage.addAll(u.cast<String, Object?>());
            final stop = (json['delta'] as Map?)?['stop_reason'];
            if (stop != null) usage['stop_reason'] = stop;
          case 'error':
            usage['error'] = (json['error'] as Map?)?['type'];
            done = true;
          case 'message_stop':
            done = true;
        }
      }
      if (done) break;
    }
    if (done) break;
  }
  onUsage?.call(usage);
  yield 'data: [DONE]\n\n';
}
