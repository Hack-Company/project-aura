/// The player that opens from "In riproduzione": what every player on the
/// PC is playing, a 3D ring of bars that moves with the sound, controls,
/// and the user's Spotify (playlists, search) when linked.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../adapters/media_bridge.dart';
import '../adapters/spotify.dart';
import 'dashboard.dart';
import 'look_palette.dart';
import 'panel_dialogs.dart' show openGlassPanel;

const _muted = TextStyle(color: Colors.white60);
String _two(int n) => n.toString().padLeft(2, '0');
String _clock(double s) {
  final t = s.isFinite && s > 0 ? s.round() : 0;
  return t >= 3600
      ? '${t ~/ 3600}:${_two(t % 3600 ~/ 60)}:${_two(t % 60)}'
      : '${t ~/ 60}:${_two(t % 60)}';
}

Future<void> openPlayerPanel(
  BuildContext context,
  Dashboard d,
  LookPalette p,
) => openGlassPanel(
  context,
  palette: p,
  title: 'In riproduzione',
  icon: Icons.graphic_eq,
  maxWidth: 1040,
  maxHeight: 720,
  child: (_) => PlayerPanel(
    media: d.media ?? MediaBridge(),
    spotify: d.spotify ?? Spotify(),
    palette: p,
  ),
);

class PlayerPanel extends StatefulWidget {
  const PlayerPanel({
    super.key,
    required this.media,
    required this.spotify,
    required this.palette,
  });
  final MediaBridge media;
  final Spotify spotify;
  final LookPalette palette;

  @override
  State<PlayerPanel> createState() => _PlayerPanelState();
}

class _PlayerPanelState extends State<PlayerPanel> {
  List<MediaSession> _sessions = const [];
  String? _picked;
  Uint8List? _art;
  String _artKey = '';
  Timer? _poll;
  bool _linked = false;
  SpotifyPlayback? _spotify;
  List<SpotifyItem> _playlists = const [];
  List<SpotifyItem>? _found;
  String? _note;
  bool _linking = false;
  List<(String, String)> _players = const [];
  final _search = TextEditingController();
  Timer? _clipWatch;
  double? _dragging;

  MediaSession? get _session {
    if (_sessions.isEmpty) return null;
    return _sessions.firstWhere(
      (s) => s.app == _picked,
      orElse: () => _sessions.first,
    );
  }

