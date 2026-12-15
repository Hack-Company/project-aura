/// Smart home through the user's own Home Assistant (REST API with a
/// long-lived token): lights, plugs, covers, climate and scenes by name.
library;

import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;

import 'connections.dart';

class HomeAssistant {
  HomeAssistant({http.Client? client}) : _http = client ?? http.Client();

  final http.Client _http;

  static const name = 'home_assistant';

  Future<(Uri, String)?> _config() async {
    final c = await Connections.read(name);
    final url = c?['url']?.trim() ?? '';
    final token = c?['token']?.trim() ?? '';
    if (url.isEmpty || token.isEmpty) return null;
    final base = Uri.tryParse(url.contains('://') ? url : 'http://$url');
    return base == null ? null : (base, token);
  }

  Future<http.Response> _call(
    Uri base,
    String token,
    String path, {
    Map<String, Object?>? body,
  }) {
    final uri = base.replace(
      path: '${base.path.replaceAll(RegExp(r'/$'), '')}$path',
    );
    final headers = {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    };
    final req = body == null
        ? _http.get(uri, headers: headers)
        : _http.post(uri, headers: headers, body: jsonEncode(body));
    return req.timeout(const Duration(seconds: 10));
  }

  /// "Connesso a Casa (12 dispositivi)" or why not.
  Future<String> test() async {
    final c = await _config();
    if (c == null) return 'Manca indirizzo o token.';
    try {
      final r = await _call(c.$1, c.$2, '/api/states');
      if (r.statusCode == 401) return 'Token non valido.';
      if (r.statusCode != 200) return 'Errore ${r.statusCode}.';
      final n = (jsonDecode(r.body) as List)
          .where((e) => _controllable.contains(_domain(e)))
          .length;
      return 'Collegata: $n dispositivi.';
    } catch (e) {
      return 'Non raggiungibile: ${'$e'.split('\n').first}';
    }
  }

  static const _controllable = {
    'light',
    'switch',
    'fan',
    'cover',
    'climate',
    'scene',
    'script',
    'media_player',
    'lock',
  };

  static String _domain(Object? e) =>
      '${(e as Map)['entity_id']}'.split('.').first;

  /// The entity whose friendly name best matches [query].
  static Map<String, Object?>? best(List<Object?> states, String query) {
    final want = query.toLowerCase().trim();
    Map<String, Object?>? best;
    var bestScore = 0;
    for (final e in states.cast<Map<String, Object?>>()) {
      if (!_controllable.contains(_domain(e))) continue;
      final attrs = (e['attributes'] as Map?) ?? const {};
      final label = '${attrs['friendly_name'] ?? e['entity_id']}'.toLowerCase();
      final words = want.split(RegExp(r'\s+'));
      final score = label == want
          ? 1000
          : label.contains(want)
          ? 500 - label.length
          : words.where(label.contains).length * 100 - label.length;
      if (score > bestScore) {
        bestScore = score;
        best = e;
      }
    }
    return best;
  }

  Future<String> control(String device, String action, {num? value}) async {
    final c = await _config();
    if (c == null) {
      return 'Home Assistant non è collegato (Impostazioni › Collegamenti)';
    }
    final states = await _call(c.$1, c.$2, '/api/states');
    if (states.statusCode != 200) return 'Home Assistant non risponde';
    final e = best(jsonDecode(states.body) as List, device);
    if (e == null) return 'non trovo "$device" in casa';
    final id = '${e['entity_id']}';
    final domain = id.split('.').first;
    final label = '${(e['attributes'] as Map?)?['friendly_name'] ?? id}';
    if (action == 'stato') {
      final attrs = (e['attributes'] as Map?) ?? const {};
      final extra = [
        if (attrs['current_temperature'] != null)
          '${attrs['current_temperature']} gradi',
        if (attrs['brightness'] != null)
          'luminosità ${(attrs['brightness'] as num) * 100 ~/ 255}%',
      ];
      return '$label: ${e['state']}${extra.isEmpty ? '' : ', ${extra.join(', ')}'}';
    }
    final (service, data) = switch ((domain, action)) {
      ('scene' || 'script', _) => ('turn_on', <String, Object?>{}),
      ('cover', 'accendi' || 'apri') => ('open_cover', <String, Object?>{}),
      ('cover', 'spegni' || 'chiudi') => ('close_cover', <String, Object?>{}),
      ('lock', 'apri') => ('unlock', <String, Object?>{}),
      ('lock', _) => ('lock', <String, Object?>{}),
      ('climate', 'imposta') => (
        'set_temperature',
        <String, Object?>{'temperature': value},
      ),
      ('light', 'imposta') => (
        'turn_on',
        <String, Object?>{'brightness_pct': value},
      ),
      (_, 'accendi' || 'apri') => ('turn_on', <String, Object?>{}),
      (_, 'spegni' || 'chiudi') => ('turn_off', <String, Object?>{}),
      _ => ('toggle', <String, Object?>{}),
    };
    final r = await _call(
      c.$1,
      c.$2,
      '/api/services/$domain/$service',
      body: {'entity_id': id, ...data},
    );
    return r.statusCode == 200
        ? 'fatto: $label'
        : 'Home Assistant ha rifiutato (${r.statusCode})';
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'casa',
      description:
          'Domotica (Home Assistant, anche i dispositivi Alexa e Google Home '
          'aggiunti lì): accende, spegne, apre, chiude, '
          'regola o legge lo stato di luci, prese, tapparelle, termostati, '
          'scene della casa, dal nome del dispositivo.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'dispositivo': {
            'type': 'string',
            'description': 'nome, es. "luce studio"',
          },
          'azione': {
            'type': 'string',
            'enum': [
              'accendi',
              'spegni',
              'apri',
              'chiudi',
              'commuta',
              'imposta',
              'stato',
            ],
          },
          'valore': {
            'type': 'number',
            'description': 'per imposta: luminosità % o temperatura',
          },
        },
        'required': ['dispositivo', 'azione'],
      },
      run: (i) async {
        try {
          return await control(
            '${i['dispositivo'] ?? ''}',
            '${i['azione'] ?? 'commuta'}',
            value: num.tryParse('${i['valore']}'),
          );
        } catch (e) {
          return 'Home Assistant non raggiungibile';
        }
      },
    ),
  ];
}
