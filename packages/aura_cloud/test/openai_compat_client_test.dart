import 'dart:convert';

import 'package:aura_cloud/aura_cloud.dart';
import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

String sse(List<Map<String, Object?>> chunks) => [
  for (final c in chunks) 'data: ${jsonEncode(c)}\n\n',
  'data: [DONE]\n\n',
].join();

Map<String, Object?> chunk(Map<String, Object?> delta, [String? finish]) => {
  'choices': [
    {'index': 0, 'delta': delta, 'finish_reason': finish},
  ],
};

class _Timer implements AuraTool {
  final calls = <Map<String, Object?>>[];
  @override
  String get name => 'timer';
  @override
  String get description => 'avvia un timer';
  @override
  Map<String, Object?> get inputSchema => {'type': 'object'};
  @override
  Future<String> run(Map<String, Object?> input) async {
    calls.add(input);
    return 'fatto';
  }
}

void main() {
  test('streams text, runs a tool, continues with its result', () async {
    final sent = <Map<String, Object?>>[];
    final client = MockClient.streaming((req, body) async {
      expect(req.url.toString(), 'https://api.example.com/v1/chat/completions');
      expect(req.headers['authorization'], 'Bearer k');
      sent.add(jsonDecode(await body.bytesToString()) as Map<String, Object?>);
      final events = sent.length == 1
          ? [
              chunk({'role': 'assistant', 'content': 'Metto il timer.'}),
              chunk({
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'c1',
                    'type': 'function',
                    'function': {'name': 'timer', 'arguments': '{"sec'},
                  },
                ],
              }),
              chunk({
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {'arguments': 'ondi":300}'},
                  },
                ],
              }, 'tool_calls'),
            ]
          : [
              chunk({'content': 'Fatto, cinque minuti.'}, 'stop'),
            ];
      return http.StreamedResponse(Stream.value(utf8.encode(sse(events))), 200);
    });
    final timer = _Timer();
    final llm = OpenAiCompatLlmClient(
      apiKey: () async => 'k',
      baseUrl: 'https://api.example.com/v1/',
      modelFast: 'm-fast',
      client: client,
    );
    final out = await llm
        .stream(
          LlmRequest(
            system: 'sei Aura',
            turns: const [Turn(TurnRole.user, 'timer 5 minuti')],
            tools: [timer],
          ),
        )
        .map((d) => d.text)
        .join();
    expect(out, 'Metto il timer. Fatto, cinque minuti.');
    expect(timer.calls.single, {'secondi': 300});
    expect(sent.first['model'], 'm-fast');
    final msgs = (sent.last['messages'] as List).cast<Map<String, Object?>>();
    expect(msgs.first['role'], 'system');
    expect(msgs[2]['tool_calls'], isNotEmpty);
    expect(msgs[3], {'role': 'tool', 'tool_call_id': 'c1', 'content': 'fatto'});
  });

  test('no key header for local servers, friendly errors', () async {
    final client = MockClient.streaming((req, body) async {
      expect(req.headers.containsKey('authorization'), isFalse);
      return http.StreamedResponse(Stream.value(utf8.encode('no')), 401);
    });
    final llm = OpenAiCompatLlmClient(
      apiKey: () async => null,
      baseUrl: 'http://localhost:11434/v1',
      modelFast: 'qwen3:8b',
      client: client,
      name: 'Ollama',
    );
    expect(
      () => llm
          .stream(
            const LlmRequest(system: 's', turns: [Turn(TurnRole.user, 'ciao')]),
          )
          .drain<void>(),
      throwsA(
        predicate((e) => '$e' == 'chiave di Ollama non valida o mancante'),
      ),
    );
  });

  test('every provider has an address, except custom', () {
    for (final p in CloudProvider.all) {
      if (p.id == 'custom') continue;
      expect(Uri.parse(p.baseUrl).isAbsolute, isTrue, reason: p.id);
      expect(p.modelFast, isNotEmpty, reason: p.id);
    }
    expect(CloudProvider.byId('nope').id, 'claude');
  });
}
