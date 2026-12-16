/// Live traffic, ready for when the user adds a key: TomTom Routing with
/// traffic (free plan, about 2,500 requests a day). The key is typed in
/// Settings › Collegamenti and kept encrypted; never in the repository.
/// Without a key the tool says so plainly instead of guessing.
library;

import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;

import 'connections.dart';
import 'weather.dart';

class Traffic {
  Traffic({http.Client? client, Weather? places})
    : _http = client ?? http.Client(),
      _places = places ?? Weather(client: client);

  final http.Client _http;
  final Weather _places;
  static const name = 'traffico';

  Future<String?> _key() async => (await Connections.read(name))?['key'];

  /// Checks the key with a short route (Milan centre to Linate).
  Future<String> test() async {
    final r = await _route((45.4642, 9.19), (45.4494, 9.2783));
    return r.startsWith('Errore') ? r : 'Collegato.';
  }

  Future<String> _route((double, double) a, (double, double) b) async {
    final key = await _key();
    if (key == null || key.isEmpty) return 'Errore: nessuna chiave';
    try {
      final r = await _http
          .get(
            Uri.https(
              'api.tomtom.com',
              '/routing/1/calculateRoute/${a.$1},${a.$2}:${b.$1},${b.$2}/json',
              {'traffic': 'true', 'travelMode': 'car', 'key': key},
            ),
          )
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 403 || r.statusCode == 401) {
        return 'Errore: la chiave non è valida';
      }
      if (r.statusCode != 200) return 'Errore ${r.statusCode}';
      final routes = (jsonDecode(r.body) as Map)['routes'] as List;
      final sum = (routes.first as Map)['summary'] as Map;
      return spoken(
        travel: (sum['travelTimeInSeconds'] as num).toInt(),
        delay: (sum['trafficDelayInSeconds'] as num? ?? 0).toInt(),
        meters: (sum['lengthInMeters'] as num).toInt(),
      );
    } catch (e) {
      return 'Errore: $e';
    }
  }

  /// "25 minuti per 18 km, di cui 7 di coda."
  static String spoken({
    required int travel,
    required int delay,
    required int meters,
  }) {
    String time(int s) {
      final m = (s / 60).round();
      if (m < 60) return '$m minut${m == 1 ? 'o' : 'i'}';
      final h = m ~/ 60, r = m % 60;
      return '$h or${h == 1 ? 'a' : 'e'}${r == 0 ? '' : ' e $r'}';
    }

    final km = (meters / 1000).toStringAsFixed(meters < 10000 ? 1 : 0);
    final late = (delay / 60).round();
    return '${time(travel)} per $km km, '
        '${late < 2 ? 'traffico scorrevole' : 'di cui $late di coda'}.';
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'traffico',
      description:
          'Tempo di viaggio in auto con il traffico di adesso, da un posto '
          'a un altro ("casa" vale per la casa dell\'utente).',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'da': {'type': 'string', 'description': 'partenza, default casa'},
          'a': {'type': 'string'},
        },
        'required': ['a'],
      },
      run: (i) async {
        if ((await _key() ?? '').isEmpty) {
          return 'il traffico in tempo reale non è ancora attivo: serve una '
              'chiave gratuita TomTom in Impostazioni › Collegamenti';
        }
        final from = '${i['da'] ?? 'casa'}', to = '${i['a'] ?? ''}';
        final a = await _places.coords(from), b = await _places.coords(to);
        if (a == null) return 'non trovo "$from"';
        if (b == null) return 'non trovo "$to"';
        final r = await _route(a, b);
        return r.startsWith('Errore') ? 'non riesco: $r' : r;
      },
    ),
  ];
}
