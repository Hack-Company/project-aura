/// Any online brain that speaks the OpenAI-style Chat Completions API, with
/// the user's own key: OpenAI, OpenRouter, Groq, Mistral, Google Gemini (its
/// OpenAI endpoint), DeepSeek, xAI, a local Ollama or LM Studio, and so on.
///
/// Same behaviour as the Claude client: text streams as it is written, and
/// Aura's tools run in between rounds of the same answer.
library;

import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;

/// A known provider: where its API lives and sensible default models.
class CloudProvider {
  const CloudProvider({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.modelFast,
    required this.modelSmart,
    this.needsKey = true,
    this.keyHint = '',
  });

  final String id;
  final String name;
  final String baseUrl;
  final String modelFast;
  final String modelSmart;
  final bool needsKey;

  /// Where the user gets a key (shown in settings).
  final String keyHint;

  /// 'claude' uses the Anthropic API; every other id is OpenAI-compatible.
  static const claude = CloudProvider(
    id: 'claude',
    name: 'Anthropic Claude',
    baseUrl: 'https://api.anthropic.com/v1',
    modelFast: 'claude-haiku-5-5',
    modelSmart: 'claude-sonnet-5-5',
    keyHint: 'console.anthropic.com',
  );

  /// Ready-made entries; "custom" lets the user type any compatible address.
  static const all = [
    claude,
    CloudProvider(
      id: 'openai',
      name: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      modelFast: 'gpt-5-mini',
      modelSmart: 'gpt-5',
      keyHint: 'platform.openai.com',
    ),
    CloudProvider(
      id: 'gemini',
      name: 'Google Gemini',
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
      // Aliases that follow Google's newest Flash: free of charge with a
      // free key from AI Studio (Pro is not in the free tier).
      modelFast: 'gemini-flash-latest',
      modelSmart: 'gemini-flash-latest',
      keyHint: 'aistudio.google.com',
    ),
    CloudProvider(
      id: 'mistral',
      name: 'Mistral',
      baseUrl: 'https://api.mistral.ai/v1',
      modelFast: 'mistral-small-latest',
      modelSmart: 'mistral-large-latest',
      keyHint: 'console.mistral.ai',
    ),
    CloudProvider(
      id: 'openrouter',
      name: 'OpenRouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      modelFast: 'openai/gpt-5-mini',
      modelSmart: 'anthropic/claude-sonnet-5-5',
      keyHint: 'openrouter.ai',
    ),
    CloudProvider(
      id: 'groq',
      name: 'Groq',
      baseUrl: 'https://api.groq.com/openai/v1',
      modelFast: 'openai/gpt-oss-120b',
      modelSmart: 'openai/gpt-oss-120b',
      keyHint: 'console.groq.com',
    ),
    CloudProvider(
      id: 'cerebras',
      name: 'Cerebras',
      baseUrl: 'https://api.cerebras.ai/v1',
      modelFast: 'gpt-oss-120b',
      modelSmart: 'gpt-oss-120b',
      keyHint: 'cloud.cerebras.ai',
    ),
    CloudProvider(
      id: 'deepseek',
      name: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com/v1',
      modelFast: 'deepseek-chat',
      modelSmart: 'deepseek-reasoner',
      keyHint: 'platform.deepseek.com',
    ),
    CloudProvider(
      id: 'ollama',
      name: 'Ollama (sul tuo computer)',
      baseUrl: 'http://localhost:11434/v1',
      modelFast: 'qwen3:8b',
      modelSmart: 'qwen3:8b',
      needsKey: false,
    ),
    CloudProvider(
      id: 'custom',
      name: 'Altro compatibile OpenAI',
      baseUrl: '',
      modelFast: '',
      modelSmart: '',
      needsKey: false,
    ),
  ];

  static CloudProvider byId(String? id) =>
      all.firstWhere((p) => p.id == id, orElse: () => claude);
}

class OpenAiCompatLlmClient implements LlmClient {
  OpenAiCompatLlmClient({
    required this.apiKey,
    required this.baseUrl,
    required this.modelFast,
    String? modelSmart,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    this.maxToolRounds = 8,
    this.name = 'il servizio online',
  }) : modelSmart = (modelSmart == null || modelSmart.isEmpty)
           ? modelFast
           : modelSmart,
       _client = client ?? http.Client();

