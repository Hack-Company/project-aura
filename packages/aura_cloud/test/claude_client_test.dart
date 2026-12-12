import 'dart:convert';

import 'package:aura_cloud/aura_cloud.dart';
import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

String sse(List<Map<String, Object?>> events) =>
    [for (final e in events) 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n']
        .join();

Map<String, Object?> start(int i, Map<String, Object?> block) =>
    {'type': 'content_block_start', 'index': i, 'content_block': block};
Map<String, Object?> delta(int i, Map<String, Object?> d) =>
    {'type': 'content_block_delta', 'index': i, 'delta': d};
Map<String, Object?> stop(int i) => {'type': 'content_block_stop', 'index': i};
Map<String, Object?> done(String reason) => {
      'type': 'message_delta',
      'delta': {'stop_reason': reason},
    };

void main() {
  test('streams text, runs a tool, continues with its result', () async {
    final sent = <Map<String, Object?>>[];
    final client = MockClient.streaming((req, body) async {
      final json = jsonDecode(await body.bytesToString()) as Map<String, Object?>;
      sent.add(json);
      expect(req.headers['x-api-key'], 'k');
      expect(req.headers['anthropic-version'], '2026-10-21');
      final first = sent.length == 1;
      final events = first
          ? [
              start(0, {'type': 'text', 'text': ''}),
              delta(0, {'type': 'text_delta', 'text': 'Metto il timer.'}),
              stop(0),
              start(1, {
                'type': 'tool_use',
                'id': 't1',
                'name': 'timer',
                'input': {},
              }),
              delta(1, {'type': 'input_json_delta', 'partial_json': '{"sec'}),
              delta(1, {'type': 'input_json_delta', 'partial_json': 'ondi":300}'}),
              stop(1),
              done('tool_use'),
              {'type': 'message_stop'},
            ]
          : [
              start(0, {'type': 'text', 'text': ''}),
              delta(0, {'type': 'text_delta', 'text': 'Fatto, cinque minuti.'}),
              stop(0),
              done('end_turn'),
              {'type': 'message_stop'},
            ];
      return http.StreamedResponse(
        Stream.value(utf8.encode(sse(events))),
        200,
      );
    });
    final ran = <Map<String, Object?>>[];
    final llm = ClaudeLlmClient(
      apiKey: () async => 'k',
      client: client,
      webSearch: false,
    );
    final out = await llm
        .stream(
          LlmRequest(
            system: 'Sei Aura.',
            turns: [Turn(TurnRole.user, 'timer di 5 minuti', at: DateTime(2026))],
            tools: [
              FunctionTool(
                name: 'timer',
                description: 'avvia un timer',
                inputSchema: const {'type': 'object'},
                run: (i) async {
                  ran.add(i);
                  return 'timer avviato';
                },
              ),
            ],
          ),
        )
        .map((d) => d.text)
        .join();
    expect(out, 'Metto il timer. Fatto, cinque minuti.');
    expect(ran.single, {'secondi': 300});
    expect(sent, hasLength(2));
    final second = sent[1]['messages']! as List;
    expect((second[1] as Map)['role'], 'assistant');
    final result = ((second[2] as Map)['content'] as List).single as Map;
    expect(result['tool_use_id'], 't1');
    expect(result['content'], 'timer avviato');
    expect(sent[0].containsKey('temperature'), isFalse);
    expect(sent[0]['thinking'], {'type': 'disabled'});
  });

  test('no key: a clear error', () async {
    final llm = ClaudeLlmClient(apiKey: () async => null);
    expect(
      () => llm
          .stream(LlmRequest(system: 's', turns: [
            Turn(TurnRole.user, 'ciao', at: DateTime(2026)),
          ]))
          .drain<void>(),
      throwsA(isA<ClaudeException>()),
    );
  });
}
