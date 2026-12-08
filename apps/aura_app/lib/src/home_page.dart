import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

import 'adapters/device_context.dart';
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
      ..add(_brain.outputs.listen((o) => setState(() => _addOutput(o))));
    final voice = widget.services.voice;
    if (voice != null) {
      _subs.add(voice.partials.listen((p) => setState(() => _partial = p)));
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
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
    await _brain.handleUtterance(text);
  }

  void _toggleEarbuds(bool v) => setState(
    () => _brain.estimator.set(_brain.state.copyWith(earbudsConnected: v)),
  );

  Future<void> _demoSignal() => _brain.onSignal(
    ContextSignal(
      kind: SignalKind.calendar,
      at: DateTime.now(),
      summary: 'Tra 10 minuti hai la call. Ti conviene partire ora.',
      urgency: 0.85,
      sensitivity: Sensitivity.low,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720; // tablet / desktop
    final orb = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AuraOrb(phase: _phase, size: wide ? 240 : 160),
        const SizedBox(height: 12),
        Text(
          _phaseLabels[_phase]!,
          style: Theme.of(context).textTheme.labelLarge,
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
            padding: const EdgeInsets.all(16),
            itemCount: _log.length,
            itemBuilder: (_, i) {
              final o = _log[i];
              final mine = o.text.startsWith('› ');
              return Align(
                alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: mine
                        ? Colors.white10
                        : (o.proactive
                              ? Colors.orange.withValues(alpha: 0.15)
                              : Colors.indigo.withValues(alpha: 0.25)),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(mine ? o.text.substring(2) : o.text),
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
                    decoration: const InputDecoration(
                      hintText: 'Scrivi ad Aura…',
                      border: OutlineInputBorder(),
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

    return Scaffold(
      appBar: AppBar(
        title: const Text('AuraOS'),
        actions: [
          if (widget.services.voice != null &&
              Theme.of(context).platform == TargetPlatform.android)
            IconButton(
              tooltip: 'Permetti ad Aura di leggere le notifiche',
              onPressed: AndroidNotificationSource.requestPermission,
              icon: const Icon(Icons.notifications_active_outlined),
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
                    builder: (_) => PrivacyPage(store: widget.services.memory),
                  ),
                )
                .then((_) => _brain.init()),
            icon: const Icon(Icons.shield_outlined),
          ),
          IconButton(
            tooltip: 'Simula un evento',
            onPressed: _demoSignal,
            icon: const Icon(Icons.bolt),
          ),
          Row(
            children: [
              const Icon(Icons.headphones, size: 18),
              Switch(
                value: _brain.state.earbudsConnected,
                onChanged: _toggleEarbuds,
              ),
            ],
          ),
        ],
      ),
      body: wide
          ? Row(
              children: [
                Expanded(child: Center(child: orb)),
                const VerticalDivider(width: 1),
                Expanded(child: chat),
              ],
            )
          : Column(
              children: [
                Padding(padding: const EdgeInsets.all(16), child: orb),
                Expanded(child: chat),
              ],
            ),
    );
  }
}