  @override
  void initState() {
    super.initState();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
    widget.spotify.linked.then((l) {
      if (!mounted) return;
      setState(() => _linked = l);
      if (l) _loadSpotify();
    });
    MediaBridge.installedPlayers().then((p) {
      if (mounted) setState(() => _players = p);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _clipWatch?.cancel();
    _search.dispose();
    unawaited(widget.media.stopLevels());
    super.dispose();
  }

  var _busy = false;
  var _tick = 0;
  Future<void> _refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      final s = await widget.media.sessions();
      if (!mounted) return;
      setState(() => _sessions = s);
      final cur = _session;
      if (cur != null && cur.artKey != _artKey) {
        final a = await widget.media.art(cur);
        if (mounted && (a != null || _artKey != cur.artKey)) {
          setState(() {
            _art = a;
            if (a != null) _artKey = cur.artKey;
          });
        }
      }
      // Spotify on another device (phone, speaker): every 3 seconds.
      if (_linked && _tick++ % 3 == 0) {
        final sp = await widget.spotify.playback();
        if (mounted) setState(() => _spotify = sp);
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _loadSpotify() async {
    final p = await widget.spotify.playlists();
    if (mounted) setState(() => _playlists = p);
  }

  /// The controls go to the player on this PC; with none, to Spotify.
  Future<void> _control(String action) async {
    final s = _session;
    if (s != null) {
      await widget.media.control(s.app, action);
    } else if (_linked) {
      final why = await widget.spotify.control(switch (action) {
        'toggle' => (_spotify?.playing ?? false) ? 'pause' : 'play',
        _ => action,
      });
      if (mounted) setState(() => _note = why);
    }
    Future<void>.delayed(const Duration(milliseconds: 350), _refresh);
  }

  Future<void> _seek(double seconds) async {
    final s = _session;
    if (s != null) {
      await widget.media.control(s.app, 'seek:$seconds');
    } else if (_linked) {
      await widget.spotify.seek(seconds);
    }
    Future<void>.delayed(const Duration(milliseconds: 350), _refresh);
  }

  Future<void> _play(SpotifyItem i) async {
    final why = await widget.spotify.play(i.uri);
    if (mounted) setState(() => _note = why);
    Future<void>.delayed(const Duration(seconds: 1), _refresh);
  }

  // ---- Linking Spotify --------------------------------------------------

  Future<void> _linkWith(String client) async {
    setState(() {
      _linking = true;
      _note = 'Accedi a Spotify nella pagina che si è aperta…';
    });
    final why = await widget.spotify.link(client);
    if (!mounted) return;
    setState(() {
      _linking = false;
      _linked = why == null;
      _note = why == null ? 'Spotify collegato.' : 'Non collegato: $why.';
    });
    if (why == null) {
      unawaited(_loadSpotify());
      unawaited(_refresh());
    }
  }

  /// Automatic: opens the dashboard, copies the address to give Spotify,
  /// and waits for the Client ID to be copied.
  Future<void> _linkAuto() async {
    final known = await widget.spotify.clientId;
    if (known != null) return _linkWith(known);
    await Clipboard.setData(const ClipboardData(text: Spotify.redirect));
    if (Platform.isWindows) {
      await Process.start('rundll32', [
        'url.dll,FileProtocolHandler',
        Spotify.dashboard,
      ]);
    }
    if (!mounted) return;
    setState(
      () => _note =
          'Nella pagina di Spotify crea un\'app: un nome qualsiasi, in '
          '"Redirect URIs" incolla l\'indirizzo che ho già copiato '
          '(${Spotify.redirect}), spunta "Web API" e salva. Poi copia il '
          'Client ID: al resto penso io.',
    );
    _clipWatch?.cancel();
    var left = 900;
    _clipWatch = Timer.periodic(const Duration(seconds: 1), (t) async {
      if (--left <= 0) {
        t.cancel();
        if (mounted) setState(() => _note = 'Nessun Client ID copiato.');
        return;
      }
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      final id = text == null
          ? null
          : Spotify.clientIdPattern.firstMatch(text.trim())?.group(0);
      if (id == null) return;
      t.cancel();
      await Clipboard.setData(const ClipboardData(text: ''));
      await _linkWith(id);
    });
  }

  Future<void> _linkByHand() async {
    final c = TextEditingController(text: await widget.spotify.clientId);
    if (!mounted) return;
    final id = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Collega Spotify a mano'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '1. Su developer.spotify.com crea un\'app (gratis).\n'
              '2. In "Redirect URIs" metti l\'indirizzo qui sotto e '
              'spunta "Web API".\n'
              '3. Incolla qui il Client ID dell\'app.',
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Expanded(child: SelectableText(Spotify.redirect)),
                IconButton(
                  tooltip: 'Copia',
                  onPressed: () => Clipboard.setData(
                    const ClipboardData(text: Spotify.redirect),
                  ),
                  icon: const Icon(Icons.copy, size: 18),
                ),
              ],
            ),
            TextField(
              controller: c,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Client ID'),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('Collega'),
          ),
        ],
      ),
    );
    final clean = id == null
        ? null
        : Spotify.clientIdPattern.firstMatch(id.trim().toLowerCase())?.group(0);
    if (clean == null) {
      if (id != null && mounted) {
        setState(() => _note = 'Quel Client ID non sembra giusto.');
      }
      return;
    }
    await _linkWith(clean);
  }

  // ---- Layout -------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final s = _session;
    final sp = s == null ? _spotify : null;
    final title = s?.title ?? sp?.title ?? '';
    final artist = s?.artist ?? sp?.artist ?? '';
    final playing = s?.playing ?? sp?.playing ?? false;
    final duration = s?.duration ?? sp?.duration ?? 0;
    final position = _dragging ?? s?.positionNow() ?? sp?.progress ?? 0;
    final nothing = s == null && sp == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sources(p),
        const SizedBox(height: 10),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 760;
              final stage = Visualizer(
                media: widget.media,
                palette: p,
                art: _art != null && s != null ? _art : null,
                artUrl: sp?.image,
                playing: playing,
              );
              final info = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (nothing)
                    ..._empty(p)
                  else ...[
                    Text(
                      title.isEmpty ? 'Senza titolo' : title,
                      key: const Key('player-title'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (artist.isNotEmpty)
                      Text(
                        artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.a, fontSize: 15),
                      ),
                    Text(
                      s?.player ?? 'Spotify · ${sp?.device ?? ''}',
                      style: _muted.copyWith(fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    if (duration > 1) ...[
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          activeTrackColor: p.a,
                          thumbColor: p.a,
                          inactiveTrackColor: Colors.white24,
                        ),
                        child: Slider(
                          value: position.clamp(0, duration).toDouble(),
                          max: duration,
                          onChanged: (v) => setState(() => _dragging = v),
                          onChangeEnd: (v) {
                            setState(() => _dragging = null);
                            _seek(v);
                          },
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(_clock(position), style: _muted),
                            Text(_clock(duration), style: _muted),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Precedente',
                          iconSize: 32,
                          onPressed: () => _control('previous'),
                          icon: const Icon(Icons.skip_previous_rounded),
                        ),
                        const SizedBox(width: 10),
                        _PlayButton(
                          playing: playing,
                          palette: p,
                          onTap: () => _control('toggle'),
                        ),
                        const SizedBox(width: 10),
                        IconButton(
                          tooltip: 'Successivo',
                          iconSize: 32,
                          onPressed: () => _control('next'),
                          icon: const Icon(Icons.skip_next_rounded),
                        ),
                      ],
                    ),
                  ],
                  if (_note case final n?)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(n, style: _muted.copyWith(fontSize: 12.5)),
                    ),
                  const SizedBox(height: 12),
                  Expanded(child: _spotifyBox(p)),
                ],
              );
              return wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: stage),
                        const SizedBox(width: 18),
                        SizedBox(width: 380, child: info),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(height: 260, child: stage),
                        Expanded(child: info),
                      ],
                    );
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _empty(LookPalette p) => [
    const Text(
      'Niente in riproduzione',
      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
    ),
    const SizedBox(height: 4),
    const Text(
      'Avvia la musica in qualsiasi lettore del PC (Spotify, il browser, '
      'Lettore multimediale…): la vedo qui da sola.',
      style: _muted,
    ),
    const SizedBox(height: 10),
    Wrap(
      spacing: 8,
      children: [
        for (final (name, uri) in _players)
          ActionChip(
            avatar: const Icon(Icons.open_in_new, size: 16),
            label: Text('Apri $name'),
            onPressed: () =>
                Process.start('rundll32', ['url.dll,FileProtocolHandler', uri]),
          ),
      ],
    ),
  ];

  /// One chip per player with a session.
  Widget _sources(LookPalette p) => SizedBox(
    height: 36,
    child: ListView(
      scrollDirection: Axis.horizontal,
      children: [
        for (final s in _sessions)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              avatar: Icon(
                s.playing ? Icons.graphic_eq : Icons.pause,
                size: 16,
                color: s.playing ? p.a : Colors.white54,
              ),
              label: Text(s.player),
              selected: s.app == (_session?.app ?? ''),
              onSelected: (_) => setState(() {
                _picked = s.app;
                _artKey = '';
                _art = null;
              }),
            ),
          ),
        if (_sessions.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Nessun lettore attivo sul PC',
              style: TextStyle(color: Colors.white54),
            ),
          ),
      ],
    ),
  );

  Widget _spotifyBox(LookPalette p) {
    const green = Color(0xFF1ED760);
    if (!_linked) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.music_note, color: green, size: 20),
                  SizedBox(width: 8),
                  Text(
                    'Il tuo Spotify',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Spotify sul PC funziona già da qui. Collegando l\'account '
                'hai anche playlist, ricerca e la musica sugli altri '
                'dispositivi (i comandi via account richiedono Premium).',
                style: _muted,
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const Key('spotify-link-auto'),
                    style: FilledButton.styleFrom(
                      backgroundColor: green,
                      foregroundColor: Colors.black,
                    ),
                    onPressed: _linking ? null : _linkAuto,
                    icon: const Icon(Icons.bolt, size: 18),
                    label: const Text('Collega in automatico'),
                  ),
                  OutlinedButton(
                    key: const Key('spotify-link-hand'),
                    onPressed: _linking ? null : _linkByHand,
                    child: const Text('A mano'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final items = _found ?? _playlists;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _search,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Cerca su Spotify',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.07),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
                onSubmitted: (q) async {
                  final r = await widget.spotify.search(q);
                  if (mounted) setState(() => _found = q.isEmpty ? null : r);
                },
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Spotify',
              icon: const Icon(Icons.more_vert, size: 20),
              onSelected: (v) async {
                if (v == 'off') {
                  await widget.spotify.unlink();
                  if (mounted) setState(() => _linked = false);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'off', child: Text('Scollega Spotify')),
              ],
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          _found == null ? 'LE TUE PLAYLIST' : 'RISULTATI',
          style: const TextStyle(
            fontSize: 10.5,
            letterSpacing: 2.5,
            color: Colors.white54,
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: ListView(
            children: [
              for (final i in items)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox.square(
                      dimension: 36,
                      child: i.image == null
                          ? Container(
                              color: Colors.white10,
                              child: const Icon(Icons.queue_music, size: 18),
                            )
                          : Image.network(
                              i.image!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  const Icon(Icons.queue_music, size: 18),
                            ),
                    ),
                  ),
                  title: Text(
                    i.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(i.sub, style: _muted.copyWith(fontSize: 11)),
                  trailing: Icon(Icons.play_arrow, color: p.a),
                  onTap: () => _play(i),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({
    required this.playing,
    required this.palette,
    required this.onTap,
  });
  final bool playing;
  final LookPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: playing ? 'Pausa' : 'Riproduci',
    child: InkWell(
      key: const Key('player-toggle'),
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: Container(
        width: 64,
        height: 64,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: palette.gradient,
          boxShadow: [
            BoxShadow(color: palette.a.withValues(alpha: 0.5), blurRadius: 18),
          ],
        ),
        child: Icon(
          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          size: 36,
          color: Colors.black,
        ),
      ),
    ),
  );
}

/// A ring of bars in 3D around the cover, turning slowly and rising with
/// each band of the sound; the cover breathes with the bass. Reads the
/// loudness about 30 times a second only while visible.
class Visualizer extends StatefulWidget {
  const Visualizer({
    super.key,
    required this.media,
    required this.palette,
    required this.playing,
    this.art,
    this.artUrl,
  });
  final MediaBridge media;
  final LookPalette palette;
  final bool playing;
  final Uint8List? art;
  final String? artUrl;

  /// The look chosen last, kept while Aura runs.
  static VisualizerStyle lastStyle = VisualizerStyle.ring;

  @override
  State<Visualizer> createState() => _VisualizerState();
}

class _VisualizerState extends State<Visualizer>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_frame);
  final _state = _VizState();
  Duration _last = Duration.zero;
  bool _asking = false;
  VisualizerStyle _style = Visualizer.lastStyle;

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  void _frame(Duration t) {
    if (t - _last < const Duration(milliseconds: 33)) return;
    final dt = (t - _last).inMicroseconds / 1e6;
    _last = t;
    _state.spin += dt * (widget.playing ? 0.25 : 0.06);
    _state.time = t.inMicroseconds / 1e6;
    if (!_asking) {
      _asking = true;
      widget.media.levels().then((l) {
        _asking = false;
        if (l != null) _state.target = l;
      });
    }
    // Smooth toward the latest reading.
    final target = _state.target;
    for (var i = 0; i < _state.bands.length; i++) {
      final v = i < target.length ? target[i] : 0.0;
      _state.bands[i] += (v - _state.bands[i]) * 0.45;
    }
    _state.history.insert(0, List.of(_state.bands));
    if (_state.history.length > 26) _state.history.removeLast();
    _state.notify();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final ImageProvider? cover = widget.art != null
        ? MemoryImage(widget.art!)
        : (widget.artUrl != null ? NetworkImage(widget.artUrl!) : null);
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, box) {
          final side = math.min(box.maxWidth, box.maxHeight);
          final coverSize = side * 0.34;
          return Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  key: const Key('visualizer'),
                  painter: switch (_style) {
                    VisualizerStyle.wave => _WavePainter(_state, p),
                    VisualizerStyle.sphere => _SpherePainter(_state, p),
                    VisualizerStyle.tunnel => _TunnelPainter(_state, p),
                    _ => _RingPainter(_state, p),
                  },
                ),
              ),
              if (_style != VisualizerStyle.wave)
                AnimatedBuilder(
                  animation: _state,
                  builder: (context, child) {
                    final bass =
                        (_state.bands.take(6).fold(0.0, (a, b) => a + b) / 6);
                    return Transform.translate(
                      offset: Offset(0, -side * 0.06),
                      child: Transform.scale(
                        scale: 1 + bass * 0.10,
                        child: child,
                      ),
                    );
                  },
                  child: Container(
                    width: coverSize,
                    height: coverSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: cover == null ? p.gradient : null,
                      image: cover == null
                          ? null
                          : DecorationImage(image: cover, fit: BoxFit.cover),
                      boxShadow: [
                        BoxShadow(
                          color: p.a.withValues(alpha: 0.45),
                          blurRadius: 40,
                          spreadRadius: 2,
                        ),
                      ],
                      border: Border.all(color: Colors.white24, width: 1.5),
                    ),
                    child: cover == null
                        ? const Icon(Icons.music_note, size: 48)
                        : null,
                  ),
                ),
              Positioned(
                right: 4,
                bottom: 4,
                child: _StylePicker(
                  value: _style,
                  palette: p,
                  onChanged: (v) =>
                      setState(() => _style = Visualizer.lastStyle = v),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _VizState extends ChangeNotifier {
  final bands = List<double>.filled(48, 0);
  Float32List target = Float32List(0);
  double spin = 0, time = 0;

  // The last frames of the bands, newest first, for the landscape.
  final history = <List<double>>[];
  void notify() => notifyListeners();
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.s, this.p) : super(repaint: s);
  final _VizState s;
  final LookPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2 - size.height * 0.06);
    final side = math.min(size.width, size.height);
    final radius = side * 0.36;
    const tilt = 0.42; // how much we look down on the ring
    const camera = 2.6; // perspective strength
    final bars = s.bands.length * 2; // mirrored: low notes on both sides
    final items = <(double, Offset, Offset, double, double)>[];
    for (var i = 0; i < bars; i++) {
      final band = i < s.bands.length ? i : bars - 1 - i;
      final level = s.bands[band];
      final a = i / bars * 2 * math.pi + s.spin;
      final x = math.cos(a), z = math.sin(a);
      final scale = camera / (camera + z * 0.9);
      final base = Offset(
        c.dx + x * radius * scale,
        c.dy + z * radius * tilt * scale + side * 0.14,
      );
      final h = (6 + level * side * 0.32) * scale;
      items.add((z, base, base - Offset(0, h), scale, level));
    }
    // Far bars first.
    items.sort((a, b) => a.$1.compareTo(b.$1));
    // Floor glow.
    canvas.drawOval(
      Rect.fromCenter(
        center: c + Offset(0, side * 0.14),
        width: radius * 2.4,
        height: radius * 2.4 * tilt,
      ),
      Paint()
        ..shader =
            RadialGradient(
              colors: [p.a.withValues(alpha: 0.22), p.a.withValues(alpha: 0)],
            ).createShader(
              Rect.fromCircle(
                center: c + Offset(0, side * 0.14),
                radius: radius * 1.2,
              ),
            ),
    );
    for (final (z, base, top, scale, level) in items) {
      final depth = (1 - z) / 2; // 0 far, 1 near... inverted below
      final near = 1 - depth;
      final color = Color.lerp(p.b, p.a, level.clamp(0, 1))!;
      final w = 4.2 * scale;
      final paint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            color.withValues(alpha: 0.25 + 0.55 * near),
            Colors.white.withValues(alpha: 0.15 + 0.6 * level * near),
          ],
        ).createShader(Rect.fromPoints(base, top))
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(base, top, paint);
      // Mirror on the floor.
      canvas.drawLine(
        base,
        base + (base - top) * 0.35,
        Paint()
          ..strokeWidth = w
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.10 * near),
      );
      if (level > 0.55) {
        canvas.drawCircle(
          top,
          w * 0.9,
          Paint()
            ..color = Colors.white.withValues(alpha: (level - 0.55) * near)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.p != p;
}

/// The looks of the visualizer.
enum VisualizerStyle {
  ring('Anello', Icons.blur_circular),
  wave('Paesaggio', Icons.terrain),
  sphere('Sfera', Icons.public),
  tunnel('Tunnel', Icons.all_out);

  const VisualizerStyle(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _StylePicker extends StatelessWidget {
  const _StylePicker({
    required this.value,
    required this.palette,
    required this.onChanged,
  });
  final VisualizerStyle value;
  final LookPalette palette;
  final ValueChanged<VisualizerStyle> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.28),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: Colors.white12),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final s in VisualizerStyle.values)
          Tooltip(
            message: s.label,
            child: InkWell(
              key: Key('viz-${s.name}'),
              borderRadius: BorderRadius.circular(16),
              onTap: () => onChanged(s),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: s == value
                      ? palette.a.withValues(alpha: 0.35)
                      : Colors.transparent,
                ),
                child: Icon(
                  s.icon,
                  size: 16,
                  color: s == value ? Colors.white : Colors.white54,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// A landscape of sound: each row is a moment, the newest in front,
/// rolling away into the distance like hills.
class _WavePainter extends CustomPainter {
  _WavePainter(this.s, this.p) : super(repaint: s);
  final _VizState s;
  final LookPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    final rows = s.history;
    if (rows.isEmpty) return;
    final w = size.width, h = size.height;
    final horizon = h * 0.22;
    // Far rows first, so the near ones cover them.
    for (var r = rows.length - 1; r >= 0; r--) {
      final row = rows[r];
      final t = r / 26; // 0 near, 1 far
      final scale = 1 / (1 + t * 3.2);
      final y0 = horizon + (h * 0.86 - horizon) * scale;
      final half = w * 0.62 * scale;
      final n = row.length * 2;
      final line = Path();
      for (var i = 0; i < n; i++) {
        // Low notes in the middle, high notes at both edges.
        final band = i < row.length ? row.length - 1 - i : i - row.length;
        final x = w / 2 - half + 2 * half * i / (n - 1);
        final lift = row[band] * h * 0.42 * scale;
        final y = y0 - lift;
        i == 0 ? line.moveTo(x, y) : line.lineTo(x, y);
      }
      final fill = Path.from(line)
        ..lineTo(w / 2 + half, y0 + 2)
        ..lineTo(w / 2 - half, y0 + 2)
        ..close();
      canvas.drawPath(
        fill,
        Paint()..color = const Color(0xFF070A14).withValues(alpha: 0.92),
      );
      final near = 1 - t;
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 + 1.6 * near
          ..color = Color.lerp(
            p.b,
            p.a,
            near,
          )!.withValues(alpha: 0.2 + 0.8 * near),
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.p != p;
}

/// A sphere of points turning in space; each latitude swells with its
/// band, so the low notes push the poles and the high ones the middle.
class _SpherePainter extends CustomPainter {
  _SpherePainter(this.s, this.p) : super(repaint: s);
  final _VizState s;
  final LookPalette p;

  static final List<(double, double, double)> _points = () {
    const n = 520;
    final golden = math.pi * (3 - math.sqrt(5));
    return [
      for (var i = 0; i < n; i++)
        () {
          final y = 1 - 2 * (i + 0.5) / n;
          final r = math.sqrt(1 - y * y);
          final a = golden * i;
          return (math.cos(a) * r, y, math.sin(a) * r);
        }(),
    ];
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    final c = Offset(size.width / 2, size.height / 2 - size.height * 0.06);
    final radius = side * 0.3;
    final ca = math.cos(s.spin), sa = math.sin(s.spin);
    const tilt = 0.35;
    final ct = math.cos(tilt), st = math.sin(tilt);
    final bands = s.bands;
    final dots = <(double, Offset, double, double)>[];
    for (final (x0, y0, z0) in _points) {
      final band = ((1 - y0.abs()) * (bands.length - 1)).round();
      final level = bands[band];
      final r = 1 + level * 0.45;
      // Turn around the vertical axis, then tip toward the viewer.
      final x = x0 * ca - z0 * sa;
      final z1 = x0 * sa + z0 * ca;
      final y = y0 * ct - z1 * st;
      final z = y0 * st + z1 * ct;
      final scale = 2.8 / (2.8 + z);
      dots.add((z, c + Offset(x * r, y * r) * radius * scale, scale, level));
    }
    dots.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (z, o, scale, level) in dots) {
      final near = (1 - z) / 2;
      canvas.drawCircle(
        o,
        (1.2 + level * 2.4) * scale,
        Paint()
          ..color = Color.lerp(
            p.b,
            p.a,
            level.clamp(0, 1),
          )!.withValues(alpha: 0.15 + 0.85 * near),
      );
    }
  }

  @override
  bool shouldRepaint(_SpherePainter old) => old.p != p;
}

/// Rings flying toward you out of the dark, shaped by the sound.
class _TunnelPainter extends CustomPainter {
  _TunnelPainter(this.s, this.p) : super(repaint: s);
  final _VizState s;
  final LookPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    final c = Offset(size.width / 2, size.height / 2 - size.height * 0.06);
    const rings = 14;
    final travel = (s.time * 0.5) % 1;
    final bass = s.bands.take(6).fold(0.0, (a, b) => a + b) / 6;
    for (var k = rings - 1; k >= 0; k--) {
      final z = (k + 1 - travel) / rings; // 1 far, 0 here
      final scale = 0.08 / (z * z + 0.08);
      final hist = s.history.isEmpty
          ? s.bands
          : s.history[math.min(s.history.length - 1, (z * 25).floor())];
      final path = Path();
      final n = hist.length * 2;
      for (var i = 0; i <= n; i++) {
        final j = i % n;
        final band = j < hist.length ? j : n - 1 - j;
        final a = j / n * 2 * math.pi + s.spin * 0.6 + k * 0.12;
        final r = side * 0.5 * scale * (1 + hist[band] * 0.35);
        final o = c + Offset(math.cos(a), math.sin(a)) * r;
        i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      final near = 1 - z;
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8 + 2.4 * near + bass * 2 * near
          ..color = Color.lerp(
            p.b,
            p.a,
            near,
          )!.withValues(alpha: (near * near).clamp(0.05, 0.9)),
      );
    }
  }

  @override
  bool shouldRepaint(_TunnelPainter old) => old.p != p;
}
