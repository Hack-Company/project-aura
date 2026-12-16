import 'adapters/home_link_net.dart';
import 'home_link_tile.dart';
import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' hide Adaptation;

import 'adapters/aura_wake_word.dart'
    if (dart.library.js_interop) 'adapters/aura_wake_word_web.dart';
import 'adapters/local_llm.dart' show LocalLlmClient;
import 'adapters/model_store.dart';
import 'adapters/pc_hardware.dart';
import 'browser_tile.dart';
import 'claude_key_tile.dart';
import 'adapters/app_lock.dart';
import 'learned_page.dart';
import 'lock_gate.dart';
import 'store_tile.dart';
import 'update_tile.dart';
import 'prism/glass.dart';
import 'prism/look_palette.dart';
import 'services.dart';
import 'connections_page.dart';
import 'accessibility.dart';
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
    this.onLookChanged,
    this.improver,
    this.adaptation,
    this.idleReason,
    this.homeLink,
  });

  /// PC lends its brain to the phone / phone pairs with the PC.
  final HomeLinkControl? homeLink;

  /// Self-improvement at rest (PC); null hides its switch.
  final SelfImprover? improver;

  /// What Aura learned while talking ("Cosa ho imparato").
  final Adaptation? adaptation;

  /// Why the PC is not free for it right now, or null.
  final String? Function()? idleReason;

  /// Called when the home look or its color changes.
  final Future<void> Function(AuraLook look, double hue)? onLookChanged;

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

  /// The volume slider while it is being dragged.
  double? _volumeDraft;

  bool? _improveOn;
  Map<String, int> _improveStats = const {};

  /// The hue slider while it is being dragged.
  double? _hueDraft;

  Future<void> _setLook(AuraSettings s) async {
    await _update(s);
    await widget.onLookChanged?.call(s.look, s.hue);
  }

  List<Widget> _lookSection(BuildContext context, AuraSettings s) {
    final title = Theme.of(context).textTheme.titleSmall;
    final hue = _hueDraft ?? s.hue;
    final p = LookPalette.of(s.look, hue);
    return [
      Text('Tema', style: title),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final l in AuraLook.values)
            ChoiceChip(
              key: Key('look-${l.name}'),
              label: Text(l.label),
              selected: s.look == l,
              onSelected: (_) => _setLook((_s ?? s).copyWith(look: l, hue: 0)),
            ),
        ],
      ),
      const SizedBox(height: 16),
      Row(
        children: [
          Text('Colore', style: title),
          const Spacer(),
          Container(
            width: 64,
            height: 14,
            decoration: BoxDecoration(
              gradient: p.gradient,
              borderRadius: BorderRadius.circular(7),
            ),
          ),
        ],
      ),
      Slider(
        key: const Key('look-hue'),
        value: hue,
        // The scene follows while dragging; saved when the finger lifts.
        onChanged: (v) {
          setState(() => _hueDraft = v);
          widget.onLookChanged?.call(s.look, v);
        },
        onChangeEnd: (v) async {
          _hueDraft = null;
          await _setLook((_s ?? s).copyWith(hue: v));
        },
      ),
      TextButton(
        onPressed: () => _setLook((_s ?? s).copyWith(hue: 0)),
        child: const Text('Colori originali'),
      ),
      const SizedBox(height: 12),
      Text('Accessibilità', style: Theme.of(context).textTheme.titleSmall),
      SwitchListTile(
        key: const Key('a11y-motion'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Meno movimento'),
        subtitle: const Text('Il nucleo resta fermo, niente effetti animati.'),
        value: s.reduceMotion,
        onChanged: (v) => _update((_s ?? s).copyWith(reduceMotion: v)),
      ),
      SwitchListTile(
        key: const Key('a11y-text'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Testo più grande'),
        value: s.largeText,
        onChanged: (v) => _update((_s ?? s).copyWith(largeText: v)),
      ),
      SwitchListTile(
        key: const Key('a11y-contrast'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Contrasto alto'),
        subtitle: const Text('Testi bianchi su nero pieno.'),
        value: s.highContrast,
        onChanged: (v) => _update((_s ?? s).copyWith(highContrast: v)),
      ),
    ];
  }

  /// The brain picked on this PC beyond the recommended one: '' (none),
  /// 'lite' (9B light) or 'true' (full 9B).
  String _pick = '';
  bool get _smart => _pick.isNotEmpty;

  /// Screen vision on the PC (on unless turned off).
  bool _vision = true;

  Future<void> _setPick(String pick) async {
    _pick = pick;
    if (pick.isNotEmpty) {
      await widget.store.remember(AuraServices.smartBrainKey, pick);
    } else {
      await widget.store.forget(AuraServices.smartBrainKey);
    }
  }

  @override
  void initState() {
    super.initState();
    () async {
      final s = await AuraSettings.load(widget.store);
      final pick = await widget.store.recall(AuraServices.smartBrainKey) ?? '';
      final vision = await widget.store.recall(AuraServices.visionKey) != 'off';
      final imp = widget.improver;
      final improveOn = imp == null ? null : await imp.enabled;
      final stats = imp == null ? const <String, int>{} : await imp.stats();
      if (mounted) {
        setState(() {
          _s = s;
          _pick = pick;
          _vision = vision;
          _improveOn = improveOn;
          _improveStats = stats;
        });
      }
    }();
  }

  Future<void> _update(AuraSettings s) async {
    final voiceChanged =
        s.voice != _s?.voice ||
        s.listen != _s?.listen ||
        s.brain != _s?.brain ||
        s.voiceVolume != _s?.voiceVolume ||
        s.language != _s?.language;
    // Also after the page is closed (a download that ended later).
    if (mounted) {
      setState(() => _s = s);
    } else {
      _s = s;
    }
    s.applyTo(widget.brain);
    accessibility.value = s;
    await s.save(widget.store);
    if (voiceChanged) await widget.onVoiceChanged?.call(s);
  }

  static bool get _phone =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  List<Widget> _brainSection(BuildContext context, AuraSettings s) {
    final models = widget.models;
    if (models == null) return const [];
    final title = Theme.of(context).textTheme.titleSmall;
    final imp = widget.improver;
    final on = _improveOn;
    final reason = widget.idleReason?.call();
    return [
      if (imp != null && on != null) ...[
        SwitchListTile(
          key: const Key('improve-switch'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Migliorarsi a riposo'),
          subtitle: Text(
            on
                ? 'Quando non usi il PC, Aura rilegge le risposte date, impara '
                      'quale azione serve per ogni frase, riordina i ricordi e '
                      'prova regolazioni e cervelli migliori. Si ferma appena '
                      'torni.${reason == null ? '' : ' Ora in pausa: $reason.'}'
                : 'Spento: Aura non usa il PC quando è fermo.',
            style: const TextStyle(color: Colors.white60),
          ),
          value: on,
          onChanged: (v) async {
            await imp.setEnabled(v);
            if (mounted) setState(() => _improveOn = v);
          },
        ),
        if (on && _improveStats.isNotEmpty)
          Text(
            [
              for (final e in _improveStats.entries)
                if (e.value > 0) '${e.key}: ${e.value}',
            ].join(' · '),
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
        const SizedBox(height: 12),
      ],
      if (widget.homeLink != null) ...[
        HomeLinkTile(control: widget.homeLink!),
        const SizedBox(height: 16),
        Text(
          'Estensione del browser',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        const BrowserTile(),
        const SizedBox(height: 16),
      ],
      Text('Cervello online', style: title),
      const SizedBox(height: 8),
      ClaudeKeyTile(
        onChanged: () async => widget.onVoiceChanged?.call(_s ?? s),
      ),
      const SizedBox(height: 20),
      Text(
        _phone
            ? 'Sul telefono (senza internet)'
            : 'Sul computer (senza internet)',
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
            (_s ?? s).copyWith(
              brain: on ? BrainEngine.deviceLite : BrainEngine.cloud,
            ),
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
            (_s ?? s).copyWith(
              brain: on ? BrainEngine.device : BrainEngine.cloud,
            ),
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
            final fast = ModelTile(
              key: const Key('model-brain'),
              store: models,
              model: h.recommendedBrain,
              companions: [?SpeechModel.visionFor(h.recommendedBrain)],
              onCompanionReady: () async =>
                  widget.onVoiceChanged?.call(_s ?? s),
              description:
                  'Scelto per questo computer: ${h.summary}. Gratis, privato '
                  'e senza internet.',
              enabled: s.brain == BrainEngine.device && !_smart,
              onEnabled: (on) async {
                await _setPick('');
                await _update(
                  (_s ?? s).copyWith(
                    brain: on ? BrainEngine.device : BrainEngine.cloud,
                  ),
                );
              },
            );
            final smarter =
                h.recommendedBrain == SpeechModel.offlineBrainPc4b &&
                // Only with a card to share the work and 16 GB: on the processor
                // alone, or with less memory, it would fill the PC.
                h.usableGpu &&
                h.ramGb >= 15;
            final brainNow = _pick == 'lite'
                ? SpeechModel.offlineBrainPc9bLite
                : _smart
                ? SpeechModel.offlineBrainPc9b
                : h.recommendedBrain;
            final eyes = SpeechModel.visionFor(brainNow);
            final vision = eyes == null
                ? const SizedBox.shrink()
                : FutureBuilder<bool>(
                    future: models.isReady(eyes),
                    builder: (context, ready) => SwitchListTile(
                      key: const Key('vision-switch'),
                      contentPadding: EdgeInsets.zero,
                      secondary: const Icon(Icons.visibility_outlined),
                      title: const Text('Vista dello schermo'),
                      subtitle: Text(
                        ready.data == true
                            ? 'Chiedimi "cosa vedi?" o "leggimi questo errore": '
                                  'guardo lo schermo con il cervello del PC, '
                                  'senza internet. Spenta libera circa 0,7 GB '
                                  'della scheda video.'
                            : 'Si scarica insieme al cervello del PC '
                                  '(circa 0,7 GB), poi si accende da sola.',
                      ),
                      value: _vision,
                      onChanged: s.brain != BrainEngine.device
                          ? null
                          : (on) async {
                              setState(() => _vision = on);
                              if (on) {
                                await widget.store.forget(
                                  AuraServices.visionKey,
                                );
                              } else {
                                await widget.store.remember(
                                  AuraServices.visionKey,
                                  'off',
                                );
                              }
                              await widget.onVoiceChanged?.call(_s ?? s);
                            },
                    ),
                  );
            if (!smarter) return Column(children: [fast, vision]);
            return Column(
              children: [
                fast,
                for (final (pick, model, text) in [
                  (
                    'lite',
                    SpeechModel.offlineBrainPc9bLite,
                    'Via di mezzo: il 9B in versione leggera. Ragiona meglio '
                        'del 4B, usa circa 2 GB di memoria in meno del 9B e '
                        'risponde più in fretta.',
                  ),
                  (
                    'true',
                    SpeechModel.offlineBrainPc9b,
                    'Più intelligente: ragiona meglio e sbaglia meno, ma su '
                        'questo computer risponde più lentamente e occupa '
                        'molta memoria (parte del lavoro passa al processore).',
                  ),
                ])
                  ModelTile(
                    key: Key(
                      pick == 'lite' ? 'model-brain-lite' : 'model-brain-smart',
                    ),
                    store: models,
                    model: model,
                    companions: const [SpeechModel.visionPc9b],
                    switchOnWhenReady: () => brainFitsCard(model),
                    onCompanionReady: () async =>
                        widget.onVoiceChanged?.call(_s ?? s),
                    description: text,
                    enabled: s.brain == BrainEngine.device && _pick == pick,
                    onEnabled: (on) async {
                      await _setPick(on ? pick : '');
                      final cur = _s ?? s;
                      if (on && cur.brain != BrainEngine.device) {
                        await _update(cur.copyWith(brain: BrainEngine.device));
                      } else {
                        await widget.onVoiceChanged?.call(cur);
                        if (mounted) setState(() {});
                      }
                    },
                  ),
                vision,
              ],
            );
          },
        ),
    ];
  }

  List<Widget> _voiceSection(BuildContext context, AuraSettings s) {
    final models = widget.models;
    if (models == null) return const [];
    final title = Theme.of(context).textTheme.titleSmall;
    return [
      Text('Volume della mia voce', style: title),
      Slider(
        key: const Key('voice-volume'),
        value: _volumeDraft ?? s.voiceVolume,
        min: 0.1,
        divisions: 9,
        label: '${((_volumeDraft ?? s.voiceVolume) * 100).round()}%',
        // Applied when the finger lifts: no voice reload at every step.
        onChanged: (v) => setState(() => _volumeDraft = v),
        onChangeEnd: (v) async {
          _volumeDraft = null;
          await _update((_s ?? s).copyWith(voiceVolume: v));
        },
      ),
      const SizedBox(height: 12),
      Text('Lingua in cui parlo', style: title),
      DropdownButton<AuraLanguage>(
        key: const Key('language'),
        value: s.language,
        isExpanded: true,
        items: [
          for (final l in AuraLanguage.values)
            DropdownMenuItem(value: l, child: Text(l.label)),
        ],
        onChanged: (l) {
          if (l != null) _update((_s ?? s).copyWith(language: l));
        },
      ),
      if (s.language != AuraLanguage.it)
        Text(
          _phone
              ? 'Ascolto e rispondo in ${s.language.label}; le schermate '
                    'restano in italiano. Uso la voce del telefono.'
              : 'Ascolto e rispondo in ${s.language.label}; le schermate '
                    'restano in italiano. Parlo con la voce neurale '
                    '(o quella del sistema se non è scaricata).',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      const SizedBox(height: 12),
      Text('Voce', style: title),
      if (!_phone)
        ModelTile(
          key: const Key('model-voice-neural'),
          store: models,
          model: SpeechModel.neuralVoice,
          description:
              'La mia voce più naturale e fluida, neurale e senza internet.',
          enabled: s.voice == VoiceEngine.neural,
          onEnabled: (on) => _update(
            (_s ?? s).copyWith(
              voice: on ? VoiceEngine.neural : VoiceEngine.aura,
            ),
          ),
        ),
      ModelTile(
        key: const Key('model-voice'),
        store: models,
        model: SpeechModel.auraVoice,
        description: _phone
            ? 'La voce tutta mia, generata sul telefono, anche offline.'
            : 'La mia voce classica, più leggera, anche offline.',
        enabled: s.voice == VoiceEngine.aura,
        onEnabled: (on) => _update(
          (_s ?? s).copyWith(voice: on ? VoiceEngine.aura : VoiceEngine.system),
        ),
      ),
      const SizedBox(height: 20),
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
          (_s ?? s).copyWith(
            listen: on ? ListenEngine.offline : ListenEngine.system,
          ),
        ),
      ),
    ];
  }

  List<Widget> _characterSection(BuildContext context, AuraSettings s) {
    final title = Theme.of(context).textTheme.titleSmall;
    return [
      Text('Ironia', style: title),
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
      const SizedBox(height: 12),
      Text('Quanto spesso posso intervenire di mia iniziativa', style: title),
      const SizedBox(height: 8),
      SegmentedButton<Chattiness>(
        segments: const [
          ButtonSegment(value: Chattiness.minimal, label: Text('Poco')),
          ButtonSegment(value: Chattiness.balanced, label: Text('Il giusto')),
          ButtonSegment(value: Chattiness.talkative, label: Text('Spesso')),
        ],
        selected: {s.chattiness},
        onSelectionChanged: (v) => _update(s.copyWith(chattiness: v.first)),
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
              onChanged: (muted) => _update(_s!.copyWith(muted: muted)),
            ),
          ),
        ),
      ),
    ];
  }

  List<Widget> _systemSection(BuildContext context) => [
    if (widget.adaptation != null)
      ListTile(
        key: const Key('learned'),
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.auto_awesome_outlined),
        title: const Text('Cosa ho imparato'),
        subtitle: const Text('Il mio stile con te, le tue regole, le lezioni'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          if (!await AppLock.instance.guardMemory(widget.store)) return;
          if (!context.mounted) return;
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => LearnedPage(adapt: widget.adaptation!),
            ),
          );
        },
      ),
    LockTile(memory: widget.store),
    if (!kIsWeb)
      ListTile(
        key: const Key('diagnostics'),
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.speed_outlined),
        title: const Text('Tempi e consumi'),
        subtitle: const Text('Quanto ci metto a ogni passo e quanto consumo'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const DiagnosticsPage()),
        ),
      ),
    const SizedBox(height: 12),
    const StoreTile(),
    const SizedBox(height: 12),
    const UpdateTile(),
    const SizedBox(height: 8),
    Text(
      'AuraOS $auraVersion “$auraCodename”\n$auraBuild',
      key: const Key('build-version'),
      style: const TextStyle(color: Colors.white38),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final palette = s == null
        ? LookPalette.of(AuraLook.prism, 0)
        : LookPalette.of(s.look, s.hue);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Impostazioni'),
        backgroundColor: Colors.transparent,
      ),
      extendBodyBehindAppBar: true,
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : Builder(
              builder: (context) {
                final brain = _brainSection(context, s);
                final voice = _voiceSection(context, s);
                final sections = [
                  if (brain.isNotEmpty)
                    SettingsSection(
                      key: const Key('section-brain'),
                      icon: Icons.memory,
                      title: 'Cervello',
                      subtitle: 'Cervello del PC, online, per il telefono',
                      palette: palette,
                      children: brain,
                    ),
                  if (voice.isNotEmpty)
                    SettingsSection(
                      key: const Key('section-voice'),
                      icon: Icons.graphic_eq,
                      title: 'Voce e ascolto',
                      subtitle: 'Volume, lingua, voce, parola chiave',
                      palette: palette,
                      children: voice,
                    ),
                  SettingsSection(
                    key: const Key('section-character'),
                    icon: Icons.tune,
                    title: 'Carattere',
                    subtitle: 'Ironia, quanto parla di sua iniziativa, avvisi',
                    palette: palette,
                    children: _characterSection(context, s),
                  ),
                  SettingsSection(
                    key: const Key('section-look'),
                    icon: Icons.auto_awesome,
                    title: 'Aspetto',
                    subtitle: 'Tema, colore, accessibilità',
                    palette: palette,
                    children: _lookSection(context, s),
                  ),
                  if (widget.onConnectionsChanged != null)
                    SettingsSection(
                      key: const Key('section-connections'),
                      icon: Icons.hub_outlined,
                      title: 'Collegamenti',
                      subtitle: 'Meteo, calendario, email, casa, traffico',
                      palette: palette,
                      children: [
                        ConnectionsSection(
                          onChanged: widget.onConnectionsChanged,
                        ),
                      ],
                    ),
                  SettingsSection(
                    key: const Key('section-system'),
                    icon: Icons.info_outline,
                    title: 'Sistema',
                    subtitle: 'Avvio, blocco, cosa ho imparato, versione',
                    palette: palette,
                    children: _systemSection(context),
                  ),
                ];
                return SettingsBackdrop(
                  palette: palette,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      MediaQuery.paddingOf(context).top + kToolbarHeight + 8,
                      16,
                      24,
                    ),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          // Wide enough for an open section to show its
                          // content in two columns.
                          constraints: const BoxConstraints(maxWidth: 1200),
                          child: Column(children: sections),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

/// From this width an open section shows its content in two columns.
const twoColumnsFrom = 760.0;

/// An open section's content for two columns. The content is groups
/// (a title, its controls) divided by spacers of 12 or more: whole groups
/// go to a column, in order, the first half (by number of items) on the
/// left and the rest on the right, so nothing is split from its title.
(List<Widget>, List<Widget>) splitContent(List<Widget> children) {
  final groups = <List<Widget>>[[]];
  for (final c in children) {
    groups.last.add(c);
    if (c is SizedBox && (c.height ?? 0) >= 12 && c.child == null) {
      groups.add([]);
    }
  }
  groups.removeWhere((g) => g.isEmpty);
  if (groups.length < 2) return (children, const []);
  final total = children.length;
  final left = <Widget>[], right = <Widget>[];
  for (final g in groups) {
    (left.length + g.length / 2 <= total / 2 ? left : right).addAll(g);
  }
  return (left, right);
}

/// The still scene behind the settings: soft light in the look's colours,
/// so the glass has something to show. Painted once, no animation.
class SettingsBackdrop extends StatelessWidget {
  const SettingsBackdrop({
    super.key,
    required this.palette,
    required this.child,
  });
  final LookPalette palette;
  final Widget child;

  @override
  Widget build(BuildContext context) => BackdropGroup(
    child: Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.7, -0.8),
              radius: 1.1,
              colors: [
                palette.a.withValues(alpha: 0.28),
                const Color(0x0003040A),
              ],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0.8, 0.6),
              radius: 1.0,
              colors: [
                palette.b.withValues(alpha: 0.24),
                const Color(0x0003040A),
              ],
            ),
          ),
        ),
        child,
      ],
    ),
  );
}

