/// What the PC's players are playing (Windows media sessions: Spotify,
/// browsers, Media Player, VLC...), their controls, and the loudness of the
/// sound in bands for the visualizer. Native side: windows/runner/
/// media_bridge.cpp, channel "aura/media". Elsewhere it reports nothing.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One player's session.
class MediaSession {
  const MediaSession({
    required this.app,
    required this.title,
    this.artist = '',
    this.album = '',
    this.status = 'stopped',
    this.position = 0,
    this.duration = 0,
    this.updated,
    this.current = false,
    this.artKey = '',
  });

  /// Windows' id of the app ("Spotify.exe", "MSEdge"...).
  final String app;
  final String title, artist, album;

  /// playing, paused or stopped.
  final String status;

  /// Seconds, as of [updated].
  final double position, duration;
  final DateTime? updated;

  /// The one Windows' media keys drive.
  final bool current;
  final String artKey;

  bool get playing => status == 'playing';

  /// The player's name for people.
  String get player => playerName(app);

  /// Where the track is now: the last reading moved on while it plays.
  double positionNow([DateTime? now]) {
    final at = updated;
    if (!playing || at == null) return position;
    final moved = (now ?? DateTime.now()).difference(at).inMilliseconds / 1000;
    final p = position + (moved > 0 ? moved : 0);
    return duration > 0 && p > duration ? duration : p;
  }

  static MediaSession fromMap(Map<Object?, Object?> m) {
    final updated = (m['updated'] as num?)?.toInt() ?? 0;
    return MediaSession(
      app: '${m['app'] ?? ''}',
      title: '${m['title'] ?? ''}',
      artist: '${m['artist'] ?? ''}',
      album: '${m['album'] ?? ''}',
      status: '${m['status'] ?? 'stopped'}',
      position: (m['position'] as num?)?.toDouble() ?? 0,
      duration: (m['duration'] as num?)?.toDouble() ?? 0,
      updated: updated > 0
          ? DateTime.fromMillisecondsSinceEpoch(updated)
          : null,
      current: m['current'] == true,
      artKey: '${m['artKey'] ?? ''}',
    );
  }

  /// "Spotify.exe" → Spotify, "MSEdge" → Edge...
  static String playerName(String app) {
    final a = app.toLowerCase();
    const known = {
      'spotify': 'Spotify',
      'chrome': 'Chrome',
      'msedge': 'Edge',
      'firefox': 'Firefox',
      'opera': 'Opera',
      'brave': 'Brave',
      'vlc': 'VLC',
      'zunemusic': 'Lettore multimediale',
      'zunevideo': 'Film e TV',
      'mediaplayer': 'Lettore multimediale',
      'potplayer': 'PotPlayer',
      'foobar': 'foobar2000',
      'aimp': 'AIMP',
      'itunes': 'iTunes',
      'applemusic': 'Apple Music',
      'amazonmusic': 'Amazon Music',
      'deezer': 'Deezer',
      'tidal': 'TIDAL',
      'youtube': 'YouTube Music',
    };
    for (final e in known.entries) {
      if (a.contains(e.key)) return e.value;
    }
    final base = app.split(RegExp(r'[\\/!]')).last.replaceAll('.exe', '');
    return base.isEmpty ? 'Lettore' : base;
  }
}

class MediaBridge {
  MediaBridge({MethodChannel? channel})
    : _ch = channel ?? const MethodChannel('aura/media');

  final MethodChannel _ch;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// Every player with a session, the one in front first.
  Future<List<MediaSession>> sessions() async {
    if (!supported) return const [];
    try {
      final raw = await _ch.invokeMethod<List<Object?>>('state') ?? const [];
      final out = [
        for (final m in raw)
          if (m is Map) MediaSession.fromMap(m),
      ];
      // Playing before paused, then Windows' current one.
      int rank(MediaSession s) => (s.playing ? 0 : 2) + (s.current ? 0 : 1);
      out.sort((a, b) => rank(a).compareTo(rank(b)));
      return out;
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  final _art = <String, Uint8List?>{};

  /// The cover of what [s] plays, if the player gives one.
  Future<Uint8List?> art(MediaSession s) async {
    if (!supported || s.artKey.isEmpty) return null;
    if (_art.containsKey(s.artKey)) return _art[s.artKey];
    try {
      final b = await _ch.invokeMethod<Uint8List>('art', {'key': s.artKey});
      // Asked again later when the player had not sent it yet.
      if (b != null) {
        if (_art.length > 30) _art.clear();
        _art[s.artKey] = b;
      }
      return b;
    } catch (_) {
      return null;
    }
  }

  /// toggle, play, pause, next, previous, or seek:SECONDS.
  Future<void> control(String app, String action) async {
    if (!supported) return;
    try {
      await _ch.invokeMethod('control', {'app': app, 'action': action});
    } catch (_) {}
  }

  /// Loudness in 48 bands, low to high, 0..1. Asking keeps the capture on;
  /// it stops by itself a few seconds after the last ask.
  Future<Float32List?> levels() async {
    if (!supported) return null;
    try {
      return await _ch.invokeMethod<Float32List>('levels');
    } catch (_) {
      return null;
    }
  }

  /// What the PC played since the last call, as 16 kHz mono (live
  /// subtitles). Keep calling at least every 3 s, or it stops.
  Future<Float32List?> pcm() async {
    if (!supported) return null;
    try {
      return await _ch.invokeMethod<Float32List>('pcm');
    } catch (_) {
      return null;
    }
  }

  Future<void> stopPcm() async {
    if (!supported) return;
    try {
      await _ch.invokeMethod('stopPcm');
    } catch (_) {}
  }

  Future<void> stopLevels() async {
    if (!supported) return;
    try {
      await _ch.invokeMethod('stopLevels');
    } catch (_) {}
  }

  /// The players installed on this PC that Aura can open (Spotify,
  /// Media Player...), for the "open a player" buttons.
  static Future<List<(String, String)>> installedPlayers() async {
    if (!supported) return const [];
    final out = <(String, String)>[];
    final appData = Platform.environment['APPDATA'] ?? '';
    final local = Platform.environment['LOCALAPPDATA'] ?? '';
    if (File('$appData\\Spotify\\Spotify.exe').existsSync() ||
        Directory('$local\\Microsoft\\WindowsApps').existsSync() &&
            File('$local\\Microsoft\\WindowsApps\\Spotify.exe').existsSync()) {
      out.add(('Spotify', 'spotify:'));
    }
    out.add(('Lettore multimediale', 'mswindowsmusic:'));
    return out;
  }
}
