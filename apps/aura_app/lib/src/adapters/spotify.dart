/// The user's Spotify account (Web API, authorization with PKCE: no
/// secret, the tokens stay encrypted on the PC). Spotify asks every app for
/// its own Client ID: the user makes one free on the developer dashboard
/// and Aura picks it up from the clipboard. Needs Spotify Premium for the
/// controls (Spotify's rule). Without it, Spotify on the PC still plays
/// and is driven through Windows like every other player.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

import 'connections.dart';

/// What Spotify is playing, on which device.
class SpotifyPlayback {
  const SpotifyPlayback({
    required this.title,
    required this.artist,
    required this.playing,
    this.album = '',
    this.image,
    this.progress = 0,
    this.duration = 0,
    this.device,
    this.volume,
    this.shuffle = false,
  });
  final String title, artist, album;
  final String? image, device;
  final bool playing, shuffle;

  /// Seconds.
  final double progress, duration;
  final int? volume;

  static SpotifyPlayback? fromJson(Map<String, Object?> j) {
    final item = j['item'] as Map?;
    if (item == null) return null;
    final images = ((item['album'] as Map?)?['images'] as List?) ?? const [];
    return SpotifyPlayback(
      title: '${item['name'] ?? ''}',
      artist: [
        for (final a in (item['artists'] as List?) ?? const [])
          '${(a as Map)['name']}',
      ].join(', '),
      album: '${(item['album'] as Map?)?['name'] ?? ''}',
      image: images.isEmpty ? null : '${(images.first as Map)['url']}',
      playing: j['is_playing'] == true,
      progress: ((j['progress_ms'] as num?) ?? 0) / 1000,
      duration: ((item['duration_ms'] as num?) ?? 0) / 1000,
      device: (j['device'] as Map?)?['name'] as String?,
      volume: ((j['device'] as Map?)?['volume_percent'] as num?)?.toInt(),
      shuffle: j['shuffle_state'] == true,
    );
  }
}

/// A playlist or other thing to play.
typedef SpotifyItem = ({String name, String uri, String? image, String sub});

class Spotify {
  Spotify({http.Client? client, Future<bool> Function(Uri)? open})
    : _http = client ?? http.Client(),
      _open = open ?? _browser;

  final http.Client _http;
  final Future<bool> Function(Uri) _open;

  static const name = 'spotify';

  /// Where the user makes the free Client ID.
  static const dashboard = 'https://developer.spotify.com/dashboard/create';

  /// The address to give Spotify when making the app.
  static const port = 43819;
  static const redirect = 'http://127.0.0.1:$port/callback';

  /// A Client ID: 32 hex characters.
  static final clientIdPattern = RegExp(
    r'(?<![0-9a-fA-F])[0-9a-f]{32}(?![0-9a-fA-F])',
  );

  static const scopes = [
    'user-read-playback-state',
    'user-modify-playback-state',
    'user-read-currently-playing',
    'playlist-read-private',
    'user-library-read',
  ];

  static Future<bool> _browser(Uri u) async {
    if (!Platform.isWindows) return false;
    await Process.start('rundll32', ['url.dll,FileProtocolHandler', '$u']);
    return true;
  }

  Future<bool> get linked async =>
      (await Connections.read(name))?['refresh']?.isNotEmpty ?? false;

  Future<String?> get clientId async =>
      (await Connections.read(name))?['client'];

  Future<void> unlink() async {
    final c = await clientId;
    // The Client ID stays: linking again is one click.
    await Connections.write(name, c == null ? null : {'client': c});
  }

  static String _random(int n) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static Future<String> challenge(String verifier) async {
    final h = await Sha256().hash(utf8.encode(verifier));
    return base64Url.encode(h.bytes).replaceAll('=', '');
  }