/// One group of settings: a glass panel that opens on tap, with its
/// controls on a clear "crystal" plate inside.
class SettingsSection extends StatefulWidget {
  const SettingsSection({
    super.key,
    required this.icon,
    required this.title,
    required this.children,
    required this.palette,
    this.subtitle,
    this.initiallyOpen = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final LookPalette palette;
  final bool initiallyOpen;

  /// Tests and screenshots: every section open.
  static bool openAll = false;

  @override
  State<SettingsSection> createState() => _SettingsSectionState();
}

class _SettingsSectionState extends State<SettingsSection> {
  late bool _open = widget.initiallyOpen || SettingsSection.openAll;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Glass(
      palette: p,
      margin: const EdgeInsets.only(bottom: 14),
      radius: 20,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: Key(
                '${widget.key is ValueKey ? (widget.key! as ValueKey).value : widget.title}-header',
              ),
              borderRadius: BorderRadius.circular(20),
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 14, 16),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [
                            p.a.withValues(alpha: 0.35),
                            p.b.withValues(alpha: 0.25),
                          ],
                        ),
                      ),
                      child: Icon(widget.icon, size: 19, color: Colors.white),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          if (widget.subtitle != null)
                            Text(
                              widget.subtitle!,
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 12.5,
                              ),
                            ),
                        ],
                      ),
                    ),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: const Icon(Icons.expand_more),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _open
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      child: Crystal(
                        child: LayoutBuilder(
                          builder: (context, box) {
                            Widget column(List<Widget> c) => Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: c,
                            );
                            // Wide window: the open section's content in
                            // two columns, to save space.
                            if (box.maxWidth < twoColumnsFrom) {
                              return column(widget.children);
                            }
                            final (left, right) = splitContent(widget.children);
                            if (right.isEmpty) return column(left);
                            return Row(
                              key: const Key('section-two-columns'),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: column(left)),
                                const SizedBox(width: 24),
                                Expanded(child: column(right)),
                              ],
                            );
                          },
                        ),
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }
}

