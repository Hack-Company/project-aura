/// Claude straight from the device, with the user's own API key (development
/// and power users; the launch build goes through the EU gateway).
///
/// Streams text as it is written and runs Aura's tools in between: when the
/// model asks for a tool, the client runs it and continues the same answer
/// with the result, so the voice just keeps talking.
library;

import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;

class ClaudeLlmClient implements LlmClient {
  ClaudeLlmClient({
    required this.apiKey,
    http.Client? client,
    this.modelFast = 'claude-haiku-5-5',
    this.modelSmart = 'claude-sonnet-5-5',
    this.webSearch = true,
    this.timeout = const Duration(seconds: 15),
    this.maxToolRounds = 5,
  }) : _client = client ?? http.Client();

  /// Read when each request starts, so a key changed in settings applies at
  /// once.
  final Future<String?> Function() apiKey;
  final String modelFast;
  final String modelSmart;

  /// Lets the model search the web (Anthropic's server tool).
  final bool webSearch;
  final Duration timeout;
  final int maxToolRounds;
  final http.Client _client;

  static const apiVersion = '2026-10-21';
  static final _endpoint = Uri.parse('https://api.anthropic.com/v1/messages');

  /// The Messages API request for [r] with [messages] so far. Public for
  /// tests.
  Map<String, Object?> body(LlmRequest r, List<Map<String, Object?>> messages) {
    final smart = r.tier == ModelTier.smart;
    final tools = [
      for (final t in r.tools)
        {
          'name': t.name,
          'description': t.description,
          'input_schema': t.inputSchema,
        },
      if (webSearch)
        {
          'type': 'web_search_20260318',
          'name': 'web_search',
          'max_uses': 3,
          'user_location': {
            'type': 'approximate',
            'country': 'IT',
            'timezone': 'Europe/Rome',
          },
        },
    ];
    final system = [
      r.system,
      if (r.notes.isNotEmpty) 'Note per questa risposta: ${r.notes}.',
    ].join('\n');
    return {
      'model': smart ? modelSmart : modelFast,
      'max_tokens': r.maxTokens < 256 ? 256 : r.maxTokens,
      'stream': true,
      // The persona is stable: cached, near free after the first call.
      'system': [
        {
          'type': 'text',
          'text': system,
          'cache_control': {'type': 'ephemeral'},
        },
      ],
      'messages': messages,
      // Spoken replies want speed: no visible deliberation on the fast tier.
      if (!smart) 'thinking': {'type': 'disabled'},
      'output_config': {'effort': smart ? 'medium' : 'low'},
      if (tools.isNotEmpty) 'tools': tools,
      if (tools.isNotEmpty && r.toolsDisabled)
        'tool_choice': {'type': 'none'},
    };
  }

