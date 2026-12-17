
import 'package:aura_app/src/adapters/connections.dart';
import 'package:aura_app/src/adapters/media_bridge.dart';
import 'package:aura_app/src/adapters/spotify.dart';
import 'package:aura_app/src/prism/look_palette.dart';
import 'package:aura_app/src/prism/player_panel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _p = LookPalette(
  Color(0xFF5EE7FF),
  Color(0xFFB57CFF),
  Color(0x22FFFFFF),
  Color(0x44FFFFFF),
);

void main() {
  test('media session: from the bridge, player names, live position', () {
    final s = MediaSession.fromMap({
      'app': 'Spotify.exe',
      'title': 'Brano',
      'artist': 'Artista',
      'status': 'playing',
      'position': 10.0,
      'duration': 200.0,
      'updated': DateTime(2026, 12, 17, 1).millisecondsSinceEpoch,
      'current': true,
      'artKey': 'k',
    });
    expect(s.player, 'Spotify');
    expect(s.playing, isTrue);
    expect(s.positionNow(DateTime(2026, 12, 17, 1, 0, 5)), 15);
    expect(MediaSession.playerName('MSEdge'), 'Edge');
    expect(
      MediaSession.playerName('Microsoft.ZuneMusic_8wekyb3d8bbwe!Microsoft'),
      'Lettore multimediale',
    );
  });

  test('spotify: PKCE challenge (RFC 7636), client id, playback', () async {
    expect(
      await Spotify.challenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
      'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
    );
    expect(
      Spotify.clientIdPattern
          .firstMatch('id: 0123456789abcdef0123456789abcdef ok')
          ?.group(0),
      '0123456789abcdef0123456789abcdef',
    );
    final p = SpotifyPlayback.fromJson({
      'is_playing': true,
      'progress_ms': 30000,
      'device': {'name': 'Telefono', 'volume_percent': 40},
      'item': {
        'name': 'Brano',
        'duration_ms': 180000,
        'artists': [
          {'name': 'A'},
          {'name': 'B'},
        ],
        'album': {
          'name': 'Album',
          'images': [
            {'url': 'https://i.scdn.co/x.jpg'},
          ],
        },
      },
    })!;
    expect(
      (p.title, p.artist, p.device, p.progress),
      ('Brano', 'A, B', 'Telefono', 30.0),
    );
  });

  testWidgets('player panel: what plays, play/pause to that player', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    Connections.override = {};
    final calls = <MethodCall>[];
    const ch = MethodChannel('aura/media-test');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, (
      c,
    ) async {
      calls.add(c);
      return switch (c.method) {
        'state' => [
          {
            'app': 'Spotify.exe',
            'title': 'Brano bello',
            'artist': 'Artista',
            'status': 'playing',
            'position': 20.0,
            'duration': 180.0,
            'current': true,
            'artKey': '',
          },
        ],
        'levels' => Float32List.fromList(List.filled(48, 0.5)),
        _ => null,
      };
    });
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1000,
            height: 680,
            child: PlayerPanel(
              media: MediaBridge(channel: ch),
              spotify: Spotify(),
              palette: _p,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Brano bello'), findsOneWidget);
    expect(find.text('Artista'), findsOneWidget);
    expect(find.byKey(const Key('visualizer')), findsOneWidget);
    // Every look draws without errors.
    for (final s in ['wave', 'sphere', 'tunnel', 'ring']) {
      await tester.tap(find.byKey(Key('viz-$s')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('visualizer')), findsOneWidget);
    expect(find.byKey(const Key('spotify-link-auto')), findsOneWidget);
    await tester.tap(find.byKey(const Key('player-toggle')));
    await tester.pump(const Duration(milliseconds: 50));
    final control = calls.lastWhere((c) => c.method == 'control');
    expect(control.arguments, {'app': 'Spotify.exe', 'action': 'toggle'});
    // Close: timers and the ticker stop.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    Connections.override = null;
    debugDefaultTargetPlatformOverride = null;
  });
}
