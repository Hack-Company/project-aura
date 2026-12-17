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

  test('reads how long a "too many requests" asks to wait', () {
    Duration? w(String body, [Map<String, String> h = const {}]) =>
        OpenAiCompatLlmClient.retryAfter(h, body);
    expect(w('', {'retry-after': '7'}), const Duration(seconds: 7));
    expect(w('Please try again in 7.5s.'), const Duration(milliseconds: 7500));
    expect(
      w('Please try again in 2m30.5s.'),
      const Duration(seconds: 150, milliseconds: 500),
    );
    expect(w('Please try again in 1h2m3s.'), const Duration(seconds: 3723));
    expect(w('Please try again in 850ms.'), const Duration(milliseconds: 850));
    expect(w('Rate limit reached'), isNull);
  });

  test('a short 429 is waited out, a long one rests the service', () async {
    OpenAiCompatLlmClient.wakeAll();
    var calls = 0;
    var limit = '0.1';
    final client = MockClient.streaming((req, body) async {
      calls++;
      if (calls == 1) {
        return http.StreamedResponse(
          Stream.value(utf8.encode('{"error":{"message":"slow down"}}')),
          429,
          headers: {'retry-after': limit},
        );
      }
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            sse([
              chunk({'content': 'Eccomi.'}, 'stop'),
            ]),
          ),
        ),
        200,
      );
    });
    OpenAiCompatLlmClient llm(String url) => OpenAiCompatLlmClient(
      apiKey: () async => 'k',
      baseUrl: url,
      modelFast: 'm',
      client: client,
      name: 'Groq',
    );
    const req = LlmRequest(system: 's', turns: [Turn(TurnRole.user, 'ciao')]);
    expect(
      await llm('https://a.example/v1').stream(req).map((d) => d.text).join(),
      'Eccomi.',
    );
    expect(calls, 2);
    calls = 0;
    limit = '3600';
    final b = llm('https://b.example/v1');
    await expectLater(
      b.stream(req).join(),
      throwsA(
        predicate((e) => '$e' == 'troppe richieste a Groq (pausa 60 minuti)'),
      ),
    );
    // Resting: not even asked, so the next brain answers at once.
    await expectLater(b.stream(req).join(), throwsA(isA<CloudApiException>()));
    expect(calls, 1);
    OpenAiCompatLlmClient.wakeAll();
  });

  test('gpt-oss gets room to think and thinks briefly', () {
    final llm = OpenAiCompatLlmClient(
      apiKey: () async => 'k',
      baseUrl: 'https://x/v1',
      modelFast: 'openai/gpt-oss-120b',
    );
    final b = llm.body(
      const LlmRequest(system: 's', turns: [], maxTokens: 300),
      const [],
    );
    expect(b['max_tokens'], 812);
    expect(b['reasoning_effort'], 'low');
  });
}