  /// The conversation as the API wants it: starting with the user,
  /// alternating roles (Aura's own initiatives can leave two in a row).
  static List<Map<String, Object?>> initialMessages(LlmRequest r) {
    final out = <Map<String, Object?>>[];
    for (final t in r.turns) {
      if (t.role == TurnRole.system || t.text.trim().isEmpty) continue;
      final role = t.role == TurnRole.user ? 'user' : 'assistant';
      if (out.isEmpty && role == 'assistant') continue;
      if (out.isNotEmpty && out.last['role'] == role) {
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
    if (key == null || key.isEmpty) {
      throw const ClaudeException(401, 'chiave API mancante');
    }
    final tools = {for (final t in request.tools) t.name: t};
    final messages = initialMessages(request);
    for (var round = 0; round <= maxToolRounds; round++) {
      final req = http.Request('POST', _endpoint)
        ..headers.addAll({
          'content-type': 'application/json',
          'accept': 'text/event-stream',
          'x-api-key': key,
          'anthropic-version': apiVersion,
        })
        ..body = jsonEncode(body(request, messages));
      final res = await _client.send(req).timeout(timeout);
      if (res.statusCode != 200) {
        throw ClaudeException(res.statusCode, await res.stream.bytesToString());
      }
      final turn = AssistantTurn();
      yield* turn.read(res.stream.transform(utf8.decoder));
      final content = [
        for (final b in turn.blocks)
          if (b.isNotEmpty && !(b['type'] == 'text' && '${b['text']}'.isEmpty))
            b,
      ];
      if (content.isNotEmpty) {
        messages.add({'role': 'assistant', 'content': content});
      }
      if (turn.stopReason == 'refusal') {
        yield const LlmDelta(' Su questo preferisco non rispondere.');
        break;
      }
      if (turn.stopReason == 'pause_turn') continue; // server tool running
      if (turn.stopReason != 'tool_use') break;
      final results = <Map<String, Object?>>[];
      for (final call in turn.blocks.where((b) => b['type'] == 'tool_use')) {
        final tool = tools[call['name']];
        String out;
        var failed = false;
        try {
          out = tool == null
              ? 'strumento sconosciuto'
              : await tool.run(
                  (call['input'] as Map?)?.cast<String, Object?>() ?? const {},
                );
        } catch (e) {
          out = 'errore: $e';
          failed = true;
        }
        results.add({
          'type': 'tool_result',
          'tool_use_id': call['id'],
          'content': out.startsWith(toolImagePrefix)
              ? [
                  {
                    'type': 'image',
                    'source': {
                      'type': 'base64',
                      'media_type': 'image/jpeg',
                      'data': out.substring(toolImagePrefix.length),
                    },
                  },
                ]
              : out,
          if (failed) 'is_error': true,
        });
      }
      messages.add({'role': 'user', 'content': results});
      // Keep sentences apart across rounds.
      if (turn.text.isNotEmpty) yield const LlmDelta(' ');
    }
    yield const LlmDelta('', done: true);
  }

  void close() => _client.close();
}

/// One streamed assistant message: yields its text and rebuilds every
/// content block (text, tool calls, thinking, web search) to send back.
class AssistantTurn {
  final blocks = <Map<String, Object?>>[];
  final _json = <int, StringBuffer>{};
  String? stopReason;
  final _text = StringBuffer();
  String get text => _text.toString();

  Stream<LlmDelta> read(Stream<String> chunks) async* {
    var buffer = '';
    await for (final chunk in chunks) {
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
          final t = _apply(json.cast<String, Object?>());
          if (t != null && t.isNotEmpty) yield LlmDelta(t);
        }
      }
    }
  }

  /// Applies one event; returns new text to speak, if any.
  String? _apply(Map<String, Object?> e) {
    switch (e['type']) {
      case 'content_block_start':
        final b = Map<String, Object?>.from(e['content_block']! as Map);
        final i = e['index']! as int;
        while (blocks.length <= i) {
          blocks.add({});
        }
        blocks[i] = b;
        if (b['type'] == 'tool_use' || b['type'] == 'server_tool_use') {
          _json[i] = StringBuffer();
        }
      case 'content_block_delta':
        final i = e['index']! as int;
        final b = blocks[i];
        final d = (e['delta']! as Map).cast<String, Object?>();
        switch (d['type']) {
          case 'text_delta':
            final t = d['text'] as String? ?? '';
            b['text'] = '${b['text'] ?? ''}$t';
            _text.write(t);
            return t;
          case 'input_json_delta':
            _json[i]?.write(d['partial_json'] ?? '');
          case 'thinking_delta':
            b['thinking'] = '${b['thinking'] ?? ''}${d['thinking'] ?? ''}';
          case 'signature_delta':
            b['signature'] = d['signature'];
          case 'citations_delta':
            b['citations'] = [...?(b['citations'] as List?), d['citation']];
        }
      case 'content_block_stop':
        final i = e['index']! as int;
        final raw = _json.remove(i)?.toString() ?? '';
        if (raw.isNotEmpty) {
          try {
            blocks[i]['input'] = jsonDecode(raw);
          } catch (_) {
            blocks[i]['input'] = <String, Object?>{};
          }
        }
      case 'message_delta':
        final stop = (e['delta'] as Map?)?['stop_reason'];
        if (stop is String) stopReason = stop;
      case 'error':
        throw ClaudeException(
          529,
          '${(e['error'] as Map?)?['type'] ?? 'errore'}',
        );
    }
    return null;
  }
}

class ClaudeException implements Exception {
  const ClaudeException(this.status, this.body);
  final int status;
  final String body;
  @override
  String toString() => switch (status) {
    401 => 'chiave Claude non valida o mancante',
    400 when body.contains('credit') => 'credito Anthropic esaurito',
    429 => 'troppe richieste a Claude, riprovo tra poco',
    _ => 'Claude ha risposto $status: '
        '${body.length > 200 ? body.substring(0, 200) : body}',
  };
}
