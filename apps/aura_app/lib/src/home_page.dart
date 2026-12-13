import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'prism/aura_stage.dart';
import 'prism/dashboard.dart';
import 'prism/look_palette.dart';
import 'privacy_page.dart';
import 'settings_page.dart';
import 'services.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.services});
  final AuraServices services;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  final _log = <AuraOutput>[];
  final _subs = <StreamSubscription<Object?>>[];
  AuraPhase _phase = AuraPhase.idle;
  String _partial = '';

  /// True until Aura's first sentence of a reply: later sentences of the
  /// same reply join that bubble instead of opening new ones.
  bool _newTurn = true;

  static const _phaseLabels = {
    AuraPhase.idle: 'in attesa',
    AuraPhase.listening: 'ti ascolto',
    AuraPhase.thinking: 'ci penso',
    AuraPhase.speaking: 'parlo',
  };

  AuraBrain get _brain => widget.services.brain;

  @override
  void initState() {
    super.initState();
    _subs
      ..add(
        _brain.phases.listen(
          (p) => setState(() {
            _phase = p;
            if (p == AuraPhase.idle || p == AuraPhase.listening) {
              _newTurn = true;
            }
          }),
        ),
      )
      ..add(
        _brain.outputs.listen((o) {
          setState(() => _addOutput(o));
          _followChat();
        }),
      );
    final voice = widget.services.voice;
    if (voice != null) {
      _subs
        ..add(voice.partials.listen((p) => setState(() => _partial = p)))
        // What was heard by voice shows up in the chat like typed text.
        ..add(
          voice.heard.listen((t) {
            setState(() {
              _newTurn = true;
              _log.add(AuraOutput('› $t', OutputChannel.silent));
            });
            _followChat();
          }),
        );
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Keeps the latest exchange in view, also while a reply grows.
  void _followChat() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      if ((end - _scroll.offset).abs() < 1) return;
      _scroll.animateTo(
        end,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _addOutput(AuraOutput o) {
    final last = _log.isEmpty ? null : _log.last;
    if (!o.proactive &&
        !_newTurn &&
        last != null &&
        !last.proactive &&
        !last.text.startsWith('› ')) {
      _log[_log.length - 1] = AuraOutput('${last.text} ${o.text}', o.channel);
    } else {
      _log.add(o);
    }
    if (!o.proactive) _newTurn = false;
  }

  Future<void> _send() async {
    final text = _input.text;
    _input.clear();
    _inputFocus.requestFocus(); // keep typing without clicking again
    if (text.trim().isEmpty) return;
    _newTurn = true;
    setState(() => _log.add(AuraOutput('› $text', OutputChannel.silent)));
    _followChat();
    await widget.services.voice?.endConversation();
    await _brain.handleUtterance(text);
  }

  @override
  Widget build(BuildContext context) {
    final services = widget.services;
    return ValueListenableBuilder<(AuraLook, double)>(
      valueListenable: services.look,
      builder: (context, look, _) {
        final palette = LookPalette.of(look.$1, look.$2);
        return LayoutBuilder(
          builder: (context, box) {
            // Dashboard with side panels on a wide window; core and chat
            // stacked on a narrow one.
            final wide = box.maxWidth >= 1100 && box.maxHeight >= 620;
            return Scaffold(
              backgroundColor: const Color(0xFF03040A),
              body: Stack(
                fit: StackFit.expand,
                children: [
                  AuraStage(
                    look: look.$1,
                    hue: look.$2,
                    phase: _phase,
                    core: (size) => wide
                        ? (
                            center: Offset(size.width / 2, size.height * 0.40),
                            scale: _min(size.height * 0.92, size.width * 0.5),
                          )
                        : (
                            center: Offset(size.width / 2, size.height * 0.27),
                            scale: _min(size.height * 0.62, size.width * 0.95),
                          ),
                  ),
                  SafeArea(
                    child: wide
                        ? _wideLayout(context, box, palette, look.$1)
                        : _narrowLayout(context, palette, look.$1),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  static double _min(double a, double b) => a < b ? a : b;

  Widget _wideLayout(
    BuildContext context,
    BoxConstraints box,
    LookPalette palette,
    AuraLook look,
  ) {
    final side = box.maxWidth >= 1500 ? 380.0 : 320.0;
    final chatW = _min(760, box.maxWidth - 2 * side - 96);
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 8,
          child: _header(context, palette, look),
        ),
        Positioned(
          left: 32,
          top: 96,
          width: side,
          bottom: 24,
          child: SingleChildScrollView(
            child: AnimatedBuilder(
              animation: widget.services.dashboard,
              builder: (context, _) => Column(
                children: _leftPanels(widget.services.dashboard, palette),
              ),
            ),
          ),
        ),
        Positioned(
          right: 32,
          top: 96,
          width: side,
          bottom: 24,
          child: SingleChildScrollView(
            child: AnimatedBuilder(
              animation: widget.services.dashboard,
              builder: (context, _) => Column(
                children: _rightPanels(widget.services.dashboard, palette),
              ),
            ),
          ),
        ),
        Positioned(
          left: (box.maxWidth - chatW) / 2,
          width: chatW,
          bottom: 16,
          height: box.maxHeight * 0.36,
          child: _chat(palette),
        ),
      ],
    );
  }

  Widget _narrowLayout(
    BuildContext context,
    LookPalette palette,
    AuraLook look,
  ) {
    return LayoutBuilder(
      builder: (context, box) => Column(
        children: [
          _header(context, palette, look),
          SizedBox(height: box.maxHeight * 0.30),
          Expanded(child: _chat(palette)),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, LookPalette palette, AuraLook look) {
    final services = widget.services;
    return Row(
      children: [
        const SizedBox(width: 160),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ShaderMask(
                shaderCallback: (r) => palette.gradient.createShader(r),
                child: const Text(
                  'AURA',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    letterSpacing: 16,
                    fontWeight: FontWeight.w300,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${look.label} · ${_phaseLabels[_phase]}'.toUpperCase(),
                style: const TextStyle(
                  color: Colors.white54,
                  fontSize: 11,
                  letterSpacing: 4,
                ),
              ),
              if (_phase == AuraPhase.listening && _partial.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '“$_partial”',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              if (services.demoMode)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text(
                    'modalità demo',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(
          width: 160,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (services.voice != null)
                ValueListenableBuilder<bool>(
                  valueListenable: services.micMuted,
                  builder: (context, muted, _) => IconButton(
                    key: const Key('mute'),
                    tooltip: muted
                        ? 'Riattiva il microfono'
                        : 'Muta il microfono',
                    onPressed: () => services.setMicMuted(!muted),
                    icon: Icon(
                      muted ? Icons.mic_off : Icons.mic_none,
                      color: muted ? Colors.redAccent : null,
                    ),
                  ),
                ),
              IconButton(
                key: const Key('settings'),
                tooltip: 'Impostazioni',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SettingsPage(
                      brain: _brain,
                      store: services.memory,
                      models: services.models,
                      onVoiceChanged: services.applyVoice,
                      wake: services.wake,
                      onLookChanged: services.setLook,
                      improver: services.improver,
                      idleReason: () => services.idleGate?.lastReason,
                      onConnectionsChanged:
                          defaultTargetPlatform == TargetPlatform.windows
                          ? services.restartSources
                          : null,
                    ),
                  ),
                ),
                icon: const Icon(Icons.tune),
              ),
              IconButton(
                key: const Key('privacy'),
                tooltip: 'I miei dati',
                onPressed: () => Navigator.of(context)
                    .push(
                      MaterialPageRoute<void>(
                        builder: (_) => PrivacyPage(store: services.memory),
                      ),
                    )
                    .then((_) => _brain.init()),
                icon: const Icon(Icons.shield_outlined),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ],
    );
  }

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  List<Widget> _leftPanels(Dashboard d, LookPalette p) => [
    if (d.weatherText != null)
      GlassPanel(
        palette: p,
        label: d.town == null ? 'Meteo' : 'Meteo · ${d.town}',
        child: Text(d.weatherText!, style: const TextStyle(height: 1.4)),
      ),
    if (d.agenda.isNotEmpty)
      GlassPanel(
        palette: p,
        label: 'Oggi',
        child: Column(
          children: [
            for (final e in d.agenda.take(5))
              PanelRow(e.allDay ? 'tutto il giorno' : _hm(e.start), e.title),
          ],
        ),
      ),
    if (d.unread.isNotEmpty)
      GlassPanel(
        palette: p,
        label: 'Email',
        child: Column(
          children: [
            for (final m in d.unread.take(4)) PanelRow(m.from, m.subject),
          ],
        ),
      ),
  ];

  List<Widget> _rightPanels(Dashboard d, LookPalette p) {
    final s = d.sys;
    return [
      GlassPanel(
        palette: p,
        label: 'Computer',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (s != null) ...[
              PanelBar('Processore ${s.cpu.round()}%', s.cpu / 100, palette: p),
              if (s.ramTotalGb > 0)
                PanelBar(
                  'Memoria ${s.ramUsedGb.toStringAsFixed(1).replaceAll('.', ',')} / ${s.ramTotalGb.round()} GB',
                  s.ramPercent / 100,
                  palette: p,
                ),
            ],
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                d.brainLine,
                style: const TextStyle(fontSize: 12, color: Colors.white60),
              ),
            ),
          ],
        ),
      ),
      GlassPanel(
        palette: p,
        label: 'Mentre riposavo',
        child: d.rested.isEmpty
            ? const Text(
                'Ancora niente: lavoro su me stessa quando il PC è libero.',
                style: TextStyle(color: Colors.white60, height: 1.4),
              )
            : Column(children: [for (final (a, b) in d.rested) PanelRow(a, b)]),
      ),
      if (d.playing != null)
        GlassPanel(
          palette: p,
          label: 'In riproduzione',
          child: Text(d.playing!, maxLines: 3, overflow: TextOverflow.ellipsis),
        ),
    ];
  }

  Widget _chat(LookPalette palette) {
    final services = widget.services;
    return Column(
      children: [
        Expanded(
          child: ShaderMask(
            // The oldest lines fade out upward, into the scene.
            shaderCallback: (r) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00FFFFFF), Color(0xFFFFFFFF)],
              stops: [0, 0.18],
            ).createShader(r),
            blendMode: BlendMode.dstIn,
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(12, 24, 12, 8),
              itemCount: _log.length,
              itemBuilder: (_, i) {
                final o = _log[i];
                final mine = o.text.startsWith('› ');
                return Align(
                  alignment: mine
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 5),
                      padding: const EdgeInsets.fromLTRB(16, 11, 16, 12),
                      decoration: BoxDecoration(
                        color: mine
                            ? Colors.white.withValues(alpha: 0.07)
                            : palette.panel,
                        border: Border.all(
                          color: mine
                              ? Colors.white.withValues(alpha: 0.12)
                              : palette.edge,
                        ),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!mine && o.proactive)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                'DI MIA INIZIATIVA',
                                style: TextStyle(
                                  color: palette.a,
                                  fontSize: 10,
                                  letterSpacing: 2.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          Text(
                            mine ? o.text.substring(2) : o.text,
                            style: const TextStyle(height: 1.4, fontSize: 15),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  focusNode: _inputFocus,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    hintText: 'Scrivi ad Aura…',
                    filled: true,
                    fillColor: palette.panel,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 16,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: BorderSide(color: palette.edge),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: BorderSide(color: palette.a),
                    ),
                  ),
                ),
              ),
              if (services.voice != null)
                IconButton(
                  key: const Key('mic'),
                  tooltip: 'Parla con Aura',
                  onPressed: () => services.voice!.activate(),
                  icon: Icon(
                    _phase == AuraPhase.listening ? Icons.mic : Icons.mic_none,
                  ),
                ),
              IconButton(
                key: const Key('send'),
                onPressed: _send,
                icon: const Icon(Icons.send),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A glass panel of the home dashboard: no blur (it would be redone at
/// every frame of the scene behind), just a tinted fill and a lit edge.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.palette,
    required this.label,
    required this.child,
  });

  final LookPalette palette;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border.all(color: palette.edge),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 11,
              letterSpacing: 3,
              color: Colors.white54,
            ),
          ),
          const SizedBox(height: 10),
          DefaultTextStyle.merge(
            style: const TextStyle(fontSize: 14),
            child: child,
          ),
        ],
      ),
    );
  }
}

class PanelRow extends StatelessWidget {
  const PanelRow(this.left, this.right, {super.key});
  final String left, right;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
      ),
      child: Row(
        children: [
          Flexible(child: Text(left, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              right,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }
}

class PanelBar extends StatelessWidget {
  const PanelBar(this.label, this.value, {super.key, required this.palette});
  final String label;
  final double value;
  final LookPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              height: 6,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0x14FFFFFF)),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: value.clamp(0.0, 1.0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(gradient: palette.gradient),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