  /// Read at each request, so a key changed in settings applies at once.
  /// May return null for servers without keys (Ollama, LM Studio).
  final Future<String?> Function() apiKey;
  final String baseUrl;
  final String modelFast;
  final String modelSmart;
  final Duration timeout;
  final int maxToolRounds;

  /// Shown in error messages ("OpenAI ha risposto 500").
  final String name;
  final http.Client _client;

  Uri get endpoint {
    var b = baseUrl.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    if (b.endsWith('/chat/completions')) return Uri.parse(b);
    return Uri.parse('$b/chat/completions');
  }

  /// The request body for [r] with [messages] so far. Public for tests.
  Map<String, Object?> body(LlmRequest r, List<Map<String, Object?>> messages) {
    final smart = r.tier == ModelTier.smart;
    return {
      'model': smart ? modelSmart : modelFast,
      'stream': true,
      'max_tokens': r.maxTokens < 256 ? 256 : r.maxTokens,
      'messages': messages,
      if (r.tools.isNotEmpty)
        'tools': [
          for (final t in r.tools)
            {
              'type': 'function',
              'function': {
                'name': t.name,
                'description': t.description,
                'parameters': t.inputSchema,
              },
            },
        ],
      if (r.tools.isNotEmpty && r.toolsDisabled) 'tool_choice': 'none',
    };
  }

  /// System prompt first, then the conversation with merged repeated roles.
  static List<Map<String, Object?>> initialMessages(LlmRequest r) {
    final system = [
      r.system,
      if (r.notes.isNotEmpty) 'Note per questa risposta: ${r.notes}.',
    ].join('\n');
    final out = <Map<String, Object?>>[
      {'role': 'system', 'content': system},
    ];
    for (final t in r.turns) {
      if (t.role == TurnRole.system || t.text.trim().isEmpty) continue;
      final role = t.role == TurnRole.user ? 'user' : 'assistant';
      if (out.length == 1 && role == 'assistant') continue;
      if (out.length > 1 && out.last['role'] == role) {
        out.last['content'] = '${out.last['content']}\n${t.text}';
      } else {
        out.add({'role': role, 'content': t.text});
      }
    }
    return out;
  }

  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    final key = await apiKey();
    final tools = {for (final t in request.tools) t.name: t};
    final messages = initialMessages(request);
    for (var round = 0; round <= maxToolRounds; round++) {
      final req = http.Request('POST', endpoint)
        ..headers.addAll({
          'content-type': 'application/json',
          'accept': 'text/event-stream',
          if (key != null && key.isNotEmpty) 'authorization': 'Bearer $key',
        })
        ..body = jsonEncode(body(request, messages));
      final res = await _client.send(req).timeout(timeout);
      if (res.statusCode != 200) {
        throw CloudApiException(
          name,
          res.statusCode,
          await res.stream.bytesToString(),
        );
      }
      final turn = ChatCompletionTurn();
      yield* turn.read(res.stream.transform(utf8.decoder));
      final calls = turn.toolCalls;
      if (calls.isEmpty) break;
      messages.add({
        'role': 'assistant',
        'content': turn.text.isEmpty ? null : turn.text,
        'tool_calls': [
          for (final c in calls)
            {
              'id': c.id,
              'type': 'function',
              'function': {'name': c.name, 'arguments': c.arguments},
            },
        ],
      });
      final images = <String>[];
      for (final c in calls) {
        final tool = tools[c.name];
        String out;
        try {
          if (tool == null) {
            out = 'strumento sconosciuto';
          } else {
            Map<String, Object?> args;
            try {
              final j = jsonDecode(c.arguments.isEmpty ? '{}' : c.arguments);
              args = j is Map ? j.cast<String, Object?>() : const {};
            } catch (_) {
              args = const {};
            }
            out = await tool.run(args);
          }
        } catch (e) {
          out = 'errore: $e';
        }
        if (out.startsWith(toolImagePrefix)) {
          images.add(out.substring(toolImagePrefix.length));
          out = 'immagine allegata nel messaggio seguente';
        }
        messages.add({'role': 'tool', 'tool_call_id': c.id, 'content': out});
      }
      // Tool messages carry text only: pictures follow as a user message.
      if (images.isNotEmpty) {
        messages.add({
          'role': 'user',
          'content': [
            for (final b64 in images)
              {
                'type': 'image_url',
                'image_url': {'url': 'data:image/jpeg;base64,$b64'},
              },
          ],
        });
      }
      if (turn.text.isNotEmpty) yield const LlmDelta(' ');
    }
    yield const LlmDelta('', done: true);
  }

  void close() => _client.close();
}