/// A clear crystal plate: brighter than the glass around it, crisp edge,
/// a thin light along the top. No blur: it sits on glass already.
class Crystal extends StatelessWidget {
  const Crystal({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0x1AFFFFFF), Color(0x08FFFFFF), Color(0x12FFFFFF)],
        stops: [0, 0.55, 1],
      ),
      border: Border.all(color: const Color(0x24FFFFFF)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x33000000),
          blurRadius: 12,
          offset: Offset(0, 4),
        ),
      ],
    ),
    foregroundDecoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      gradient: const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment(0, -0.85),
        colors: [Color(0x1FFFFFFF), Color(0x00FFFFFF)],
      ),
    ),
    child: child,
  );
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

/// Whether [brain] sits whole on this PC's video card (or there is no
/// card to speak of, and the processor does the work anyway).
Future<bool> brainFitsCard(SpeechModel brain) async {
  final hw = await PcHardware.detect();
  if (!hw.usableGpu) return true;
  return hw.vramBytes - LocalLlmClient.cardReserve >=
      brain.approxMb * 1024 * 1024;
}

/// One downloadable model: download with progress, then an on/off switch.
///
/// The download belongs to [ModelStore], not to this tile: it goes on when
/// the settings are closed, and the tile follows it again when reopened.
class ModelTile extends StatefulWidget {
  const ModelTile({
    super.key,
    required this.store,
    required this.model,
    required this.description,
    required this.enabled,
    required this.onEnabled,
    this.companions = const [],
    this.onCompanionReady,
    this.switchOnWhenReady,
  });

