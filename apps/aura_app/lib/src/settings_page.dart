import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'adapters/aura_wake_word.dart'
    if (dart.library.js_interop) 'adapters/aura_wake_word_web.dart';
import 'adapters/model_store.dart';
import 'adapters/pc_hardware.dart';
import 'claude_key_tile.dart';
import 'connections_page.dart';
import 'diagnostics_page.dart';
import 'voice_training_page.dart';
import 'version.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.brain,
    required this.store,
    this.models,
    this.onVoiceChanged,
    this.wake,
    this.onConnectionsChanged,
  });

  /// Windows: shows Settings › Collegamenti; called after each change.
  final VoidCallback? onConnectionsChanged;
  final AuraBrain brain;
  final MemoryStore store;

  /// On-device models; null hides the voice section (tests, web).
  final ModelStore? models;
  final Future<void> Function(AuraSettings)? onVoiceChanged;

  /// Aura's wake word detector; null hides "Allena la tua voce".
  final AuraWakeWord? wake;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AuraSettings? _s;

  @override
  void initState() {
    super.initState();
    AuraSettings.load(widget.store).then((s) => setState(() => _s = s));
  }

  Future<void> _update(AuraSettings s) async {
    final voiceChanged =
        s.voice != _s?.voice || s.listen != _s?.listen || s.brain != _s?.brain;
    setState(() => _s = s);
    s.applyTo(widget.brain);
    await s.save(widget.store);
    if (voiceChanged) await widget.onVoiceChanged?.call(s);
  }

  static bool get _phone =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  List<Widget> _voiceSection(BuildContext context, AuraSettings s) {
    final models = widget.models;
    if (models == null) return const [];
    final title = Theme.of(context).textTheme.titleMedium;
    return [
      const SizedBox(height: 24),
      Text('Cervello cloud (Claude)', style: title),
      const SizedBox(height: 8),
      ClaudeKeyTile(
        onChanged: () async => widget.onVoiceChanged?.call(_s ?? s),
      ),
      const SizedBox(height: 24),
      Text(
        _phone
            ? 'Cervello sul telefono (senza internet)'
            : 'Cervello sul computer (senza internet)',
        style: title,
      ),
      if (_phone)
        ModelTile(
          key: const Key('model-brain-lite'),
          store: models,
          model: SpeechModel.offlineBrainLite,
          description:
              'Versione leggera per il telefono: veloce e fresca, ma un po\' '
              'svampita. Gratis, privata, senza internet.',
          enabled: s.brain == BrainEngine.deviceLite,
          onEnabled: (on) => _update(
            s.copyWith(brain: on ? BrainEngine.deviceLite : BrainEngine.cloud),
          ),
        ),
      if (_phone)
        ModelTile(
          key: const Key('model-brain'),
          store: models,
          model: SpeechModel.offlineBrainPhone,
          description:
              'Versione completa: più sveglia. Ottimizzata per i processori '
              'dei telefoni e rallenta da sola se il telefono si scalda.',
          enabled: s.brain == BrainEngine.device,
          onEnabled: (on) => _update(
            s.copyWith(brain: on ? BrainEngine.device : BrainEngine.cloud),
          ),
        )
      else
        // PC: the biggest brain this computer runs smoothly, on the
        // graphics card when there is a dedicated one.
        FutureBuilder<PcHardware>(
          future: kIsWeb ? null : PcHardware.detect(),
          builder: (context, hw) {
            final h = hw.data;
            if (h == null) {
              return const ListTile(title: Text('Controllo il computer…'));
            }
            return ModelTile(
              key: const Key('model-brain'),
              store: models,
              model: h.recommendedBrain,
              description:
                  'Scelto per questo computer: ${h.summary}. Gratis, privato '
                  'e senza internet.',
              enabled: s.brain == BrainEngine.device,
              onEnabled: (on) => _update(
                s.copyWith(brain: on ? BrainEngine.device : BrainEngine.cloud),
              ),
            );
          },
        ),
      const SizedBox(height: 16),
      Text('Voce', style: title),
      ModelTile(
        key: const Key('model-voice'),
        store: models,
        model: SpeechModel.auraVoice,
        description: 'La voce tutta mia, generata sul telefono, anche offline.',
        enabled: s.voice == VoiceEngine.aura,
        onEnabled: (on) => _update(
          s.copyWith(voice: on ? VoiceEngine.aura : VoiceEngine.system),
        ),
      ),
      const SizedBox(height: 16),
      Text('Ascolto', style: title),
      if (widget.wake case final wake?)
        ListTile(
          key: const Key('voice-training'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.record_voice_over_outlined),
          title: const Text('Allena la tua voce'),
          subtitle: const Text(
            'Dimmi «Aura» 5 volte e imparo come lo dici tu.',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => VoiceTrainingPage(
                wake: wake,
                models: widget.models,
                // The voice print is checked by the offline recognizer:
                // switch to it (downloading it if needed is up to the user).
                onVoicePrint: () async {
                  final cur = _s ?? s;
                  if (cur.listen != ListenEngine.offline) {
                    await _update(cur.copyWith(listen: ListenEngine.offline));
                  }
                },
              ),
            ),
          ),
        ),
      ModelTile(
        key: const Key('model-listen'),
        store: models,
        model: SpeechModel.offlineListening,
        description:
            'Capisco quello che dici senza internet e senza mandare audio a nessuno.',
        enabled: s.listen == ListenEngine.offline,
        onEnabled: (on) => _update(
          s.copyWith(listen: on ? ListenEngine.offline : ListenEngine.system),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: const Text('Impostazioni')),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Ironia', style: Theme.of(context).textTheme.titleMedium),
                Slider(
                  key: const Key('irony'),
                  value: s.irony,
                  divisions: 4,
                  label: switch (s.irony) {
                    < 0.2 => 'Seria',
                    < 0.5 => 'Garbata',
                    < 0.8 => 'Pungente',
                    _ => 'Senza filtri',
                  },
                  onChanged: (v) => _update(s.copyWith(irony: v)),
                ),
                const SizedBox(height: 16),
                Text(
                  'Quanto spesso posso intervenire di mia iniziativa',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                SegmentedButton<Chattiness>(
                  segments: const [
                    ButtonSegment(
                      value: Chattiness.minimal,
                      label: Text('Poco'),
                    ),
                    ButtonSegment(
                      value: Chattiness.balanced,
                      label: Text('Il giusto'),
                    ),
                    ButtonSegment(
                      value: Chattiness.talkative,
                      label: Text('Spesso'),
                    ),
                  ],
                  selected: {s.chattiness},
                  onSelectionChanged: (v) =>
                      _update(s.copyWith(chattiness: v.first)),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Le emergenze (chiamate, impegni imminenti) passano sempre, '
                  'anche con "Poco".',
                  style: TextStyle(color: Colors.white60),
                ),
                const SizedBox(height: 8),
                ListTile(
                  key: const Key('notify-categories'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.notifications_outlined),
                  title: const Text('Notifiche'),
                  subtitle: Text(
                    s.muted.isEmpty
                        ? 'Tutte attive'
                        : '${NotifyCategory.values.length - s.muted.length} '
                              'di ${NotifyCategory.values.length} attive',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => NotifyCategoriesPage(
                        initial: s.muted,
                        onChanged: (muted) =>
                            _update(_s!.copyWith(muted: muted)),
                      ),
                    ),
                  ),
                ),
                ..._voiceSection(context, s),
                if (widget.onConnectionsChanged != null) ...[
                  const SizedBox(height: 24),
                  Text(
                    'Collegamenti',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  ConnectionsSection(onChanged: widget.onConnectionsChanged),
                ],
                const SizedBox(height: 16),
                if (!kIsWeb)
                  ListTile(
                    key: const Key('diagnostics'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.speed_outlined),
                    title: const Text('Tempi e consumi'),
                    subtitle: const Text(
                      'Quanto ci metto a ogni passo e quanto consumo',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const DiagnosticsPage(),
                      ),
                    ),
                  ),
                const SizedBox(height: 32),
                Center(
                  child: Text(
                    'AuraOS $auraVersion “$auraCodename”\n$auraBuild',
                    textAlign: TextAlign.center,
                    key: const Key('build-version'),
                    style: const TextStyle(color: Colors.white38),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Build stamp passed by CI with --dart-define=AURA_BUILD (date and commit).
const auraBuild = String.fromEnvironment(
  'AURA_BUILD',
  defaultValue: 'sviluppo',
);

/// Which kinds of things Aura may bring up on her own.
class NotifyCategoriesPage extends StatefulWidget {
  const NotifyCategoriesPage({
    super.key,
    required this.initial,
    required this.onChanged,
  });
  final Set<NotifyCategory> initial;
  final Future<void> Function(Set<NotifyCategory>) onChanged;

  @override
  State<NotifyCategoriesPage> createState() => _NotifyCategoriesPageState();
}

class _NotifyCategoriesPageState extends State<NotifyCategoriesPage> {
  late final _muted = {...widget.initial};

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notifiche')),
    body: ListView(
      children: [
        for (final c in NotifyCategory.values)
          SwitchListTile(
            key: Key('notify-${c.name}'),
            title: Text(c.label),
            subtitle: Text(c.description),
            value: !_muted.contains(c),
            onChanged: (on) {
              setState(() => on ? _muted.remove(c) : _muted.add(c));
              widget.onChanged({..._muted});
            },
          ),
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'Le emergenze passano sempre, anche dalle categorie spente.',
            style: TextStyle(color: Colors.white60),
          ),
        ),
      ],
    ),
  );
}

/// One downloadable model: download with progress, then an on/off switch.
class ModelTile extends StatefulWidget {
  const ModelTile({
    super.key,
    required this.store,
    required this.model,
    required this.description,
    required this.enabled,
    required this.onEnabled,
  });

  final ModelStore store;
  final SpeechModel model;
  final String description;
  final bool enabled;
  final ValueChanged<bool> onEnabled;

  @override
  State<ModelTile> createState() => _ModelTileState();
}

class _ModelTileState extends State<ModelTile> {
  bool? _ready;
  ModelProgress? _progress;
  String? _error;
  StreamSubscription<ModelProgress>? _sub;

  @override
  void initState() {
    super.initState();
    widget.store.isReady(widget.model).then((r) {
      if (mounted) setState(() => _ready = r);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _download() {
    setState(() {
      _error = null;
      _progress = const ModelProgress('Avvio', -1);
    });
    _sub = widget.store
        .install(widget.model)
        .listen(
          (p) => setState(() => _progress = p),
          onError: (Object e) => setState(() {
            _progress = null;
            _error =
                'Non sono riuscita a scaricarla. Riprova con una rete stabile.';
          }),
          onDone: () async {
            final ok = await widget.store.isReady(widget.model);
            if (!mounted) return;
            setState(() {
              _progress = null;
              _ready = ok;
            });
            if (ok) widget.onEnabled(true);
          },
        );
  }

  Future<void> _remove() async {
    widget.onEnabled(false);
    await widget.store.delete(widget.model);
    if (mounted) setState(() => _ready = false);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.model;
    final p = _progress;
    final muted = const TextStyle(color: Colors.white60);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(m.title),
          subtitle: Text(widget.description, style: muted),
          value: widget.enabled && _ready == true,
          onChanged: _ready == true ? widget.onEnabled : null,
        ),
        if (p != null) ...[
          LinearProgressIndicator(value: p.fraction < 0 ? null : p.fraction),
          const SizedBox(height: 4),
          Text(
            p.fraction < 0
                ? '${p.stage}…'
                : '${p.stage}: ${(p.fraction * 100).round()}%',
            style: muted,
          ),
        ] else if (_ready == false)
          OutlinedButton.icon(
            key: Key('download-${m.id}'),
            onPressed: _download,
            icon: const Icon(Icons.download),
            label: Text('Scarica (circa ${m.approxMb} MB, meglio in Wi-Fi)'),
          )
        else if (_ready == true)
          TextButton(
            onPressed: _remove,
            child: const Text('Elimina dal dispositivo'),
          ),
        if (_error != null)
          Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
      ],
    );
  }
}