class ToolCallParts {
  String id = '';
  String name = '';
  final _args = StringBuffer();
  String get arguments => _args.toString();
}

/// One streamed Chat Completions answer: its text and the tool calls,
/// rebuilt from the pieces each chunk carries.
class ChatCompletionTurn {
  final _calls = <int, ToolCallParts>{};
  final _text = StringBuffer();
  String? finishReason;
  String get text => _text.toString();
  List<ToolCallParts> get toolCalls {
    final keys = _calls.keys.toList()..sort();
    return [
      for (final k in keys)
        if (_calls[k]!.name.isNotEmpty) _calls[k]!,
    ];
  }

  Stream<LlmDelta> read(Stream<String> chunks) async* {
    var buffer = '';
    await for (final chunk in chunks) {
      buffer += chunk.replaceAll('\r\n', '\n');
      int idx;
      while ((idx = buffer.indexOf('\n')) >= 0) {
        final line = buffer.substring(0, idx).trim();
        buffer = buffer.substring(idx + 1);
        final t = _line(line);
        if (t != null && t.isNotEmpty) yield LlmDelta(t);
      }
    }
    final t = _line(buffer.trim());
    if (t != null && t.isNotEmpty) yield LlmDelta(t);
  }

  String? _line(String line) {
    if (!line.startsWith('data:')) return null;
    final data = line.substring(5).trim();
    if (data.isEmpty || data == '[DONE]') return null;
    final Object? json;
    try {
      json = jsonDecode(data);
    } catch (_) {
      return null;
    }
    if (json is! Map) return null;
    if (json['error'] != null) {
      final err = json['error'];
      throw CloudApiException(
        'il servizio online',
        529,
        err is Map ? '${err['message'] ?? err}' : '$err',
      );
    }
    final choices = json['choices'];
    if (choices is! List || choices.isEmpty) return null;
    final c = (choices.first as Map).cast<String, Object?>();
    final reason = c['finish_reason'];
    if (reason is String) finishReason = reason;
    final delta = (c['delta'] as Map?)?.cast<String, Object?>();
    if (delta == null) return null;
    for (final raw in (delta['tool_calls'] as List?) ?? const []) {
      final tc = (raw as Map).cast<String, Object?>();
      final i = (tc['index'] as num?)?.toInt() ?? _calls.length;
      final parts = _calls.putIfAbsent(i, ToolCallParts.new);
      final id = tc['id'];
      if (id is String && id.isNotEmpty) parts.id = id;
      final f = (tc['function'] as Map?)?.cast<String, Object?>();
      final n = f?['name'];
      if (n is String && n.isNotEmpty) parts.name = n;
      final a = f?['arguments'];
      if (a is String) parts._args.write(a);
    }
    for (final p in _calls.values) {
      if (p.id.isEmpty) p.id = 'call_${_calls.values.toList().indexOf(p)}';
    }
    final content = delta['content'];
    if (content is String && content.isNotEmpty) {
      _text.write(content);
      return content;
    }
    return null;
  }
}

class CloudApiException implements Exception {
  const CloudApiException(this.service, this.status, this.body);
  final String service;
  final int status;
  final String body;
  @override
  String toString() => switch (status) {
    401 || 403 => 'chiave di $service non valida o mancante',
    402 => 'credito di $service esaurito',
    404 => '$service non trova il modello o l\'indirizzo indicato',
    429 => 'troppe richieste a $service, riprovo tra poco',
    _ =>
      '$service ha risposto $status: '
          '${body.length > 200 ? body.substring(0, 200) : body}',
  };
}
