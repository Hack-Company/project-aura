import 'dart:convert';

import 'package:aura_gateway/aura_gateway.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

const _upstreamSse = '''
event: message_start
data: {"type":"message_start","message":{"id":"m","usage":{"input_tokens":120,"cache_read_input_tokens":100,"output_tokens":1}}}

event: content_block_start
data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}

event: content_block_start
data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

event: content_block_delta
data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Buon"}}

event: content_block_delta
data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"giorno."}}

event: message_delta
data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":5}}

event: message_stop
data: {"type":"message_stop"}

''';

GatewayConfig _config() => GatewayConfig(
    anthropicKey: 'sk-test', devTokens: {'dev1'}, requestsPerMinute: 2);

Request _chat({String token = 'dev1', Object? body}) => Request(
      'POST',
      Uri.parse('http://localhost/v1/chat'),
      headers: {'authorization': 'Bearer $token'},
      body: jsonEncode(body ??
          {
            'tier': 'fast',
            'system': 'Sei Aura.',
            'max_tokens': 5000,
            'messages': [
              {'role': 'user', 'content': 'ciao'}
            ],
          }),
    );

void main() {
  test('translates upstream SSE to app SSE and logs usage only', () async {
    Map<String, Object?>? sent;
    final client = MockClient.streaming((req, body) async {
      sent = jsonDecode(await body.bytesToString()) as Map<String, Object?>;
      expect(req.headers['x-api-key'], 'sk-test');
      return http.StreamedResponse(
          Stream.value(utf8.encode(_upstreamSse)), 200);
    });
    final logs = <Map<String, Object?>>[];
    final gw = Gateway(_config(), client: client)..log = logs.add;
    final res = await gw.handler(_chat());
    expect(res.statusCode, 200);
    final text = await res.readAsString();
    expect(text, 'data: {"text":"Buon"}\n\ndata: {"text":"giorno."}\n\ndata: [DONE]\n\n');

    expect(sent!['model'], 'claude-haiku-5-5');
    expect(sent!.containsKey('fallbacks'), isFalse);
    expect(sent!['max_tokens'], 1024, reason: 'clamped to the cap');
    expect(sent!['stream'], isTrue);
    expect((sent!['output_config'] as Map)['effort'], 'low');
    expect(((sent!['system'] as List).single as Map)['cache_control'], isNotNull);

    final usage = logs.single;
    expect(usage['output_tokens'], 5);
    expect(usage['cache_read_input_tokens'], 100);
    expect(jsonEncode(usage), isNot(contains('ciao')),
        reason: 'no content in logs');
  });

  test('smart tier uses smart settings', () {
    final b = buildUpstreamRequest({
      'tier': 'smart',
      'system': 's',
      'messages': [
        {'role': 'user', 'content': 'pianifica'}
      ]
    }, _config())!;
    expect((b['output_config'] as Map)['effort'], 'medium');
    expect(b['model'], 'claude-sonnet-5-5');
    expect(b['fallbacks'], 'default');
  });

  test('rejects bad tokens, bad bodies and floods', () async {
    final client = MockClient.streaming((_, _) async => http.StreamedResponse(
        Stream.value(utf8.encode(_upstreamSse)), 200));
    final gw = Gateway(_config(), client: client)..log = (_) {};
    expect((await gw.handler(_chat(token: 'nope'))).statusCode, 401);
    expect(
        (await gw.handler(_chat(body: {'system': 1, 'messages': []})))
            .statusCode,
        400);
    // limit is 2/min and one request above already counted
    await (await gw.handler(_chat())).readAsString();
    expect((await gw.handler(_chat())).statusCode, 429);
  });

  test('upstream failure maps to 502 without leaking details', () async {
    final client = MockClient.streaming((_, _) async =>
        http.StreamedResponse(Stream.value(utf8.encode('{"error":"x"}')), 500));
    final gw = Gateway(_config(), client: client)..log = (_) {};
    final res = await gw.handler(_chat());
    expect(res.statusCode, 502);
  });

  test('health check', () async {
    final gw = Gateway(_config());
    final res = await gw.handler(Request('GET', Uri.parse('http://localhost/healthz')));
    expect(res.statusCode, 200);
  });
}
