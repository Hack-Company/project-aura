/// Streaming client for the Aura gateway.
///
/// The app never holds model provider keys. It talks to Hack Company's
/// gateway (EU hosted), which authenticates the subscription, applies rate
/// limits, and forwards to the model provider with zero data retention.
///
/// Wire format (Server-Sent Events):
///   POST {baseUrl}/v1/chat  {"tier","system","max_tokens","messages":[{"role","content"}]}
///   data: {"text":"..."}\n\n   ... repeated
///   data: [DONE]\n\n
library;

import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;

class GatewayLlmClient implements LlmClient {
  GatewayLlmClient({
    required this.baseUrl,
    required this.tokenProvider,
    http.Client? client,
    this.timeout = const Duration(seconds: 8),
  }) : _client = client ?? http.Client();

  final Uri baseUrl;

  /// Returns the short-lived session token for the user's subscription.
  final Future<String> Function() tokenProvider;
  final Duration timeout;
  final http.Client _client;

  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    final req = http.Request('POST', baseUrl.resolve('/v1/chat'))
      ..headers.addAll({
        'content-type': 'application/json',
        'accept': 'text/event-stream',
        'authorization': 'Bearer ${await tokenProvider()}',
      })
      ..body = jsonEncode(encodeRequest(request));

    final res = await _client.send(req).timeout(timeout);
    if (res.statusCode != 200) {
      throw GatewayException(res.statusCode, await res.stream.bytesToString());
    }
    yield* parseSse(res.stream.transform(utf8.decoder));
  }

  static Map<String, Object?> encodeRequest(LlmRequest r) => {
        'tier': r.tier.name,
        'system': r.system,
        'max_tokens': r.maxTokens,
        'messages': [
          for (final t in r.turns)
            if (t.role != TurnRole.system)
              {
                'role': t.role == TurnRole.user ? 'user' : 'assistant',
                'content': t.text,
              }
        ],
      };

  /// Parses an SSE text stream into deltas. Public for testing.
  static Stream<LlmDelta> parseSse(Stream<String> chunks) async* {
    var buffer = '';
    await for (final chunk in chunks) {
      buffer += chunk;
      int idx;
      while ((idx = buffer.indexOf('\n\n')) >= 0) {
        final event = buffer.substring(0, idx);
        buffer = buffer.substring(idx + 2);
        for (final line in const LineSplitter().convert(event)) {
          if (!line.startsWith('data:')) continue;
          final data = line.substring(5).trim();
          if (data == '[DONE]') {
            yield const LlmDelta('', done: true);
            return;
          }
          final json = jsonDecode(data) as Map<String, Object?>;
          final text = json['text'];
          if (text is String && text.isNotEmpty) yield LlmDelta(text);
        }
      }
    }
  }

  void close() => _client.close();
}

class GatewayException implements Exception {
  GatewayException(this.status, this.body);
  final int status;
  final String body;
  @override
  String toString() => 'GatewayException($status): $body';
}
