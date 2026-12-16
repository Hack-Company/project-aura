/// Live traffic: TomTom Routing with traffic (free plan, about 2,500
/// requests a day). The key is taken from the clipboard by "Attiva
/// traffico" in Settings › Collegamenti and kept encrypted; never in the
/// repository. Without a key Aura opens the route in Google Maps, which
/// shows the traffic, instead of guessing.
library;

import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;

import 'connections.dart';
import 'weather.dart';

class Traffic {
  Traffic({
    http.Client? client,
    Weather? places,
    Future<bool> Function(Uri)? open,
  }) : _http = client ?? http.Client(),
       _places = places ?? Weather(client: client),
       _open = open ?? _openInBrowser;

  final http.Client _http;
  final Weather _places;
  final Future<bool> Function(Uri) _open;
  static const name = 'traffico';

  /// Where the free key is made (MyTomTom, which replaced the old
  /// developer portal) and what a key looks like: 32 letters and digits.
  static const keyPage = 'https://my.tomtom.com/';
  static final keyPattern = RegExp(
    r'(?<![0-9A-Za-z])[0-9A-Za-z]{32}(?![0-9A-Za-z])',
  );

  static Future<bool> _openInBrowser(Uri u) async {
    try {
      if (Platform.isWindows) {
        await Process.start('rundll32', ['url.dll,FileProtocolHandler', '$u']);
      } else {
        await Process.start(Platform.isMacOS ? 'open' : 'xdg-open', ['$u']);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _key() async => (await Connections.read(name))?['key'];

  /// Checks the saved key with a short route (Milan centre to Linate).
  Future<String> test() async {
    final r = await _route((45.4642, 9.19), (45.4494, 9.2783));
    return r.startsWith('Errore') ? r : 'Collegato.';
  }

  /// Tries a key without saving it: true when TomTom accepts it.
  Future<bool> works(String key) async => !(await _route(
    (45.4642, 9.19),
    (45.4494, 9.2783),
    key: key,
  )).startsWith('Errore');

  /// Google Maps directions by car (it shows the live traffic).
  static Uri googleMaps(String from, String to) => Uri.https(
    'www.google.com',
    '/maps/dir/',
    {'api': '1', 'origin': from, 'destination': to, 'travelmode': 'driving'},
  );

  /// Waze navigation to a point, from where the user is now.
  static Uri waze((double, double) to) => Uri.https('waze.com', '/ul', {
    'll': '${to.$1},${to.$2}',
    'navigate': 'yes',
  });

  static String _point(String text, (double, double)? c) =>
      c == null ? text : '${c.$1},${c.$2}';

  Future<String> _route(
    (double, double) a,
    (double, double) b, {
    String? key,
  }) async {
    key ??= await _key();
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
        final from = '${i['da'] ?? 'casa'}', to = '${i['a'] ?? ''}';
        final a = await _places.coords(from), b = await _places.coords(to);
        if ((await _key() ?? '').isEmpty) {
          // No key: the route opens in Google Maps, which shows traffic.
          final ok = await _open(googleMaps(_point(from, a), _point(to, b)));
          return 'il traffico a voce non è ancora attivo (serve "Attiva '
              'traffico" in Impostazioni › Collegamenti)'
              '${ok ? '; intanto ho aperto il percorso in Google Maps' : ''}';
        }
        if (a == null) return 'non trovo "$from"';
        if (b == null) return 'non trovo "$to"';
        final r = await _route(a, b);
        return r.startsWith('Errore') ? 'non riesco: $r' : r;
      },
    ),
    FunctionTool(
      name: 'apri_percorso',
      description:
          'Apre il percorso in auto in Google Maps (con il traffico '
          'visibile) o avvia la navigazione in Waze verso la destinazione.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'da': {'type': 'string', 'description': 'partenza, default casa'},
          'a': {'type': 'string'},
          'app': {
            'type': 'string',
            'enum': ['google', 'waze'],
            'description': 'default google',
          },
        },
        'required': ['a'],
      },
      run: (i) async {
        final from = '${i['da'] ?? 'casa'}', to = '${i['a'] ?? ''}';
        if (to.trim().isEmpty) return 'manca la destinazione';
        final b = await _places.coords(to);
        if ('${i['app']}' == 'waze') {
          if (b == null) return 'non trovo "$to"';
          return await _open(waze(b))
              ? 'apro Waze verso $to'
              : 'non riesco ad aprire Waze';
        }
        final a = await _places.coords(from);
        return await _open(googleMaps(_point(from, a), _point(to, b)))
            ? 'apro il percorso in Google Maps'
            : 'non riesco ad aprire Google Maps';
      },
    ),
  ];
}
