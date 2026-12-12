import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'aura_orb.dart';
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
    final wide = MediaQuery.sizeOf(context).width >= 720; // tablet / desktop
    final orb = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AuraOrb(phase: _phase, size: wide ? 320 : 200),
        const SizedBox(height: 12),
        Text(
          _phaseLabels[_phase]!.toUpperCase(),
          style: TextStyle(
            color: AuraOrb.colorOf(_phase),
            fontSize: 12,
            letterSpacing: 4,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (_phase == AuraPhase.listening && _partial.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '“$_partial”',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        if (widget.services.demoMode)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'modalità demo',
              style: TextStyle(color: Colors.white54),
            ),
          ),
      ],
    );
    final chat = Column(
      children: [
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.all(16),
            itemCount: _log.length,
            itemBuilder: (_, i) {
              final o = _log[i];
              final mine = o.text.startsWith('› ');
              final accent = mine
                  ? Colors.white
                  : (o.proactive
                        ? AuraOrb.colorOf(AuraPhase.speaking)
                        : AuraOrb.colorOf(AuraPhase.idle));
              // Glass panels with a thin lit edge, cut corner on Aura's side.
              return Align(
                alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 5),
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          accent.withValues(alpha: mine ? 0.10 : 0.16),
                          accent.withValues(alpha: 0.03),
                        ],
                      ),
                      border: Border.all(
                        color: accent.withValues(alpha: mine ? 0.18 : 0.35),
                      ),
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(mine ? 14 : 2),
                        topRight: Radius.circular(mine ? 2 : 14),
                        bottomLeft: const Radius.circular(14),
                        bottomRight: const Radius.circular(14),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!mine)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              o.proactive ? 'AURA · DI SUA INIZIATIVA' : 'AURA',
                              style: TextStyle(
                                color: accent,
                                fontSize: 10,
                                letterSpacing: 2.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        Text(
                          mine ? o.text.substring(2) : o.text,
                          style: const TextStyle(height: 1.35),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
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
                      fillColor: Colors.white.withValues(alpha: 0.04),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 14,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(28),
                        borderSide: BorderSide(
                          color: AuraOrb.colorOf(
                            AuraPhase.idle,
                          ).withValues(alpha: 0.25),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(28),
                        borderSide: BorderSide(
                          color: AuraOrb.colorOf(AuraPhase.idle),
                        ),
                      ),
                    ),
                  ),
                ),
                if (widget.services.voice != null)
                  IconButton(
                    key: const Key('mic'),
                    tooltip: 'Parla con Aura',
                    onPressed: () => widget.services.voice!.activate(),
                    icon: Icon(
                      _phase == AuraPhase.listening
                          ? Icons.mic
                          : Icons.mic_none,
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
        ),
      ],
    );

    return AuraBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          title: const Text(
            'AURA',
            style: TextStyle(letterSpacing: 8, fontWeight: FontWeight.w300),
          ),
          actions: [
            if (widget.services.voice != null)
              ValueListenableBuilder<bool>(
                valueListenable: widget.services.micMuted,
                builder: (context, muted, _) => IconButton(
                  key: const Key('mute'),
                  tooltip: muted
                      ? 'Riattiva il microfono'
                      : 'Muta il microfono',
                  onPressed: () => widget.services.setMicMuted(!muted),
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
                    store: widget.services.memory,
                    models: widget.services.models,
                    onVoiceChanged: widget.services.applyVoice,
                    wake: widget.services.wake,
                    onConnectionsChanged:
                        defaultTargetPlatform == TargetPlatform.windows
                        ? widget.services.restartSources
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
                      builder: (_) =>
                          PrivacyPage(store: widget.services.memory),
                    ),
                  )
                  .then((_) => _brain.init()),
              icon: const Icon(Icons.shield_outlined),
            ),
          ],
        ),
        body: wide
            ? Row(
                children: [
                  Expanded(child: Center(child: orb)),
                  Expanded(child: chat),
                ],
              )
            : Column(
                children: [
                  Padding(padding: const EdgeInsets.all(8), child: orb),
                  Expanded(child: chat),
                ],
              ),
      ),
    );
  }
}
