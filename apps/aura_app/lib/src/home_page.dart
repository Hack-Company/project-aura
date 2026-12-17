import 'chat_panel.dart';
import 'prism/command_palette.dart';
import 'prism/more_panels.dart';
import 'command_history.dart';
import 'prism/glass.dart';
import 'dart:async';
import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import 'prism/aura_stage.dart';
import 'prism/home_widgets.dart';
import 'game_mode.dart';
import 'prism/aura_mood.dart';
import 'prism/coach_dialog.dart';
import 'prism/free_talk_pill.dart';
import 'prism/guided_tour.dart';
import 'prism/live_wallpaper.dart';
import 'prism/look_palette.dart';
import 'prism/panels.dart';
import 'prism/widgets_page.dart';
import 'adapters/app_lock.dart';
import 'privacy_page.dart';
import 'settings_page.dart';
import 'services.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.services});
  final AuraServices services;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  late final List<AuraWidgetSpec> _specs = builtInWidgets(
    desktop: widget.services.dashboard.pc != null,
  );
  late final _layout = ValueNotifier(WidgetLayout.defaults(_specs));

  Future<void> _loadWidgets() async {
    _layout.value = await WidgetLayout.load(widget.services.memory, _specs);
  }

  /// Right click on a panel: a small glass menu with "Aggiorna".
  Future<void> _panelMenu(
    BuildContext context,
    AuraWidgetSpec w,
    Offset at,
    LookPalette p,
  ) async {
    final size = MediaQuery.sizeOf(context);
    final left = at.dx.clamp(8.0, size.width - 208);
    final top = at.dy.clamp(8.0, size.height - 64);
    final go = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Chiudi',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (ctx, _, _) => BackdropGroup(
        child: Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: 200,
              child: Material(
                type: MaterialType.transparency,
                child: Glass(
                  key: const Key('panel-menu'),
                  palette: p,
                  radius: 14,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: ListTile(
                    key: const Key('panel-refresh'),
                    dense: true,
                    leading: const Icon(Icons.refresh, size: 20),
                    title: Text('Aggiorna ${w.title}'),
                    onTap: () => Navigator.of(ctx).pop(true),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (go == true) await widget.services.dashboard.refresh(w.id);
  }

  /// A side column: the widgets from the top, those pinned to the bottom
  /// (music) at the bottom; scrolls when they do not fit.
  Widget _widgetColumn(WidgetSide side, LookPalette p) =>
      ValueListenableBuilder<WidgetLayout>(
        valueListenable: _layout,
        builder: (context, layout, _) => AnimatedBuilder(
          animation: widget.services.dashboard,
          builder: (context, _) {
            final shown = layout.shown(_specs, side);
            Widget one(AuraWidgetSpec w) => MouseRegion(
              cursor: w.open == null
                  ? MouseCursor.defer
                  : SystemMouseCursors.click,
              child: GestureDetector(
                key: Key('home-widget-${w.id}'),
                behavior: HitTestBehavior.deferToChild,
                onTap: w.open == null
                    ? null
                    : () => w.open!(context, widget.services.dashboard, p),
                onSecondaryTapUp: (d) =>
                    _panelMenu(context, w, d.globalPosition, p),
                child: w.build(context, widget.services.dashboard, p),
              ),
            );
            final top = [
              for (final w in shown)
                if (!w.pinBottom) one(w),
            ];
            final bottom = [
              for (final w in shown)
                if (w.pinBottom) one(w),
            ];
            return CustomScrollView(
              slivers: [
                SliverList.list(children: top),
                if (bottom.isNotEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: bottom,
                    ),
                  ),
              ],
            );
          },
        ),
      );

  /// Narrow screens (phone, small window): the widgets in a strip.
  Widget _widgetStrip(LookPalette p) => ValueListenableBuilder<WidgetLayout>(
    valueListenable: _layout,
    builder: (context, layout, _) {
      final shown = layout.shown(_specs, null);
      if (shown.isEmpty) return const SizedBox.shrink();
      // Sized on the screen: cards about three quarters of the width (the
      // next one peeks out) and a fifth of the height, so on any phone they
      // stay whole, with their content scrolling inside.
      final screen = MediaQuery.sizeOf(context);
      final cardW = (screen.width * 0.72).clamp(200.0, 280.0);
      final stripH = (screen.height * 0.2).clamp(130.0, 190.0);
      return SizedBox(
        height: stripH,
        child: AnimatedBuilder(
          animation: widget.services.dashboard,
          // A Row, not a lazy list: at most a handful of widgets, and all of
          // them stay built (their timers and data keep running).
          builder: (context, _) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final w in shown)
                  SizedBox(
                    key: Key('home-widget-${w.id}'),
                    width: cardW,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: GestureDetector(
                        behavior: HitTestBehavior.deferToChild,
                        onTap: w.open == null
                            ? null
                            : () => w.open!(
                                context,
                                widget.services.dashboard,
                                p,
                              ),
                        child: PanelFit(
                          child: w.build(context, widget.services.dashboard, p),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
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
    _loadWidgets();
    unawaited(_startMood());
    _tourTimer = Timer(
      const Duration(seconds: 4),
      () => unawaited(_maybeTour()),
    );
    unawaited(_startWallpaper());
    widget.services.dashboard.ask = _ask;
    unawaited(_loadChat());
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
        // A question asked on the phone, answered here: shown in the chat.
        _brain.absorbed.listen((qa) {
          setState(() {
            _log
              ..add(
                stamped(
                  AuraOutput('› (dal telefono) ${qa.$1}', OutputChannel.silent),
                ),
              )
              ..add(stamped(AuraOutput(qa.$2, OutputChannel.silent)));
          });
          _chatChanged();
          _followChat();
        }),
      )
      ..add(_brain.guestChanges.listen((_) => setState(() {})))
      // "Nuova conversazione" (button, voice or after a full reset).
      ..add(
        _brain.conversationResets.listen((_) {
          _clearChat();
          // After a full reset the memory is empty: the tour again.
          _tourTimer?.cancel();
          _tourTimer = Timer(
            const Duration(seconds: 2),
            () => unawaited(_maybeTour()),
          );
        }),
      )
      ..add(
        _brain.outputs.listen((o) {
          // Urgent things for the wrist only: a guest may see the screen.
          if (o.urgent && _brain.guestMode) return;
          if (_newTurn && !o.proactive) voiceTrace.mark('prima frase');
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
            unawaited(_history.add(t));
            setState(() {
              _newTurn = true;
              _log.add(stamped(AuraOutput('› $t', OutputChannel.silent)));
            });
            _chatChanged();
            _followChat();
          }),
        );
    }
  }

  @override
  void dispose() {
    _saveChat?.cancel();
    _moodTimer?.cancel();
    _tourTimer?.cancel();
    _hueCtl.dispose();
    gameMode.removeListener(_updateMood);
    _layout.dispose();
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

  /// The chat survives a restart: the last messages, in the encrypted
  /// memory.
  static const _chatKey = 'chat:log';
  Timer? _saveChat;

  Future<void> _loadChat() async {
    final raw = await widget.services.memory.recall(_chatKey);
    if (raw == null || !mounted) return;
    try {
      // Older saves are plain texts; newer ones also keep the time.
      // A line saved without its time takes the one before it, so the
      // order of the times stays the order of the chat.
      DateTime? last;
      final old = <AuraOutput>[];
      for (final e in jsonDecode(raw) as List) {
        if (e is! Map) {
          old.add(AuraOutput('$e', OutputChannel.silent));
          continue;
        }
        final at = DateTime.tryParse('${e['at']}') ?? last;
        if (at != null) last = at;
        final o = AuraOutput(
          '${e['t']}',
          OutputChannel.silent,
          proactive: e['p'] == true,
        );
        old.add(at == null ? o : stamped(o, at: at));
      }
      setState(() => _log.insertAll(0, old));
      _followChat();
    } catch (_) {}
  }

  /// "Svuota chat": the screen and the saved chat are emptied; what Aura
  /// knows and the conversation's thread stay.
  void _clearChat() {
    if (!mounted) return;
    setState(() {
      _log.clear();
      _partial = '';
      _newTurn = true;
    });
    _chatChanged();
  }

  void _chatChanged() {
    _saveChat?.cancel();
    _saveChat = Timer(const Duration(seconds: 2), () {
      final keep = _log.length > 60 ? _log.sublist(_log.length - 60) : _log;
      unawaited(
        widget.services.memory.remember(
          _chatKey,
          jsonEncode([
            for (final o in keep)
              {
                't': o.text,
                'at': chatTime[o]?.toIso8601String(),
                if (o.proactive) 'p': true,
              },
          ]),
        ),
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
      _log[_log.length - 1] = stamped(
        AuraOutput('${last.text} ${o.text}', o.channel),
        at: chatTime[last],
      );
    } else {
      _log.add(stamped(o));
    }
    if (!o.proactive) _newTurn = false;
    _chatChanged();
  }

  Future<void> _send() async {
    final text = _input.text;
    _input.clear();
    _inputFocus.requestFocus(); // keep typing without clicking again
    await _ask(text);
  }

  late final _history = CommandHistory(widget.services.brain.memory);

  /// Asks Aura as if typed: the box, the history, the copied-text offer.
  Future<void> _ask(String text) async {
    if (text.trim().isEmpty) return;
    unawaited(_history.add(text));
    _newTurn = true;
    setState(
      () => _log.add(stamped(AuraOutput('› $text', OutputChannel.silent))),
    );
    _chatChanged();
    _followChat();
    await widget.services.voice?.endConversation();
    // Typed questions are timed too ("Tempi e consumi").
    voiceTrace.start('domanda scritta');
    await _brain.handleUtterance(text);
    voiceTrace.mark('risposta completa');
  }

  Future<void> _openWidgets(BuildContext context) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => WidgetsPage(
        store: widget.services.memory,
        specs: _specs,
        layout: _layout,
      ),
    ),
  );

  Future<void> _openSettings(BuildContext context) {
    final services = widget.services;
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsPage(
          brain: _brain,
          store: services.memory,
          models: services.models,
          onVoiceChanged: services.applyVoice,
          wake: services.wake,
          onLookChanged: services.setLook,
          improver: services.improver,
          adaptation: services.brain.adapt,
          homeLink: services.homeLink,
          idleReason: () => services.idleGate?.lastReason,
          onConnectionsChanged: kIsWeb ? null : services.restartSources,
        ),
      ),
    );
  }

  Future<void> _openPrivacy(BuildContext context) async {
    final services = widget.services;
    // "Proteggi la memoria": fingerprint, face or PIN first.
    if (!await AppLock.instance.guardMemory(services.memory)) return;
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PrivacyPage(store: services.memory, brain: services.brain),
      ),
    );
    await _brain.init();
  }

  // ---- Aura's mood --------------------------------------------------

  static const _moodKey = 'mood:on';
  bool _moodOn = true;
  AuraMood _mood = AuraMood.normal;
  Timer? _moodTimer;

  Future<void> _startMood() async {
    _moodOn = await widget.services.memory.recall(_moodKey) != 'false';
    gameMode.addListener(_updateMood);
    _moodTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => _updateMood(),
    );
    _updateMood();
  }

  void _updateMood() {
    final d = widget.services.dashboard;
    final now = DateTime.now();
    final soon = d.alarms.any(
      (a) =>
          !a.timer && a.at.isAfter(now) && a.at.difference(now).inMinutes < 10,
    );
    final m = _moodOn
        ? AuraMood.of(
            now: now,
            focus: d.focusUntil?.call() != null,
            game: gameMode.value,
            urgent: soon,
            rain: RegExp(
              r'pioggia|rovesc|temporal',
            ).hasMatch(d.weatherText?.toLowerCase() ?? ''),
          )
        : AuraMood.normal;
    if (m != _mood && mounted) setState(() => _mood = m);
  }

  // The core's colour glides to the mood's in a few seconds.
  late final _hueCtl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );
  double? _hueFrom, _hueTo;

  double _shownHue(double target) {
    final to = _hueTo;
    if (to == null) {
      _hueFrom = _hueTo = target;
      return target;
    }
    if (target != to) {
      final now = _lerpHue(_hueFrom!, to, _hueCtl.value);
      _hueFrom = now;
      _hueTo = target;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _hueCtl.forward(from: 0),
      );
      return now;
    }
    return _lerpHue(_hueFrom!, to, _hueCtl.value);
  }

  static double _lerpHue(double a, double b, double t) {
    var d = b - a;
    if (d > 0.5) d -= 1;
    if (d < -0.5) d += 1;
    return ((a + d * Curves.easeInOut.transform(t)) % 1 + 1) % 1;
  }

  // ---- Guided tour after a full reset ----------------------------------

  static const _tourKey = 'tour:done';
  Timer? _tourTimer;
  bool _touring = false;

  Future<void> _maybeTour() async {
    final mem = widget.services.memory;
    if (_touring || !mounted) return;
    if (await mem.recall(AuraBrain.meetKey) == null) return;
    if (await mem.recall(_tourKey) != null) return;
    await _tour();
  }

  Future<void> _tour() async {
    if (_touring || !mounted) return;
    _touring = true;
    await openGuidedTour(
      context,
      _palette,
      desktop: widget.services.dashboard.pc != null,
    );
    _touring = false;
    await widget.services.memory.remember(_tourKey, 'true');
  }

  // ---- Aura on the desktop -------------------------------------------

  LiveWallpaper? _wallpaper;

  Future<void> _startWallpaper() async {
    final s = widget.services;
    if (s.dashboard.pc == null) return;
    final w = _wallpaper = LiveWallpaper(
      s.memory,
      scene: () {
        final d = s.dashboard;
        final now = DateTime.now();
        final next = d.agenda
            .where((e) => !e.allDay && e.start.isAfter(now))
            .firstOrNull;
        String two(int v) => v.toString().padLeft(2, '0');
        return WallpaperScene(
          palette: _palette,
          now: now,
          mood: _moodOn ? _mood.label : '',
          weather: d.weatherText?.split(RegExp(r'[.;]')).first.trim(),
          next: next == null
              ? null
              : 'Prossimo: ${two(next.start.hour)}:${two(next.start.minute)} '
                    '${next.title}',
        );
      },
    );
    if (!s.brain.tools.any((t) => t.name == 'sfondo_aura')) {
      s.brain.tools.addAll(w.tools);
    }
    await w.start();
  }

  Future<void> _toggleMood() async {
    _moodOn = !_moodOn;
    await widget.services.memory.remember(_moodKey, '$_moodOn');
    _updateMood();
    if (mounted) setState(() {});
  }

  /// The look in use, for what opens from a shortcut.
  LookPalette _palette = LookPalette.of(AuraLook.prism, 0);

  /// Everything the palette can run: the panels, the pages, the chat, and
  /// common requests Aura carries out with her own tools.
  List<PaletteEntry> _paletteEntries(BuildContext context) {
    final services = widget.services;
    final d = services.dashboard;
    final p = _palette;
    void ask(String t) => unawaited(_ask(t));
    PaletteEntry say(String t, IconData i, String k) => PaletteEntry(
      title: t,
      icon: i,
      keywords: k,
      group: 'Chiedi',
      run: () => ask(t),
    );
    return [
      for (final w in _specs)
        if (w.open != null)
          PaletteEntry(
            title: w.title,
            subtitle: w.description,
            icon: w.icon,
            group: 'Pannelli',
            run: () => unawaited(w.open!(context, d, p)),
          ),
      ...morePanels(context, d, p),
      PaletteEntry(
        title: 'Impostazioni',
        icon: Icons.tune,
        keywords: 'voce cervello aspetto collegamenti',
        group: 'Pagine',
        run: () => unawaited(_openSettings(context)),
      ),
      PaletteEntry(
        title: 'Widget della home',
        icon: Icons.dashboard_customize_outlined,
        keywords: 'pannelli ordina',
        group: 'Pagine',
        run: () => unawaited(_openWidgets(context)),
      ),
      PaletteEntry(
        title: 'I miei dati',
        icon: Icons.shield_outlined,
        keywords: 'privacy memoria esporta reset',
        group: 'Pagine',
        run: () => unawaited(_openPrivacy(context)),
      ),
      PaletteEntry(
        title: 'Apri la chat',
        icon: Icons.open_in_full,
        keywords: 'conversazione messaggi',
        group: 'Chat',
        run: () => unawaited(
          openChatPanel(
            context,
            log: List.of(_log),
            palette: p,
            onClear: _clearChat,
            onNew: _brain.newConversation,
          ),
        ),
      ),
      PaletteEntry(
        title: 'Nuova conversazione',
        icon: Icons.add_comment_outlined,
        group: 'Chat',
        run: _brain.newConversation,
      ),
      PaletteEntry(
        title: 'Svuota la chat',
        icon: Icons.delete_sweep_outlined,
        group: 'Chat',
        run: _clearChat,
      ),
      PaletteEntry(
        title: 'Allenamento colloquio',
        subtitle: 'Faccio io il selezionatore e commento le risposte',
        icon: Icons.work_outline,
        keywords: 'colloquio lavoro intervista prova selezione coach',
        group: 'Voce',
        run: () async {
          final s = await askCoachSetup(context);
          if (s == null) return;
          await _brain.startCoach(s.$1, kind: s.$2, questions: s.$3);
          await _brain.coachFirstQuestion();
          await services.voice?.startFreeTalk();
        },
      ),
      if (services.voice case final v?)
        PaletteEntry(
          title: v.freeTalk
              ? 'Chiudi la chiacchierata'
              : 'Conversazione libera',
          subtitle: v.freeTalk ? '' : 'Parliamo senza dire "Aura" ogni volta',
          icon: Icons.forum_outlined,
          keywords: 'parliamo chiacchiera compagnia conversazione libera',
          group: 'Voce',
          run: () =>
              unawaited(v.freeTalk ? v.endFreeTalk() : v.startFreeTalk()),
        ),
      if (services.voice != null)
        PaletteEntry(
          title: services.micMuted.value
              ? 'Riattiva il microfono'
              : 'Muta il microfono',
          icon: Icons.mic_off,
          keywords: 'silenzio ascolto',
          group: 'Voce',
          run: () => services.setMicMuted(!services.micMuted.value),
        ),
      PaletteEntry(
        title: 'Tour guidato di Aura',
        subtitle: 'Cosa so fare, in un minuto',
        icon: Icons.tour_outlined,
        keywords: 'aiuto guida tour cosa sai fare istruzioni',
        group: 'Aiuto',
        run: () => unawaited(_tour()),
      ),
      if (_wallpaper case final w?)
        PaletteEntry(
          title: w.on.value
              ? 'Sfondo di Aura: spegni'
              : 'Sfondo di Aura sul desktop',
          subtitle: w.on.value
              ? 'Torna il tuo sfondo di prima'
              : 'Il nucleo, il giorno, il meteo e il prossimo impegno, '
                    "aggiornati ogni quarto d'ora",
          icon: Icons.wallpaper,
          keywords: 'sfondo desktop wallpaper schermo',
          group: 'Aspetto',
          run: () => unawaited(w.setOn(!w.on.value)),
        ),
      PaletteEntry(
        title: _moodOn ? 'Umore di Aura: spegni' : 'Umore di Aura: accendi',
        subtitle: _moodOn
            ? 'Ora: ${_mood.label}. Il colore segue quello che succede'
            : 'Il colore resta quello scelto da te',
        icon: Icons.palette_outlined,
        keywords: 'colore orb umore mood aspetto',
        group: 'Aspetto',
        run: () => unawaited(_toggleMood()),
      ),
      if (hasAuraFolder)
        PaletteEntry(
          title: 'Cartella di Aura (esportazioni e log)',
          icon: Icons.folder_open,
          group: 'Pagine',
          run: () => unawaited(openAuraFolder()),
        ),
      say('Cosa c\'è sul mio schermo?', Icons.screen_search_desktop, 'leggi'),
      say('Riassumi la pagina aperta nel browser', Icons.article, 'web'),
      say('Le notizie di oggi', Icons.newspaper, 'giornale titoli'),
      say('Come sta il PC?', Icons.memory, 'temperatura stato'),
      say('Concentrazione per 25 minuti', Icons.center_focus_strong, 'focus'),
      say('Riordina la cartella Download', Icons.cleaning_services, 'pulizia'),
      say('Blocca il PC', Icons.lock_outline, 'schermo'),
      say('Cosa ho copiato di recente?', Icons.content_paste, 'appunti'),
      say('Come funzioni?', Icons.help_outline, 'aiuto funzioni'),
    ];
  }

  void _openPalette(BuildContext context) => unawaited(
    showCommandPalette(
      context,
      palette: _palette,
      entries: _paletteEntries(context),
      onAsk: (t) => unawaited(_ask(t)),
    ),
  );

  /// Esc, or the stop button: Aura stops talking at once.
  Future<void> _hush() async {
    await _brain.interrupt();
    await widget.services.voice?.endConversation();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          unawaited(_hush()),
      const SingleActivator(LogicalKeyboardKey.space, control: true): () =>
          _openPalette(context),
    },
    child: Stack(
      fit: StackFit.expand,
      children: [
        AnimatedBuilder(
          animation: _hueCtl,
          builder: (context, _) => _build(context),
        ),
        if (widget.services.voice case final v?)
          FreeTalkPill(voice: v, palette: _palette),
      ],
    ),
  );

  Widget _build(BuildContext context) {
    final services = widget.services;
    return ValueListenableBuilder<(AuraLook, double)>(
      valueListenable: services.look,
      builder: (context, look, _) {
        look = (look.$1, _shownHue(_mood.hueFor(look.$1, look.$2)));
        final palette = LookPalette.of(look.$1, look.$2);
        _palette = palette;
        return LayoutBuilder(
          builder: (context, box) {
            // Dashboard with side panels on a wide window; core and chat
            // stacked on a narrow one.
            final wide = box.maxWidth >= 1100 && box.maxHeight >= 620;
            return Scaffold(
              backgroundColor: const Color(0xFF03040A),
              // One shared backdrop pass for every glass panel.
              body: BackdropGroup(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Screen readers hear what Aura is doing.
                    Semantics(
                      label: 'Aura',
                      value: switch (_phase) {
                        AuraPhase.listening => 'ti ascolta',
                        AuraPhase.thinking => 'sta pensando',
                        AuraPhase.speaking => 'sta parlando',
                        _ => 'a riposo',
                      },
                      liveRegion: true,
                      child: AuraStage(
                        look: look.$1,
                        hue: look.$2,
                        phase: _phase,
                        core: (size) => wide
                            ? (
                                center: Offset(
                                  size.width / 2,
                                  size.height * 0.40,
                                ),
                                scale: _min(
                                  size.height * 0.92,
                                  size.width * 0.5,
                                ),
                              )
                            : (
                                center: Offset(
                                  size.width / 2,
                                  size.height * 0.27,
                                ),
                                scale: _min(
                                  size.height * 0.62,
                                  size.width * 0.95,
                                ),
                              ),
                      ),
                    ),
                    SafeArea(
                      child: wide
                          ? _wideLayout(context, box, palette, look.$1)
                          : _narrowLayout(context, palette, look.$1),
                    ),
                  ],
                ),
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
          child: _widgetColumn(WidgetSide.left, palette),
        ),
        Positioned(
          right: 32,
          top: 96,
          width: side,
          bottom: 24,
          child: _widgetColumn(WidgetSide.right, palette),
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
          if (box.maxHeight >= 560) _widgetStrip(palette),
          Expanded(child: _chat(palette)),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, LookPalette palette, AuraLook look) {
    final services = widget.services;
    final title = Column(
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
        if (_brain.guestMode)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: ActionChip(
              key: const Key('guest-chip'),
              avatar: const Icon(Icons.person_outline, size: 16),
              label: const Text('Modalità ospite · tocca per uscire'),
              onPressed: () => setState(() => _brain.setGuestMode(false)),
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
    );
    final buttons = Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (services.voice != null)
          ValueListenableBuilder<bool>(
            valueListenable: services.micMuted,
            builder: (context, muted, _) => IconButton(
              key: const Key('mute'),
              tooltip: muted ? 'Riattiva il microfono' : 'Muta il microfono',
              onPressed: () => services.setMicMuted(!muted),
              icon: Icon(
                muted ? Icons.mic_off : Icons.mic_none,
                color: muted ? Colors.redAccent : null,
              ),
            ),
          ),
        IconButton(
          key: const Key('widgets'),
          tooltip: 'Widget',
          onPressed: () => _openWidgets(context),
          icon: const Icon(Icons.dashboard_customize_outlined),
        ),
        IconButton(
          key: const Key('settings'),
          tooltip: 'Impostazioni',
          onPressed: () => _openSettings(context),
          icon: const Icon(Icons.tune),
        ),
        IconButton(
          key: const Key('privacy'),
          tooltip: 'I miei dati',
          onPressed: () => _openPrivacy(context),
          icon: const Icon(Icons.shield_outlined),
        ),
        const SizedBox(width: 8),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        // A phone: the buttons on their own line, so nothing is squeezed.
        if (box.maxWidth < 600) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(alignment: Alignment.centerRight, child: buttons),
              title,
            ],
          );
        }
        return Row(
          children: [
            const SizedBox(width: 200),
            Expanded(child: title),
            SizedBox(width: 200, child: buttons),
          ],
        );
      },
    );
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
            child: _HoverScrollbar(
              controller: _scroll,
              child: SelectionArea(
                child: ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(12, 24, 12, 8),
                  itemCount: _log.length,
                  itemBuilder: (_, i) =>
                      ChatBubble(output: _log[i], palette: palette),
                ),
              ),
            ),
          ),
        ),
        if (widget.services.features?.copiedOffer case final offer?)
          ValueListenableBuilder(
            valueListenable: offer,
            builder: (_, text, _) => text == null
                ? const SizedBox.shrink()
                : Padding(
                    key: const Key('copied-offer'),
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
                    child: Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Icon(Icons.content_paste, size: 16),
                        const Text(
                          'Hai copiato un testo lungo:',
                          style: TextStyle(color: Colors.white70),
                        ),
                        ActionChip(
                          key: const Key('copied-summary'),
                          label: const Text('Riassumilo'),
                          onPressed: () {
                            offer.value = null;
                            _ask('Riassumi il testo copiato');
                          },
                        ),
                        ActionChip(
                          key: const Key('copied-translate'),
                          label: const Text('Traducilo'),
                          onPressed: () {
                            offer.value = null;
                            _ask(
                              'Traduci il testo copiato (in italiano, o in '
                              'inglese se è già in italiano)',
                            );
                          },
                        ),
                        IconButton(
                          tooltip: 'Lascia stare',
                          iconSize: 16,
                          icon: const Icon(Icons.close),
                          onPressed: () => offer.value = null,
                        ),
                      ],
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
              IconButton(
                key: const Key('history-open'),
                tooltip: 'Richieste recenti',
                icon: const Icon(Icons.history),
                onPressed: () => showCommandHistory(
                  context,
                  history: _history,
                  palette: palette,
                  onPick: _ask,
                ),
              ),
              IconButton(
                key: const Key('chat-open'),
                tooltip: 'Apri la chat',
                onPressed: () => openChatPanel(
                  context,
                  log: List.of(_log),
                  palette: palette,
                  onClear: _clearChat,
                  onNew: _brain.newConversation,
                ),
                icon: const Icon(Icons.open_in_full),
              ),
              IconButton(
                key: const Key('chat-new'),
                tooltip: 'Nuova conversazione',
                onPressed: _brain.newConversation,
                icon: const Icon(Icons.add_comment_outlined),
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
              if (_phase == AuraPhase.speaking || _phase == AuraPhase.thinking)
                IconButton(
                  key: const Key('hush'),
                  tooltip: 'Zitta (Esc)',
                  onPressed: _hush,
                  icon: const Icon(Icons.stop_circle_outlined),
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

/// The chat's scrollbar shows only while the mouse is over the chat, not
/// each time a new message scrolls it.
class _HoverScrollbar extends StatefulWidget {
  const _HoverScrollbar({required this.controller, required this.child});
  final ScrollController controller;
  final Widget child;

  @override
  State<_HoverScrollbar> createState() => _HoverScrollbarState();
}

class _HoverScrollbarState extends State<_HoverScrollbar> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final plain = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: widget.child,
    );
    // Same tree with or without the mouse, so the list keeps its place:
    // away from it the thumb is just transparent.
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: ScrollbarTheme(
        data: ScrollbarTheme.of(context).copyWith(
          thumbColor: WidgetStatePropertyAll(
            _hover ? Colors.white.withValues(alpha: 0.35) : Colors.transparent,
          ),
        ),
        child: Scrollbar(
          controller: widget.controller,
          thumbVisibility: _hover,
          child: plain,
        ),
      ),
    );
  }
}
