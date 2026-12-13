/// Weather for the user's town: MET Norway forecasts (free, commercial use
/// allowed with attribution) and OpenStreetMap Nominatim to find the town
/// once. No key, no account.
library;

import 'dart:async';
import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;

import 'connections.dart';

class Weather {
  Weather({http.Client? client}) : _http = client ?? http.Client();

  final http.Client _http;

  /// Fires when the user's town changes, so the home widget updates now.
  static final townChanged = StreamController<void>.broadcast();

  static const name = 'meteo';
  static const _agent = {
    'User-Agent': 'AuraOS/0.9 github.com/Hack-Company/project-aura',
  };

  Future<Map<String, String>?> _find(String town) async {
    final r = await _http.get(
      Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': town,
        'format': 'json',
        'limit': '1',
        'accept-language': 'it',
      }),
      headers: _agent,
    );
    final hits = jsonDecode(r.body) as List;
    if (hits.isEmpty) return null;
    final h = hits.first as Map;
    return {
      'citta': '${h['display_name']}'.split(',').first,
      'lat': '${h['lat']}',
      'lon': '${h['lon']}',
    };
  }

  /// Finds [town] and saves it as the user's town.
  Future<String> setTown(String town) async {
    final place = await _find(town);
    if (place == null) return 'Non trovo "$town".';
    await Connections.write(name, place);
    townChanged.add(null);
    return 'Meteo per ${place['citta']}.';
  }

  static const _sky = {
    'clearsky': 'sereno',
    'fair': 'poco nuvoloso',
    'partlycloudy': 'parzialmente nuvoloso',
    'cloudy': 'nuvoloso',
    'fog': 'nebbia',
    'lightrainshowers': 'qualche rovescio',
    'rainshowers': 'rovesci',
    'heavyrainshowers': 'forti rovesci',
    'lightrain': 'pioggia leggera',
    'rain': 'pioggia',
    'heavyrain': 'pioggia forte',
    'lightsleet': 'nevischio',
    'sleet': 'nevischio',
    'heavysleet': 'nevischio forte',
    'lightsnow': 'neve leggera',
    'snow': 'neve',
    'heavysnow': 'neve forte',
    'lightsnowshowers': 'qualche fiocco',
    'snowshowers': 'nevicate',
  };

  static String sky(String code) {
    final base = code.split('_').first;
    if (base.contains('thunder')) return 'temporali';
    return _sky[base] ?? base;
  }

  /// "Milano: ora 6 gradi, sereno; oggi tra 2 e 9 gradi, più tardi
  /// pioggia leggera".
  Future<String> forecast({String? town}) async {
    final asked = town?.trim() ?? '';
    final c = asked.isEmpty ? await Connections.read(name) : await _find(asked);
    if (c == null) {
      return asked.isEmpty
          ? 'non so in che città sei: sceglila toccando il widget Meteo o in Impostazioni › Collegamenti'
          : 'non trovo "$asked"';
    }
    final r = await _http.get(
      Uri.https('api.met.no', '/weatherapi/locationforecast/2.0/compact', {
        'lat': double.parse(c['lat']!).toStringAsFixed(3),
        'lon': double.parse(c['lon']!).toStringAsFixed(3),
      }),
      headers: _agent,
    );
    if (r.statusCode != 200) {
      return 'meteo non disponibile ora (servizio meteo: errore ${r.statusCode})';
    }
    return summarize(c['citta']!, jsonDecode(r.body) as Map);
  }

  static String summarize(String town, Map json, {DateTime? now}) {
    final series = (json['properties'] as Map)['timeseries'] as List;
    final t0 = now ?? DateTime.now();
    final endOfDay = DateTime(t0.year, t0.month, t0.day, 23, 59);
    final temps = <double>[];
    String? first, later;
    for (final s in series.cast<Map>()) {
      final at = DateTime.parse('${s['time']}').toLocal();
      if (at.isAfter(endOfDay)) break;
      final data = s['data'] as Map;
      temps.add(
        // Whole degrees come as JSON integers ("2", not "2.0").
        (((data['instant'] as Map)['details'] as Map)['air_temperature'] as num)
            .toDouble(),
      );
      final code =
          ((data['next_1_hours'] ?? data['next_6_hours'])
                  as Map?)?['summary']?['symbol_code']
              as String?;
      if (code == null) continue;
      first ??= sky(code);
      final s2 = sky(code);
      if (s2 != first && later == null) later = s2;
    }
    if (temps.isEmpty) return '$town: previsioni non disponibili';
    final min = temps.reduce((a, b) => a < b ? a : b).round();
    final max = temps.reduce((a, b) => a > b ? a : b).round();
    return '$town: ora ${temps.first.round()} gradi, ${first ?? ''}; '
        'oggi tra $min e $max gradi'
        '${later == null ? '' : ', più tardi $later'} (dati MET Norway)';
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'meteo',
      description:
          'Meteo di oggi nella città dell\'utente, o in un\'altra città '
          'se indicata.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'citta': {'type': 'string'},
        },
      },
      run: (i) async {
        try {
          return await forecast(town: i['citta'] as String?);
        } catch (e) {
          return 'meteo non disponibile ora';
        }
      },
    ),
  ];
}