  /// Whether a finished download turns the model on by itself (default
  /// yes). A brain that does not fit the card stays off until picked: it
  /// would swap a fast brain for a slow one in the middle of a chat.
  final Future<bool> Function()? switchOnWhenReady;

  final ModelStore store;
  final SpeechModel model;
  final String description;
  final bool enabled;

  /// Called also when the download ends after the page was closed.
  final ValueChanged<bool> onEnabled;

  /// Downloaded right after [model] (the brain's eyes for the screen).
  final List<SpeechModel> companions;

  /// A companion finished: reload so that it is used.
  final Future<void> Function()? onCompanionReady;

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
    // A download started before (here or automatically) still running.
    for (final m in [widget.model, ...widget.companions]) {
      final running = widget.store.running(m);
      if (running != null) {
        _progress = widget.store.progressOf(m);
        _follow(running);
        break;
      }
    }
  }

  @override
  void dispose() {
    // Only the view stops: the download goes on in [ModelStore].
    _sub?.cancel();
    super.dispose();
  }

  void _show(VoidCallback f) {
    if (mounted) setState(f);
  }

  void _follow(Stream<ModelProgress> s) {
    _sub?.cancel();
    _sub = s.listen(
      (p) => _show(() => _progress = p),
      onError: (Object e) => _show(() {
        _progress = null;
        _error =
            'Non sono riuscita a scaricarla. Riprova con una rete stabile.';
      }),
      onDone: () async {
        final ok = await widget.store.isReady(widget.model);
        _show(() {
          _progress = null;
          _ready = ok;
        });
        // A companion still to go: the tile follows it too.
        for (final c in widget.companions) {
          final next = widget.store.running(c);
          if (next != null) {
            _show(() => _progress = widget.store.progressOf(c));
            _follow(next);
            return;
          }
        }
      },
    );
  }

  void _download() {
    setState(() {
      _error = null;
      _progress = const ModelProgress('Avvio', -1);
    });
    final store = widget.store;
    final main = store.install(widget.model);
    _follow(main);
    final onEnabled = widget.onEnabled;
    final onCompanionReady = widget.onCompanionReady;
    final companions = widget.companions;
    final switchOn = widget.switchOnWhenReady;
    // Not tied to the page: switched on even if the settings are closed.
    unawaited(() async {
      try {
        await main.drain<void>();
      } catch (_) {
        return;
      }
      if (!await store.isReady(widget.model)) return;
      if (switchOn == null || await switchOn()) onEnabled(true);
      if (mounted) setState(() {});
      for (final c in companions) {
        if (await store.isReady(c)) continue;
        try {
          await store.install(c).drain<void>();
          await onCompanionReady?.call();
        } catch (_) {}
      }
    }());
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
