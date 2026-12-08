import 'dart:convert';

import 'package:aura_cloud/aura_cloud.dart';
import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  test('parses SSE split across chunks', () async {
    final chunks = Stream.fromIterable([
      'data: {"text":"Cia',
      'o"}\n\ndata: {"text":" mondo"}\n\n',
      'data: [DONE]\n\n',
    ]);
    final deltas = await GatewayLlmClient.parseSse(chunks).toList();
    expect(deltas.map((d) => d.text).join(), 'Ciao mondo');
    expect(deltas.last.done, isTrue);
  });

  test('streams from gateway with bearer token', () async {
    late http.BaseRequest seen;
    final client = MockClient.streaming((req, body) async {
      seen = req;
      final payload = jsonDecode(await body.bytesToString()) as Map;
      expect(payload['tier'], 'fast');
      expect((payload['messages'] as List).single['role'], 'user');
      return http.StreamedResponse(
          Stream.value(utf8.encode('data: {"text":"Ok."}\n\ndata: [DONE]\n\n')),
          200);
    });
    final llm = GatewayLlmClient(
        baseUrl: Uri.parse('https://gw.example'),
        tokenProvider: () async => 't0k',
        client: client);
    final out = await llm
        .stream(const LlmRequest(system: 's', turns: [Turn(TurnRole.user, 'ciao')]))
        .toList();
    expect(seen.headers['authorization'], 'Bearer t0k');
    expect(out.first.text, 'Ok.');
  });
}
