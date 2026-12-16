/// Weather for the user's town: MET Norway forecasts (free, commercial use
/// allowed with attribution) and OpenStreetMap Nominatim to find the town
/// once. No key, no account.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

  /// Coordinates of a place for reminders tied to it: "casa" is the
  /// user's own town (or the address saved as home), anything else is
  /// looked up on OpenStreetMap.
  Future<(double, double)?> coords(String place) async {
    final p = place.trim().toLowerCase();
    Map<String, String>? c;
    if (RegExp(r'^(a |in )?casa( mia)?$').hasMatch(p)) {
      c = await Connections.read('casa') ?? await Connections.read(name);
    } else {
      c = await _find(place);
    }
    final lat = double.tryParse(c?['lat'] ?? ''),
        lon = double.tryParse(c?['lon'] ?? '');
    return lat == null || lon == null ? null : (lat, lon);
  }

  /// Finds [town] and saves it as the user's town.
  Future<String> setTown(String town) async {
    final place = await _find(town);
    if (place == null) return 'Non trovo "$town".';
    await Connections.write(name, place);
    townChanged.add(null);
    return 'Meteo per ${place['citta']}.';
  }

  /// The town where the PC is, from Windows' location service (only if
  /// the user allows it in Windows), saved for the weather. Null when not
  /// known; never asks anything.
  Future<String?> townFromPc() async {
    if (!Platform.isWindows) return null;
    const script =
        r"Add-Type -AssemblyName System.Device; "
        r"$w = New-Object System.Device.Location.GeoCoordinateWatcher; "
        r"$w.Start(); $i = 0; "
        r"while (($w.Status -ne 'Ready') -and ($w.Permission -ne 'Denied') "
        r"-and $i -lt 50) { Start-Sleep -Milliseconds 200; $i++ }; "
        r"$c = $w.Position.Location; "
        r"if (-not $c.IsUnknown) { $ci = [cultureinfo]::InvariantCulture; "
        r"$c.Latitude.ToString($ci) + ',' + $c.Longitude.ToString($ci) }";
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      script,
    ]).timeout(const Duration(seconds: 30));
    final parts = '${r.stdout}'.trim().split(',');
    if (parts.length != 2) return null;
    final lat = double.tryParse(parts[0]), lon = double.tryParse(parts[1]);
    if (lat == null || lon == null) return null;
    final g = await _http.get(
      Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': '$lat',
        'lon': '$lon',
        'format': 'json',
        'zoom': '10',
        'accept-language': 'it',
      }),
      headers: _agent,
    );
    final a = ((jsonDecode(g.body) as Map)['address'] as Map?) ?? const {};
    final town = '${a['city'] ?? a['town'] ?? a['village'] ?? ''}'.trim();
    if (town.isEmpty) return null;
    await Connections.write(name, {
      'citta': town,
      'lat': '$lat',
      'lon': '$lon',
    });
    townChanged.add(null);
    return town;
  }

  /// Minutes by car from the user's town to [place] (OpenStreetMap: the
  /// place found with Nominatim, the route with OSRM). Null when unknown.
  Future<int?> travelMinutes(String place) async {
    final home = await Connections.read(name);
    if (home == null) return null;
    final to = await _find(place);
    if (to == null) return null;
    final r = await _http
        .get(
          Uri.https(
            'router.project-osrm.org',
            '/route/v1/driving/'
                '${home['lon']},${home['lat']};${to['lon']},${to['lat']}',
            {'overview': 'false'},
          ),
          headers: _agent,
        )
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return null;
    final routes = (jsonDecode(r.body) as Map)['routes'] as List?;
    if (routes == null || routes.isEmpty) return null;
    final secs = ((routes.first as Map)['duration'] as num).toDouble();
    return (secs / 60).ceil();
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
    final lat = double.parse(c['lat']!).toStringAsFixed(3);
    final lon = double.parse(c['lon']!).toStringAsFixed(3);
    Object? why;
    try {
      final r = await _http
          .get(
            Uri.https(
              'api.met.no',
              '/weatherapi/locationforecast/2.0/compact',
              {'lat': lat, 'lon': lon},
            ),
            headers: _agent,
          )
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) {
        return summarize(c['citta']!, jsonDecode(r.body) as Map);
      }
      why = 'MET Norway: errore ${r.statusCode}';
    } catch (e) {
      why = e;
    }
    // Second free service, so one outage does not leave the widget empty.
    try {
      final r = await _http
          .get(
            Uri.https('api.open-meteo.com', '/v1/forecast', {
              'latitude': lat,
              'longitude': lon,
              'current': 'temperature_2m,weather_code',
              'hourly': 'temperature_2m,weather_code',
              'forecast_days': '1',
              'timezone': 'auto',
            }),
            headers: _agent,
          )
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) {
        return summarizeOpenMeteo(c['citta']!, jsonDecode(r.body) as Map);
      }
      why = '$why; Open-Meteo: errore ${r.statusCode}';
    } catch (e) {
      why = '$why; $e';
    }
    return 'meteo non disponibile ora ($why)';
  }

  /// "Fuori piove: prendi l'ombrello." when today's forecast has rain,
  /// snow or storms; null otherwise (nothing that changes plans).
  Future<String?> planNote() async {
    final f = await forecast();
    final m = RegExp(
      r'pioggia forte|pioggia|pioviggine|rovesci|neve|temporali',
    ).firstMatch(f);
    if (m == null) return null;
    final what = m.group(0)!;
    return what == 'neve'
        ? 'Occhio: è prevista neve, calcola più tempo per il tragitto.'
        : 'Occhio: è prevista $what, prendi l\'ombrello.';
  }

  /// WMO weather codes, as Open-Meteo sends them.
  static String wmo(int code) => switch (code) {
    0 => 'sereno',
    1 || 2 => 'poco nuvoloso',
    3 => 'nuvoloso',
    45 || 48 => 'nebbia',
    51 || 53 || 55 || 56 || 57 => 'pioviggine',
    61 || 66 || 80 => 'pioggia leggera',
    63 || 81 => 'pioggia',
    65 || 67 || 82 => 'pioggia forte',
    71 || 77 || 85 => 'neve leggera',
    73 || 75 || 86 => 'neve',
    95 || 96 || 99 => 'temporali',
    _ => 'variabile',
  };

  static String summarizeOpenMeteo(String town, Map json) {
    final cur = json['current'] as Map?;
    final hourly = json['hourly'] as Map?;
    final temps = [
      for (final t in (hourly?['temperature_2m'] as List? ?? const []))
        if (t != null) (t as num).toDouble(),
    ];
    final now = (cur?['temperature_2m'] as num?)?.toDouble();
    if (now == null && temps.isEmpty) {
      return '$town: previsioni non disponibili';
    }
    final first = wmo((cur?['weather_code'] as num?)?.toInt() ?? -1);
    String? later;
    final codes = hourly?['weather_code'] as List? ?? const [];
    final times = hourly?['time'] as List? ?? const [];
    final hourNow = DateTime.now().hour;
    for (var i = 0; i < codes.length && i < times.length; i++) {
      final at = DateTime.tryParse('${times[i]}');
      if (at == null || at.hour <= hourNow || codes[i] == null) continue;
      final s = wmo((codes[i] as num).toInt());
      if (s != first) {
        later = s;
        break;
      }
    }
    final all = [?now, ...temps];
    final min = all.reduce((a, b) => a < b ? a : b).round();
    final max = all.reduce((a, b) => a > b ? a : b).round();
    return '$town: ora ${(now ?? temps.first).round()} gradi, $first; '
        'oggi tra $min e $max gradi'
        '${later == null ? '' : ', più tardi $later'} (dati Open-Meteo)';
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