  /// Opens Spotify's sign-in in the browser and waits for the answer on
  /// this PC. Returns null when linked, else what went wrong.
  Future<String?> link(String client) async {
    final verifier = _random(64);
    final state = _random(16);
    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    } on SocketException {
      return 'la porta $port è occupata: chiudi l\'altra finestra di '
          'collegamento e riprova';
    }
    try {
      final auth = Uri.https('accounts.spotify.com', '/authorize', {
        'client_id': client,
        'response_type': 'code',
        'redirect_uri': redirect,
        'code_challenge_method': 'S256',
        'code_challenge': await challenge(verifier),
        'scope': scopes.join(' '),
        'state': state,
      });
      await _open(auth);
      await for (final req in server.timeout(const Duration(minutes: 5))) {
        if (req.uri.path != '/callback') {
          req.response.statusCode = 404;
          await req.response.close();
          continue;
        }
        final q = req.uri.queryParameters;
        final ok = q['state'] == state && q['code'] != null;
        req.response.headers.contentType = ContentType.html;
        req.response.write(
          '<!doctype html><meta charset="utf-8"><body style="font-family:'
          'sans-serif;background:#120a1e;color:#eee;text-align:center;'
          'padding-top:20vh"><h2>${ok ? 'Spotify è collegato ad Aura' : 'Collegamento non riuscito'}</h2>'
          '<p>Puoi chiudere questa pagina.</p></body>',
        );
        await req.response.close();
        if (!ok) {
          return q['error'] == 'access_denied'
              ? 'accesso negato su Spotify'
              : 'risposta di Spotify non valida';
        }
        final r = await _http.post(
          Uri.https('accounts.spotify.com', '/api/token'),
          body: {
            'grant_type': 'authorization_code',
            'code': q['code']!,
            'redirect_uri': redirect,
            'client_id': client,
            'code_verifier': verifier,
          },
        );
        if (r.statusCode != 200) {
          return 'Spotify non ha dato l\'accesso (${r.statusCode}): '
              'controlla che nell\'app ci sia l\'indirizzo $redirect';
        }
        await _save(client, jsonDecode(r.body) as Map);
        return null;
      }
      return 'nessuna risposta da Spotify';
    } on TimeoutException {
      return 'tempo scaduto: nessun accesso su Spotify in 5 minuti';
    } finally {
      await server.close(force: true);
    }
  }

  Future<void> _save(String client, Map tokens) async {
    final old = await Connections.read(name) ?? const {};
    final secs = (tokens['expires_in'] as num?)?.toInt() ?? 3600;
    await Connections.write(name, {
      ...old,
      'client': client,
      'access': '${tokens['access_token']}',
      'refresh': '${tokens['refresh_token'] ?? old['refresh'] ?? ''}',
      'until': DateTime.now()
          .add(Duration(seconds: secs - 60))
          .toIso8601String(),
    });
  }

  Future<String?> _token() async {
    final c = await Connections.read(name);
    if (c == null || (c['refresh'] ?? '').isEmpty) return null;
    final until = DateTime.tryParse(c['until'] ?? '');
    if (until != null && until.isAfter(DateTime.now())) return c['access'];
    final r = await _http.post(
      Uri.https('accounts.spotify.com', '/api/token'),
      body: {
        'grant_type': 'refresh_token',
        'refresh_token': c['refresh']!,
        'client_id': c['client'] ?? '',
      },
    );
    if (r.statusCode != 200) return null;
    await _save(c['client'] ?? '', jsonDecode(r.body) as Map);
    return (await Connections.read(name))?['access'];
  }

  Future<http.Response?> _call(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final t = await _token();
    if (t == null) return null;
    final req = http.Request(method, Uri.https('api.spotify.com', path, query))
      ..headers['Authorization'] = 'Bearer $t';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final s = await _http.send(req).timeout(const Duration(seconds: 12));
    return http.Response.fromStream(s);
  }

  Future<SpotifyPlayback?> playback() async {
    final r = await _call('GET', '/v1/me/player');
    if (r == null || r.statusCode != 200 || r.body.isEmpty) return null;
    return SpotifyPlayback.fromJson(
      (jsonDecode(r.body) as Map).cast<String, Object?>(),
    );
  }

  /// play, pause, next, previous. Null when done, else the reason.
  Future<String?> control(String action) async {
    final r = switch (action) {
      'play' => await _call('PUT', '/v1/me/player/play'),
      'pause' => await _call('PUT', '/v1/me/player/pause'),
      'next' => await _call('POST', '/v1/me/player/next'),
      'previous' => await _call('POST', '/v1/me/player/previous'),
      _ => null,
    };
    return _why(r);
  }

  Future<String?> seek(double seconds) async => _why(
    await _call(
      'PUT',
      '/v1/me/player/seek',
      query: {'position_ms': '${(seconds * 1000).round()}'},
    ),
  );

  Future<String?> volume(int percent) async => _why(
    await _call(
      'PUT',
      '/v1/me/player/volume',
      query: {'volume_percent': '${percent.clamp(0, 100)}'},
    ),
  );

  /// Plays a playlist, album or track [uri] on the active device (or on
  /// [device]).
  Future<String?> play(String uri, {String? device}) async => _why(
    await _call(
      'PUT',
      '/v1/me/player/play',
      query: device == null ? null : {'device_id': device},
      body: uri.startsWith('spotify:track:')
          ? {
              'uris': [uri],
            }
          : {'context_uri': uri},
    ),
  );

  static String? _why(http.Response? r) {
    if (r == null) return 'Spotify non è collegato';
    if (r.statusCode < 300) return null;
    if (r.statusCode == 404) {
      return 'nessun dispositivo Spotify attivo: apri Spotify su un '
          'dispositivo e riprova';
    }
    if (r.statusCode == 403) {
      return 'Spotify permette i comandi solo con Premium';
    }
    return 'Spotify ha risposto ${r.statusCode}';
  }

  Future<List<SpotifyItem>> playlists() async {
    final r = await _call('GET', '/v1/me/playlists', query: {'limit': '30'});
    if (r == null || r.statusCode != 200) return const [];
    return [
      for (final p in ((jsonDecode(r.body) as Map)['items'] as List?) ?? [])
        if (p is Map)
          (
            name: '${p['name']}',
            uri: '${p['uri']}',
            image:
                ((p['images'] as List?)?.firstOrNull as Map?)?['url']
                    as String?,
            sub: 'playlist',
          ),
    ];
  }

  Future<List<SpotifyItem>> search(String q) async {
    if (q.trim().isEmpty) return const [];
    final r = await _call(
      'GET',
      '/v1/search',
      query: {'q': q, 'type': 'track,playlist,album', 'limit': '8'},
    );
    if (r == null || r.statusCode != 200) return const [];
    final j = jsonDecode(r.body) as Map;
    String? img(Map m) {
      final list =
          (m['images'] as List?) ??
          ((m['album'] as Map?)?['images'] as List?) ??
          const [];
      return (list.firstOrNull as Map?)?['url'] as String?;
    }

    return [
      for (final (type, label) in const [
        ('tracks', 'brano'),
        ('albums', 'album'),
        ('playlists', 'playlist'),
      ])
        for (final m in ((j[type] as Map?)?['items'] as List?) ?? const [])
          if (m is Map)
            (
              name: [
                '${m['name']}',
                if (m['artists'] case final List a when a.isNotEmpty)
                  '${(a.first as Map)['name']}',
              ].join(' · '),
              uri: '${m['uri']}',
              image: img(m),
              sub: label,
            ),
    ];
  }
}
