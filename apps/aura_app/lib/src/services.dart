/// Composition root. The only place that knows which adapter runs on which
/// platform. Adding desktop or web = adding adapters here, nothing else.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:aura_cloud/aura_cloud.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import 'adapters/speaker_id.dart';
import 'adapters/trimmed_tools.dart';
import 'features/auto_backup.dart';
import 'adapters/audio_devices.dart';
import 'adapters/aura_wake_word.dart'
    if (dart.library.js_interop) 'adapters/aura_wake_word_web.dart';
import 'adapters/device_context.dart';
import 'adapters/encrypted_memory.dart';
import 'adapters/kokoro_tts.dart';
import 'adapters/local_llm.dart';
import 'prism/glass.dart';
import 'adapters/browser_bridge.dart';
import 'adapters/claude_key.dart';
import 'adapters/store.dart';
import 'adapters/updater.dart';
import 'adapters/crash_guard.dart';
import 'adapters/model_store.dart';
import 'adapters/desktop_actions.dart';
import 'adapters/pc_monitor.dart';
import 'adapters/pc_tools.dart';
import 'adapters/routines.dart';
import 'adapters/home_assistant.dart';
import 'adapters/ics_calendar.dart';
import 'adapters/imap_mail.dart';
import 'adapters/weather.dart';
import 'prism/dashboard.dart';
import 'adapters/autostart.dart';
import 'adapters/calculator.dart';
import 'adapters/connections.dart';
import 'adapters/pc_hardware.dart';
import 'adapters/phone_actions.dart';
import 'adapters/phone_reader.dart';
import 'adapters/quick_replies.dart';
import 'adapters/receipt_reader.dart';
import 'adapters/self_help.dart';
import 'adapters/media_bridge.dart';
import 'adapters/spotify.dart';
import 'adapters/wifi.dart';
import 'adapters/dictation_key.dart';
import 'adapters/live_subtitles.dart';
import 'adapters/traffic.dart';
import 'adapters/travel_watch.dart';
import 'adapters/voice_docs_files.dart';
import 'adapters/native_speech.dart';
import 'adapters/offline_stt.dart';
import 'adapters/sherpa_wake_word.dart';
import 'adapters/watch_bridge.dart';
import 'adapters/home_link_net.dart';
import 'features/pc_features.dart';
import 'improve/local_tuning.dart';
import 'improve/model_upgrade.dart';
import 'improve/pc_idle_gate.dart';

/// Android thermal status: 0 fine, 1 light, 2 moderate, 3 severe, 4+
/// critical. 0 where unknown.
Future<int> thermalStatus() async {
  if (defaultTargetPlatform != TargetPlatform.android) return 0;
  try {
    return await const MethodChannel(
          'aura/thermal',
        ).invokeMethod<int>('status') ??
        0;
  } catch (_) {
    return 0;
  }
}

/// Gateway URL passed at build time: --dart-define=AURA_GATEWAY=https://...
const _gateway = String.fromEnvironment('AURA_GATEWAY');

/// Test token until subscriptions (M6): --dart-define=AURA_TOKEN=...
const _token = String.fromEnvironment('AURA_TOKEN', defaultValue: 'dev');

bool get _desktop =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux);

bool get _mobile =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

class AuraServices {
  AuraServices._(
    this.brain,
    this.voice,
    this.contextSources, {
    this.models,
    this.tts,
    this.stt,
    this.systemTts,
    this.systemStt,
    this.llm,
    this.cloudLlm,
    this.wake,
    EarbudButtonSource? button,
    Dashboard? dashboard,
    this.features,
  }) : _button = button,
       dashboard = dashboard ?? Dashboard();

  // --- Home link: the phone thinks with the PC at home --------------------

  HomeLinkServer? _homeServer;

  /// The browser extension's door (PC only, 127.0.0.1).
  BrowserBridge? browserBridge;
  Timer? _updateTimer;

  Future<void> _checkUpdates() async {
    try {
      final u = Updater.instance;
      final before = u.info?.version;
      final found = await u.check();
      if (found == null || found.version == before) return;
      await brain.onSignal(
        ContextSignal(
          kind: SignalKind.custom,
          at: DateTime.now(),
          summary: Updater.canInstall
              ? 'È uscita la versione ${found.version} di Aura: la scarico e '
                    'la installo da sola'
              : 'È uscita la versione ${found.version} di Aura: la trovi in '
                    'Impostazioni',
          urgency: 0.3,
        ),
      );
      if (Updater.canInstall) await u.download();
    } catch (_) {}
  }

  final _homeConnector = HomeLinkConnector(gateway: _gateway);
  late final HomeLinkClient _homeClient = HomeLinkClient(
    connect: _homeConnector.connect,
    code: () async => (await HomeLinkNet.saved())?['code'],
    onAddresses: (a) => unawaited(_homeConnector.rememberAddresses(a)),
  );

  /// For the settings: PC side on desktop, phone side on phones.
  HomeLinkControl? get homeLink => _desktop && !kIsWeb
      ? HomeLinkControl.pc(enable: _setHomeServer)
      : _mobile
      ? HomeLinkControl.phone(
          pair: (code) async {
            await HomeLinkNet.save(
              code == null ? null : {'code': LinkCipher.normalize(code)},
            );
            _homeConnector.reset();
            await applyVoice(await AuraSettings.load(memory));
          },
          probe: () async {
            _homeConnector.reset();
            final name = await _homeClient.probe();
            return switch (_homeConnector.route) {
              'remoto' => '$name (da fuori casa, rete privata)',
              'ponte' => '$name (da fuori casa, tramite ponte cifrato)',
              _ => name,
            };
          },
        )
      : null;

  Timer? _pcSync;
  StreamSubscription<String>? _pcCommands;

  /// PC: "trova il telefono" rings the phone over the home link.
  late final AuraTool findPhoneTool = FunctionTool(
    name: 'trova_telefono',
    description:
        'Fa squillare forte il telefono dell\'utente, anche se è '
        'in silenzioso ("dov\'è il mio telefono?", "fai suonare il '
        'telefono", "smetti di suonare").',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'stop': {
          'type': 'boolean',
          'description': 'true per farlo smettere di suonare',
        },
      },
    },
    run: (i) async {
      final server = _homeServer;
      if (server == null) {
        return 'il collegamento col telefono è spento: si accende in '
            'Impostazioni › Cervello › Cervello per il telefono';
      }
      final n = await server.host.push(
        i['stop'] == true ? 'ring-stop' : 'ring',
      );
      if (n == 0) {
        return 'il telefono non è collegato adesso (fuori dalla Wi-Fi di casa '
            'o con Aura chiusa); prova dall\'orologio';
      }
      return i['stop'] == true
          ? 'fatto, ha smesso'
          : 'il telefono sta squillando';
    },
  );

  /// Phone: picks up the conversation from the PC at home and exchanges
  /// the shared lists. Quietly does nothing away from home or unpaired.
  Future<void> _syncWithPc() async {
    try {
      if ((await HomeLinkNet.saved())?['code'] == null) return;
      final turns = await _homeClient.recent();
      brain.absorbTurns(turns);
      // The voice print travels too: recorded on the PC, the phone also
      // ignores the TV.
      await SpeakerId.share(memory);
      final merged = await _homeClient.sync(await SharedSync.mine(memory));
      await SharedSync.merge(memory, merged);
      if (await SpeakerId.adopt(memory)) unawaited(_voicePrintArrived());
    } catch (_) {}
  }

  /// The user's voice print came from the PC: the phone needs the model
  /// that compares voices, and the offline recognizer that uses it.
  Future<void> _voicePrintArrived() async {
    final m = models;
    if (m == null) return;
    try {
      if (!await m.isReady(SpeechModel.speakerId)) {
        await m.install(SpeechModel.speakerId).drain<void>();
      }
    } catch (_) {
      return;
    }
    final s = await AuraSettings.load(memory);
    if (s.listen == ListenEngine.offline) {
      // Already in use: it reads the new print at the next phrase.
      return;
    }
    brain.notice(
      'Ho la tua impronta vocale dal PC. Per ignorare la TV anche qui, in '
      "Impostazioni scegli l'ascolto senza internet.",
    );
  }

  Future<String?> _setHomeServer(bool on) async {
    if (!on) {
      await _homeServer?.stop();
      _homeServer = null;
      await HomeLinkNet.save(null);
      return null;
    }
    final saved = await HomeLinkNet.saved();
    final code = saved?['code'] ?? LinkCipher.newCode();
    await HomeLinkNet.save({...?saved, 'code': code, 'on': 'true'});
    final brain = llm;
    if (brain == null) return code;
    final server = _homeServer ??= HomeLinkServer(
      HomeLinkHost(
        brain: () => brain.current,
        name: Platform.environment['COMPUTERNAME'] ?? 'PC di casa',
        // What is said on the phone goes on here, and lists are shared.
        onPhoneTurn: this.brain.absorb,
        recent: () => this.brain.history,
        syncShared: (phone) async {
          await SpeakerId.share(memory);
          final out = await SharedSync.merge(memory, phone);
          await SpeakerId.adopt(memory);
          return out;
        },
        addresses: HomeLinkNet.addresses,
      ),
      gateway: _gateway,
    );
    await server.start(code);
    unawaited(HomeLinkNet.openFirewall());
    return code;
  }

  /// The 0.8.0 PC functions (Windows only).
  final PcFeatures? features;

  /// Live data for the home panels.
  final Dashboard dashboard;

  /// The home look and its hue turn, from the settings.
  final look = ValueNotifier<(AuraLook, double)>((AuraLook.prism, 0));

  Future<void> setLook(AuraLook look, double hue) async {
    this.look.value = (look, hue);
  }

  /// Aura's own wake word detector (voice training); null in tests and web.
  final AuraWakeWord? wake;

  final EarbudButtonSource? _button;
  StreamSubscription<void>? _doubleTapSub;

  MemoryStore get memory => brain.memory!;
  final AuraBrain brain;

  /// Null where no voice adapters exist yet (tests, desktop for now).
  final VoiceController? voice;
  final List<ContextSource> contextSources;

  /// On-device models (null in tests and on web).
  final ModelStore? models;

  /// Engines in use, switched by [applyVoice].
  final SwitchableTextToSpeech? tts;
  final SwitchableSpeechToText? stt;
  final TextToSpeech? systemTts;
  final SpeechToText? systemStt;

  /// The brain in use (cloud, on-device, or cloud with on-device backup),
  /// switched by [applyVoice]. Null in tests.
  final SwitchableLlmClient? llm;

  /// The cloud model, or the demo stand-in when no gateway is configured.
  final LlmClient? cloudLlm;
  LocalLlmClient? _localLlm;
  LlmClient? _online;
  String _onlineSig = '';

  /// Self-improvement while the PC rests (desktop only; null elsewhere).
  SelfImprover? improver;
  PcIdleGate? idleGate;
  StreamSubscription<AuraPhase>? _phaseSub;
  Timer? _ticker;

  /// The microphone switch on the home screen: muted, Aura hears nothing
  /// (not even "Aura") until it is turned back on. Remembered.
  final micMuted = ValueNotifier<bool>(false);
  static const _mutedKey = 'setting:mic_muted';

  Future<void> setMicMuted(bool muted) async {
    micMuted.value = muted;
    await memory.remember(_mutedKey, '$muted');
    if (muted) {
      await brain.interrupt();
      await voice?.stop();
      // Really let go of the microphone: when it is shared with the
      // offline recognizer, stop() alone keeps it open (Android then still
      // shows it in use), and the screen-off listening service holds it too.
      await wake?.close();
      if (_android) await _listenService('stop');
    } else {
      try {
        await voice?.start();
        if (_android && await AudioRecorder().hasPermission(request: false)) {
          await _listenService('start');
        }
      } catch (e) {
        // No microphone (unplugged, or a PC without one): the switch still
        // works, the typed chat too.
        debugPrint('Microfono non disponibile: $e');
      }
    }
  }

  KokoroTextToSpeech? _auraTts;
  OfflineSpeechToText? _offlineStt;
  final _subs = <StreamSubscription<Object?>>[];

  /// Production wiring for the current platform.
  static Future<AuraServices> forPlatform() async {
    final systemTts = _systemTts();
    final tts = SwitchableTextToSpeech(systemTts);
    final cloudLlm = _cloudLlm();
    final llm = SwitchableLlmClient(cloudLlm);
    final brain = _brain(tts: tts, llm: llm);
    brain.life
      ?..findPlace = Weather().coords
      ..whereAmI = _mobile ? _whereAmI : null
      ..currentWifi = _desktop ? WifiName.current : null;
    final models = ModelStore();
    if (_desktop) {
      // PC: same wake word and loop; Linux has no system recognizer, so
      // listening needs the offline model there (downloaded from settings).
      final systemStt = defaultTargetPlatform == TargetPlatform.linux
          ? const NoSpeechToText()
          : NativeSpeechToText();
      final stt = SwitchableSpeechToText(systemStt);
      final wake = AuraWakeWord();
      brain.tools.addAll(DesktopActions().tools);
      brain.tools.add(Calculator.tool);
      // A PC talks through its speakers: Aura answers aloud by default
      // ("parla piano" / "solo testo" still turn it off).
      brain.estimator.set(brain.state.copyWith(speakerAllowed: true));
      final windows = defaultTargetPlatform == TargetPlatform.windows;
      IcsCalendar? calendar;
      ImapMail? mail;
      Dashboard? dashboard;
      PcFeatures? features;
      VoiceController? voiceRef;
      AuraServices? selfRef;
      if (windows) {
        final pc = PcTools();
        final routines = Routines(
          brain.memory!,
          () => brain.tools,
          quiet: (on) async {
            await Routines.setWindowsNotifications(!on);
            await brain.onSignal(
              ContextSignal(
                kind: SignalKind.custom,
                at: DateTime.now(),
                summary: on ? 'Non disturbare attivo' : 'Non disturbare spento',
                data: {'busy': on ? 'in modalità non disturbare' : null},
                sensitivity: Sensitivity.low,
                source: 'pc',
              ),
            );
          },
        );
        calendar = IcsCalendar(
          travel: Weather().travelMinutes,
          weatherNote: Weather().planNote,
          about: (title) async {
            final r = await brain.life?.searchMemory(title);
            if (r == null ||
                r.startsWith('non trovo') ||
                r.startsWith('dimmi')) {
              return null;
            }
            return 'Per prepararti, ricordo: ${r.split(' | ').take(2).join('; ')}.';
          },
        );
        calendar.memory = brain.memory;
        mail = ImapMail();
        // Good morning with real data: weather, today's agenda, new email.
        brain.briefingFacts = () async {
          final byName = {for (final t in brain.tools) t.name: t};
          final parts = <String>[];
          for (final (name, input) in [
            ('meteo', <String, Object?>{}),
            ('agenda', <String, Object?>{'quando': 'oggi'}),
            ('email_non_lette', <String, Object?>{}),
          ]) {
            final out = await byName[name]
                ?.run(input)
                .timeout(const Duration(seconds: 20), onTimeout: () => '');
            if (out != null &&
                out.isNotEmpty &&
                !out.contains('non disponibil') &&
                !out.contains('non so in che città')) {
              parts.add('$name: $out');
            }
          }
          return parts.join('; ');
        };
        final weather = Weather();
        dashboard =
            Dashboard(calendar: calendar, mail: mail, weather: weather, pc: pc)
              ..media = MediaBridge.supported ? MediaBridge() : null
              ..spotify = Spotify()
              ..routines = routines;
        features = PcFeatures(brain: brain, pc: pc, voice: () => voiceRef)
          ..onSelfHeavy = () async {
            final me = selfRef;
            if (me == null || brain.phase != AuraPhase.idle) return;
            // Unloads the engine; it loads again at the next question.
            await me._localLlm?.dispose();
          }
          ..onGameMode = (on) async {
            glassBlur.value = !on;
            // The brain reloads at the next question: on the processor
            // while a game runs, back on the card afterwards.
            await selfRef?._localLlm?.dispose();
          };
        routines.onAutoRun = (name, r) =>
            brain.notice('Routine "$name" partita da sola: $r');
        routines.startClock();
        brain.tools.addAll([
          if (brain.memory != null)
            voiceDocsFor(brain.memory!, openOnPc: pc.openPath).tool,
          ...features.tools,
          ...pc.tools,
          ...routines.tools,
          ...HomeAssistant().tools,
          ...calendar.tools,
          ...mail.tools,
          ...weather.tools,
          ...Traffic().tools,
          ...const SelfHelp().tools,
        ]);
        final cal = calendar;
        brain.busyIn = (from, to) async => [
          for (final e in await cal.events(from, to))
            if (!e.allDay) (e.start, e.end, e.title),
        ];
      }
      final voice = VoiceController(
        brain: brain,
        stt: stt,
        wakeWord: FallbackWakeWord(wake, SherpaWakeWord()),
      );
      voiceRef = voice;
      return selfRef = AuraServices._(
        brain,
        voice,
        [
          BatterySource(),
          if (windows) PcMonitor(),
          ?calendar,
          if (mail != null)
            MailWatcher(
              mail,
              onMail: brain.emailArrived,
              onParcel: (s, t) async => brain.life?.parcelFromMail(s, t),
            ),
        ],
        models: models,
        tts: tts,
        stt: stt,
        systemTts: systemTts,
        systemStt: systemStt,
        llm: llm,
        cloudLlm: cloudLlm,
        wake: wake,
        dashboard: dashboard,
        features: features,
      );
    }
    if (kIsWeb) {
      // Browser: no wake word and no downloadable models; the mic button
      // uses the browser's recognizer (in Chrome audio goes to Google, the
      // privacy page says so). Memory is still encrypted, in localStorage.
      final systemStt = NativeSpeechToText();
      final voice = VoiceController(brain: brain, stt: systemStt);
      return AuraServices._(
        brain,
        voice,
        const [],
        tts: tts,
        systemTts: systemTts,
        systemStt: systemStt,
      );
    }
    final button = await EarbudButtonSource.init();
    final watch = WatchBridge()..attach(brain);
    if (defaultTargetPlatform == TargetPlatform.android) {
      brain.tools.addAll(PhoneActions.tools);
      // Chat messages answered from the wrist with Aura's suggestion.
      QuickReplies(brain, watch).start();
    }
    // Email (app password, IMAP over TLS), the home and the weather work
    // on the phone too: same encrypted connections as on the PC.
    final phoneMail = ImapMail();
    brain.tools.add(PhoneReader(brain).tool);
    brain.tools.add(ReceiptReader().tool);
    if (brain.memory != null) brain.tools.add(voiceDocsFor(brain.memory!).tool);
    brain.tools.addAll([
      ...phoneMail.tools,
      ...HomeAssistant().tools,
      ...Weather().tools,
      ...Traffic().tools,
      ...const SelfHelp().tools,
    ]);
    final systemStt = NativeSpeechToText();
    final stt = SwitchableSpeechToText(systemStt);
    final wake = AuraWakeWord();
    final voice = VoiceController(
      brain: brain,
      stt: stt,
      wakeWord: FallbackWakeWord(wake, SherpaWakeWord()),
      buttons: [?button, watch],
    );
    return AuraServices._(
      brain,
      voice,
      [
        AudioRouteSource(),
        CalendarSource(),
        BatterySource(),
        MotionSource(),
        HealthSource(),
        AndroidNotificationSource(),
        MailWatcher(
          phoneMail,
          onMail: brain.emailArrived,
          onParcel: (s, t) async => brain.life?.parcelFromMail(s, t),
        ),
      ],
      models: models,
      tts: tts,
      stt: stt,
      systemTts: systemTts,
      systemStt: systemStt,
      llm: llm,
      cloudLlm: cloudLlm,
      wake: wake,
      button: button,
    );
  }

  /// The phone's position for reminders tied to a place: only when the
  /// user already allowed it (never asks from here), coarse is enough.
  static Future<(double, double)?> _whereAmI() async {
    try {
      final p = await Geolocator.checkPermission();
      if (p != LocationPermission.always &&
          p != LocationPermission.whileInUse) {
        return null;
      }
      final pos =
          await Geolocator.getLastKnownPosition() ??
          await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.low,
              timeLimit: Duration(seconds: 20),
            ),
          );
      return (pos.latitude, pos.longitude);
    } catch (_) {
      return null;
    }
  }

  static TextToSpeech _systemTts() =>
      kIsWeb ||
          _mobile ||
          (_desktop && defaultTargetPlatform != TargetPlatform.linux)
      ? NativeTextToSpeech()
      : RecordingTts();

  /// Routes speech and thinking to the engines chosen in settings, falling
  /// back to the system/cloud ones while a model is not downloaded.
  Future<void> applyVoice(AuraSettings s) async {
    final m = models;
    if (m == null) return;
    final brainLlm = llm;
    // The user's own online brain (settings: Claude or any compatible
    // provider) is the real cloud until the gateway exists; without either,
    // the cloud is the demo stand-in.
    final conf = await ClaudeKey.config();
    final sig =
        '${jsonEncode(conf.toJson())}|${await ClaudeKey.ready()}|'
        '${[for (final id in ClaudeKey.freeOrder) await ClaudeKey.keyFor(id) != null]}';
    if (sig != _onlineSig) {
      _onlineSig = sig;
      _online = await ClaudeKey.chain();
    }
    final claude = _online;
    final realCloud = _gateway.isNotEmpty || claude != null;
    final rawCloud = _gateway.isEmpty ? (claude ?? cloudLlm) : cloudLlm;
    // Only the tools the question hints at: a free daily budget lasts.
    final cloud = rawCloud == null ? null : TrimmedToolsLlm(rawCloud);
    brain.briefings = realCloud;
    if (brainLlm != null && cloud != null) {
      final model = await _brainModel(s, m);
      if (model != null) {
        final eyes = await memory.recall(visionKey) != 'off';
        if (_localLlm?.model.id != model.id || _localLlm?.eyesOn != eyes) {
          await _localLlm?.dispose();
          _localLlm = null;
        }
        final local = _localLlm ??=
            LocalLlmClient(
                m,
                model: model,
                mobile: _mobile,
                thermal: _mobile ? thermalStatus : null,
                gpu: _desktop && (await PcHardware.detect()).usableGpu,
              )
              ..vramBytes = (await PcHardware.detect()).vramBytes
              ..gpuIndex = (await PcHardware.detect()).gpuIndex
              ..eyesOn = eyes;
        // The tuning the self-improvement found best on the user's requests.
        final tuned = await memory.recall(TuneJob.key);
        if (tuned != null && LocalLlmClient.variants.contains(tuned)) {
          local.variant = tuned;
        }
        // With a real cloud, the on-device model is the backup when the
        // network or the gateway is down; without one it does all the work.
        final usual = realCloud ? FallbackLlmClient(cloud, local) : local;
        // Phone paired with the PC at home: the PC thinks first (fast and
        // free); away from home the usual brains answer at once.
        brainLlm.use(await _withHome(usual));
        // Claude saves facts with a tool; the on-device brain learns them in
        // a quiet pass after each exchange.
        // Phones skip it: a second pass after each answer costs heat and
        // battery there.
        brain.autoLearn = !realCloud && !_mobile;
        // PC: the local model has the tools (weather, agenda, email), so it
        // can make the morning and evening summaries too.
        if (_desktop) brain.briefings = true;
        // A failed warm-up is retried on the first question, which then
        // explains the error aloud: never fall back to the demo silently.
        unawaited(local.warmUp().catchError((Object e) => local.lastError = e));
      } else {
        brain.autoLearn = false;
        brainLlm.use(await _withHome(cloud));
        final local = _localLlm;
        _localLlm = null;
        await local?.dispose();
      }
    }
    // Aura's own loudness, for every voice she may use.
    _volume = s.voiceVolume;
    _applyVolume();
    brain.onIrony = (step) async {
      final cur = await AuraSettings.load(memory);
      final next = cur.copyWith(irony: (cur.irony + step).clamp(0.0, 1.0));
      await next.save(memory);
      next.applyTo(brain);
      return next.irony;
    };
    brain.onVoiceVolume = (step) async {
      final cur = await AuraSettings.load(memory);
      final next = cur.copyWith(voiceVolume: cur.voiceVolume + step);
      await next.save(memory);
      _volume = next.voiceVolume;
      _applyVolume();
      return next.voiceVolume;
    };
    // Language: answers, recognizer and voices follow it (screens stay
    // in Italian). The classic voice reads only Italian.
    voice?.locale = s.language.locale;
    final sysVoice = systemTts;
    if (sysVoice is NativeTextToSpeech) sysVoice.language = s.language.locale;
    if (tts != null && systemTts != null) {
      final neural =
          s.voice == VoiceEngine.neural &&
          await m.isReady(SpeechModel.neuralVoice) &&
          !await CrashGuard.isOff(KokoroTextToSpeech.neuralStep);
      if (neural ||
          (s.voice != VoiceEngine.system &&
              s.language == AuraLanguage.it &&
              await m.isReady(SpeechModel.auraVoice))) {
        if (_auraTts != null && _auraTts!.neural != neural) {
          final old = _auraTts!;
          _auraTts = null;
          unawaited(old.dispose());
        }
        final k = _auraTts ??= KokoroTextToSpeech(
          m,
          neural: neural,
          // A touch quicker on a PC: Kokoro's Italian is a bit solemn.
          speed: neural ? 1.0 : (_desktop ? 1.06 : 1.0),
          // Whole sentences keep the intonation; phones split the first
          // one at a comma to start talking sooner.
          splitFirst: !_desktop,
        )..volume = _nightVolume;
        k.language = s.language.name;
        // If Aura's voice fails or stalls, the system voice says it instead
        // and the reason shows on screen: never silence.
        await tts!.use(
          FallbackTextToSpeech(
            k,
            systemTts!,
            onError: (e) => brain.notice(
              'La mia voce non è partita ($e): uso quella del telefono.',
            ),
          ),
        );
        unawaited(
          k.warmUp().catchError((Object e) {
            brain.notice(
              'La mia voce non si carica ($e): uso quella del telefono.',
            );
            return tts!.use(systemTts!);
          }),
        );
      } else {
        await tts!.use(systemTts!);
      }
    }
    if (stt != null && systemStt != null) {
      if (s.listen == ListenEngine.offline &&
          await m.isReady(SpeechModel.offlineListening)) {
        final o = _offlineStt ??= OfflineSpeechToText(m, shared: wake);
        wake?.shareMic = true;
        await stt!.use(o);
        // Family voices: who spoke, for their own memories.
        brain.takeSpeaker = o.takeSpeaker;
        unawaited(o.warmUp().catchError((Object _) => stt!.use(systemStt!)));
      } else {
        // The system recognizer opens the microphone itself.
        wake?.shareMic = false;
        brain.takeSpeaker = null;
        await stt!.use(systemStt!);
      }
    }
  }

  /// Test / demo wiring with injectable fakes.
  factory AuraServices.create({
    LlmClient? llm,
    TextToSpeech? tts,
    SpeechToText? stt,
  }) {
    final brain = _brain(
      llm: llm,
      tts: tts ?? RecordingTts(),
      memory: InMemoryStore(),
    );
    final voice = stt == null ? null : VoiceController(brain: brain, stt: stt);
    return AuraServices._(brain, voice, const []);
  }

  static LlmClient _cloudLlm() => _gateway.isEmpty
      ? FakeLlm(
          reply: (_) =>
              'Il mio cervello in cloud non è ancora collegato. '
              'Scarica il cervello offline dalle impostazioni e ti rispondo davvero.',
        )
      : GatewayLlmClient(
          baseUrl: Uri.parse(_gateway),
          // Milestone 3: real subscription session token.
          tokenProvider: () async => _token,
        );

  static AuraBrain _brain({
    LlmClient? llm,
    TextToSpeech? tts,
    MemoryStore? memory,
  }) => AuraBrain(
    llm: llm ?? _cloudLlm(),
    tts: tts ?? _systemTts(),
    memory: memory ?? EncryptedMemoryStore(),
  );

  Future<LlmClient> _withHome(LlmClient usual) async {
    if (!_mobile || (await HomeLinkNet.saved())?['code'] == null) return usual;
    return FallbackLlmClient(_homeClient, usual);
  }

  /// The on-device brain to use, or null for the cloud. The chosen one if
  /// downloaded, otherwise whichever brain is on the device.
  /// Settings key: the user picked the cleverer (slower) brain on the PC.
  static const smartBrainKey = 'setting:pcBrainSmart';

  /// Screen vision on the PC ("off" to turn it off; on by default).
  static const visionKey = 'setting:vision';

  /// Aura's loudness as set by the user (0.1-1).
  double _volume = 1;

  /// Night mode, 22-7: softer voice, shorter answers.
  static bool isNight(DateTime t) => t.hour >= 22 || t.hour < 7;
  double get _nightVolume => brain.night ? _volume * 0.6 : _volume;

  void _applyVolume() {
    final sys = systemTts;
    if (sys is NativeTextToSpeech) sys.volume = _nightVolume;
    _auraTts?.volume = _nightVolume;
  }

  void _night() {
    final on = isNight(DateTime.now());
    if (on == brain.night) return;
    brain.night = on;
    _applyVolume();
  }

  Future<SpeechModel?> _brainModel(AuraSettings s, ModelStore m) async {
    if (s.brain == BrainEngine.cloud) return null;
    // A better brain the self-improvement tried and kept.
    if (_desktop && s.brain == BrainEngine.device) {
      final up = await ModelUpgradeJob.chosen(memory, m);
      if (up != null) return up;
    }
    // 0.9.1: on a card with less than 8 GB the 9B is split with the
    // processor and answers slowly and badly; the user chose the 4B fully
    // on the card. Done once: the 9B can still be picked again.
    // 0.9.2: redone, the 0.9.1 check read a 4 GB laptop card as 12 GB.
    const moved = 'migr:092-brain4b';
    if (_desktop && await memory.recall(moved) == null) {
      await memory.remember(moved, 'true');
      final hw = await PcHardware.detect();
      if (hw.usableGpu && hw.vramGb < 7.5) {
        await memory.forget(smartBrainKey);
      }
    }
    // 0.9.4: the 9B on a 4 GB card kept three quarters of its layers on
    // the processor: 8 s to the first sentence and the RAM full. The user
    // chose the 4B fully on the card; done once, the 9B stays selectable.
    const fast = 'migr:094-fast';
    if (_desktop && await memory.recall(fast) == null) {
      await memory.remember(fast, 'true');
      final hw = await PcHardware.detect();
      if (hw.usableGpu &&
          hw.vramGb < 7.5 &&
          await memory.recall(smartBrainKey) != null) {
        await memory.forget(smartBrainKey);
        brain.notice(
          'Sono passata al cervello 4B: sta tutto sulla scheda video e '
          'risponde molto più in fretta. Il 9B resta in Impostazioni › '
          'Cervello.',
        );
      }
    }
    // 0.9.5: a 9B half on the processor fills the RAM (5-6 GB for Aura
    // alone) and answers slowly: back to the 4B that fits on the card.
    const fit = 'migr:095-fit';
    if (_desktop && await memory.recall(fit) == null) {
      await memory.remember(fit, 'true');
      final hw = await PcHardware.detect();
      if (hw.usableGpu &&
          hw.vramGb < 7.5 &&
          await memory.recall(smartBrainKey) != null) {
        await memory.forget(smartBrainKey);
        brain.notice(
          'Il cervello 9B non stava nella scheda video e occupava troppa '
          'memoria: sono tornata al 4B, più veloce e leggero. Il 9B resta '
          'in Impostazioni › Cervello.',
        );
      }
    }
    final pick = _desktop ? await memory.recall(smartBrainKey) : null;
    final smart = pick == 'true' || pick == 'lite';
    final full = _mobile
        ? SpeechModel.offlineBrainPhone
        : pick == 'lite'
        ? SpeechModel.offlineBrainPc9bLite
        : smart
        ? SpeechModel.offlineBrainPc9b
        : _desktop
        ? (await PcHardware.detect()).recommendedBrain
        : SpeechModel.offlineBrain;
    final wanted = s.brain == BrainEngine.deviceLite
        ? SpeechModel.offlineBrainLite
        : full;
    for (final model in [
      wanted,
      full,
      // While the chosen one downloads: the lightest PC brain first.
      if (_desktop) ...[
        SpeechModel.offlineBrainPc4b,
        SpeechModel.offlineBrainPc9bLite,
        SpeechModel.offlineBrainPc9b,
      ],
      SpeechModel.offlineBrain,
      SpeechModel.offlineBrainLite,
    ]) {
      if (await m.isReady(model)) return model;
    }
    return null;
  }

  /// Off in tests that must not download models on their own.
  static bool autoInstall = true;

  /// Desktop: downloads in the background the voice, the listening and the
  /// brain the settings ask for, so Aura works fully offline without a
  /// trip to the settings. Each one is switched on as soon as it is ready.
  Future<void> _installMissing(AuraSettings s) async {
    final m = models;
    if (m == null) return;
    final wanted = [
      if (s.voice == VoiceEngine.aura) SpeechModel.auraVoice,
      if (s.voice == VoiceEngine.neural) SpeechModel.neuralVoice,
      if (s.listen == ListenEngine.offline) SpeechModel.offlineListening,
      if (s.brain == BrainEngine.device) ...[
        (await PcHardware.detect()).recommendedBrain,
        ?SpeechModel.visionFor((await PcHardware.detect()).recommendedBrain),
      ],
    ];
    for (final model in wanted) {
      try {
        if (await m.isReady(model)) continue;
        await m.install(model).drain<void>();
        await applyVoice(await AuraSettings.load(memory));
      } catch (e) {
        debugPrint('Download ${model.id} non riuscito: $e');
      }
    }
  }

  /// First run: every OS permission Aura uses, asked once, one at a time.
  /// The notification access (Android) is a system page, so it comes last.
  Future<void> _askAllPermissions() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      for (final p in [
        Permission.microphone,
        Permission.notification,
        Permission.bluetoothConnect,
        Permission.calendarFullAccess,
        Permission.locationWhenInUse,
        Permission.activityRecognition,
      ]) {
        try {
          await p.request();
        } catch (_) {}
      }
    } else {
      // iOS and desktop: each plugin asks for its own permission.
      try {
        await AudioRecorder().hasPermission();
      } catch (_) {}
    }
    if (!_mobile) return;
    try {
      await HealthSource().isAvailable(); // Health Connect / HealthKit sheet
    } catch (_) {}
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        if (!await AndroidNotificationSource().isAvailable()) {
          await AndroidNotificationSource.requestPermission();
        }
      } catch (_) {}
    }
  }

  /// Subscribes to every available context source.
  Future<void> _listenSources() async {
    // Sequential on purpose: one permission prompt at a time.
    for (final source in contextSources) {
      try {
        if (await source.isAvailable()) {
          _subs.add(source.signals.listen(brain.onSignal));
        }
      } catch (_) {
        // A failing source must never stop Aura from starting.
      }
    }
  }

  /// A connection changed in settings: sources start or stop at once.
  void restartSources() {
    // Several changes in a row: each restart works on its own copy, so
    // one clearing the list never breaks another one still going through it.
    unawaited(() async {
      final old = [..._subs];
      _subs.clear();
      for (final s in old) {
        await s.cancel();
      }
      await _listenSources();
    }());
  }

  /// Starts context sources and the hands-free loop.
  Future<void> start() async {
    // Self-update: a look twice a day; Windows and Android download in the
    // background, Windows swaps the files when Aura closes.
    if (AuraStore.supported) unawaited(AuraStore.instance.init());
    // Travel mode: time zone, currency and language abroad.
    if (!kIsWeb && brain.memory != null) {
      (_travel ??= TravelWatch(brain)).start();
    }
    if (!kIsWeb) {
      unawaited(_checkUpdates());
      _updateTimer ??= Timer.periodic(
        const Duration(hours: 1),
        (_) => unawaited(_checkUpdates()),
      );
    }
    if (_desktop && !kIsWeb) {
      browserBridge ??= BrowserBridge(brain);
      unawaited(browserBridge!.start());
    }
    await brain.init();
    // What a crash at the last start switched off, said once on screen.
    if (CrashGuard.crashedNow.isNotEmpty) {
      brain.notice(
        'L\'ultima volta mi sono chiusa durante: '
        '${CrashGuard.crashedNow.join(', ')}. L\'ho spento e uso '
        'l\'alternativa; il resto funziona. Registro: '
        '${AuraLog.path ?? 'Documenti\\AuraOS\\aura-log.txt'}',
      );
    }
    var settings = await AuraSettings.load(memory);
    look.value = (settings.look, settings.hue);
    if (defaultTargetPlatform == TargetPlatform.windows && !kIsWeb) {
      // Ctrl+Alt+A from any program (the Windows runner): Aura listens.
      const MethodChannel('aura/hotkey').setMethodCallHandler((call) async {
        if (call.method == 'pressed' && !micMuted.value) {
          await voice?.activate();
        }
      });
    }
    if (_desktop && await Connections.read(Weather.name) == null) {
      // No town yet: the PC's own position, if Windows allows it.
      unawaited(Weather().townFromPc().catchError((Object _) => null));
    }
    final rem = brain.reminders;
    if (rem != null) dashboard.pendingReminders = rem.pending;
    if (rem != null) dashboard.pomodoro = Pomodoro(rem);
    dashboard.diary = brain.diary;
    if (features case final f?) {
      dashboard
        ..clipboard = f.clipboard
        ..docIndex = (() => f.docs.index)
        ..setFocus = f.focus
        ..focusUntil = (() => f.focusUntil)
        ..interests = f.interests
        ..wellbeing = f.wellbeing
        ..setInterests = f.setInterests;
    }
    dashboard.reminders = rem;
    final life = brain.life;
    dashboard.life = life;
    if (life != null) dashboard.readShopping = () => life.listItems('spesa');
    if (!kIsWeb && brain.memory != null && dashboard.backup == null) {
      final b = AutoBackup(brain.memory!)..onRestored = brain.reloadMemory;
      // Not in tests (no secure store there).
      if (autoInstall) b.start();
      dashboard.backup = b;
      brain.tools.addAll(b.tools);
    }
    if (brain.memory case final m?) {
      final notes = QuickNotes(m);
      dashboard.notes = notes;
      if (!brain.tools.any((t) => t.name == 'note_rapide')) {
        brain.tools.addAll(notes.tools);
      }
    }
    dashboard.start();
    if (_desktop && autoInstall) await _startImprover();
    await features?.start();
    if (dashboard.pc case final pc?
        when defaultTargetPlatform == TargetPlatform.windows && !kIsWeb) {
      final d = DictationService(
        memory: memory,
        voice: () => voice,
        type: pc.typeText,
      );
      dashboard.dictation = d;
      await d.start();
    }
    if (dashboard.media case final media?
        when defaultTargetPlatform == TargetPlatform.windows && !kIsWeb) {
      final subs = LiveSubtitles(
        pcm: media.pcm,
        stopPcm: media.stopPcm,
        spawn: () async {
          final m = models;
          if (m == null || !await m.isReady(SpeechModel.offlineListening)) {
            return null;
          }
          return (_offlineStt ?? OfflineSpeechToText(m)).spawnWorker();
        },
        translate: (text, into) => brain.llm
            .stream(
              LlmRequest(
                system:
                    'Traduci in $into il testo, parlato in un video o in '
                    'una chiamata. Se è già in $into riscrivilo uguale. '
                    'Rispondi SOLO con la traduzione, senza commenti.',
                turns: [Turn(TurnRole.user, text, at: DateTime.now())],
                maxTokens: 200,
                toolsDisabled: true,
              ),
            )
            .map((d) => d.text)
            .join(),
      );
      dashboard.subtitles = subs;
      if (!brain.tools.any((t) => t.name == 'sottotitoli')) {
        brain.tools.addAll(subs.tools);
      }
    }
    if (_desktop && !kIsWeb && (await HomeLinkNet.saved())?['on'] == 'true') {
      unawaited(
        _setHomeServer(true).then(
          (_) {},
          onError: (Object e) {
            brain.notice('Cervello per il telefono non avviato: $e');
          },
        ),
      );
    }
    if (!settings.permissionsAsked && !kIsWeb) {
      await _askAllPermissions();
      settings = settings.copyWith(permissionsAsked: true);
      await settings.save(memory);
    }
    // 0.7.1: the PC moves once to the neural voice (downloaded in the
    // background, Kokoro speaks until it is ready). The user can go back.
    if (_desktop &&
        autoInstall &&
        settings.voice == VoiceEngine.aura &&
        await memory.recall('setting:neuralOffered') == null) {
      settings = settings.copyWith(voice: VoiceEngine.neural);
      await settings.save(memory);
      await memory.remember('setting:neuralOffered', 'true');
    }
    await applyVoice(settings);
    if (_desktop && autoInstall) unawaited(_installMissing(settings));
    if (defaultTargetPlatform == TargetPlatform.windows && autoInstall) {
      // Starts with Windows unless the user turned it off in settings.
      if ((await Connections.read(Autostart.choice))?['on'] != 'false') {
        unawaited(Autostart.set(true).then((_) {}, onError: (Object _) {}));
      }
    }
    await _listenSources();
    if (voice != null) {
      try {
        await configureVoiceSession();
      } catch (_) {
        // Desktop / tests: no audio session to configure.
      }
    }
    micMuted.value = await memory.recall(_mutedKey) == 'true';
    if (!micMuted.value) await voice?.start();
    // Timers, reminders and morning/evening summaries.
    unawaited(brain.tick());
    if (_desktop) {
      // PC just switched on: good morning with weather, agenda and email,
      // once the brain has had a moment to load.
      unawaited(
        Future<void>.delayed(
          const Duration(seconds: 8),
          brain.startupBriefing,
        ).catchError((Object _) {}),
      );
    }
    _night();
    _ticker = Timer.periodic(const Duration(seconds: 20), (_) {
      _night();
      unawaited(brain.tick().catchError((Object _) {}));
    });
    if (_desktop && !kIsWeb) brain.tools.add(findPhoneTool);
    if (_mobile) {
      // "Find my phone" asked on the PC.
      _pcCommands = _homeClient.commands.listen((c) {
        if (c == 'ring') unawaited(PhoneActions.ring());
        if (c == 'ring-stop') unawaited(PhoneActions.stopRing());
      });
      unawaited(_syncWithPc());
      _pcSync = Timer.periodic(
        const Duration(minutes: 5),
        (_) => unawaited(_syncWithPc()),
      );
    }
    // Background listening: arm the media session (Android foreground
    // service with the microphone type) only once the mic is allowed,
    // otherwise Android 14 refuses to start the service.
    final button = _button;
    if (button != null && await AudioRecorder().hasPermission(request: false)) {
      await button.arm();
      _doubleTapSub ??= button.doubleTaps.listen((_) async {
        // Not while the user is talking: a double tap there is noise.
        if (voice?.isListening ?? false) return;
        await brain.silenceOrRepeat();
      });
    }
    if (defaultTargetPlatform == TargetPlatform.android &&
        !kIsWeb &&
        await AudioRecorder().hasPermission(request: false)) {
      await _listenWithScreenOff();
    }
  }

  /// Android: keeps "Aura" listening with the screen off (a microphone
  /// foreground service and a CPU wake lock), and asks once to be left out
  /// of battery optimization, which on Samsung stops background apps.
  static bool get _android =>
      defaultTargetPlatform == TargetPlatform.android && !kIsWeb;

  static Future<void> _listenService(String method) async {
    try {
      await const MethodChannel('aura/listen').invokeMethod<bool>(method);
    } catch (_) {}
  }

  Future<void> _listenWithScreenOff() async {
    // Paused by the user: the service starts again when they resume.
    if (micMuted.value) return;
    await _listenService('start');
    try {
      final settings = await AuraSettings.load(memory);
      if (!settings.batteryAsked) {
        await Permission.ignoreBatteryOptimizations.request();
        await settings.copyWith(batteryAsked: true).save(memory);
      }
    } catch (_) {}
  }

  TravelWatch? _travel;

  Future<void> dispose() async {
    _travel?.dispose();
    // Closing must never hang: each part gets a few seconds at most.
    Future<void> step(String what, Future<void>? Function() f) async {
      await Future<void>.value(f()).timeout(
        const Duration(seconds: 30),
        onTimeout: () => debugPrint('Chiusura: $what non risponde'),
      );
    }

    await step('estensione browser', () => browserBridge?.stop());
    _updateTimer?.cancel();
    await step('aggiornamento', () => Updater.instance.installOnExit());
    for (final s in _subs) {
      await step('sorgente', s.cancel);
    }
    _ticker?.cancel();
    _pcSync?.cancel();
    unawaited(_pcCommands?.cancel());
    improver?.stop();
    await _homeServer?.stop();
    features?.stop();
    await _phaseSub?.cancel();
    await step('voce', () => voice?.dispose());
    await step('cervello', () => _localLlm?.dispose());
  }

  /// Self-improvement at rest: reviews past answers, learns which action
  /// fits which phrase, tidies memories, keeps good cloud answers as
  /// examples, spots routines, tunes and upgrades the PC brain. Runs only
  /// when the PC is free (see [PcIdleGate]) and stops as soon as it is not.
  Future<void> _startImprover() async {
    final m = models;
    if (m == null) return;
    final log = ExperienceLog(memory);
    brain.experience = log;
    brain.answerSource = () {
      final cur = llm?.current;
      return cur is LocalLlmClient ? 'local' : 'cloud';
    };
    final gate = idleGate = PcIdleGate(
      auraIdle: () => brain.phase == AuraPhase.idle,
    );
    final imp = improver = SelfImprover(
      store: memory,
      gate: gate,
      jobs: [
        ReviewJob(log, memory, judge: _LocalJudge(() => _localLlm)),
        ConsolidateJob(memory),
        ?features?.docs,
        DistillJob(log, memory),
        if (brain.adapt != null)
          ReflectJob(log, brain.adapt!, judge: _LocalJudge(() => _localLlm)),
        RoutineFinderJob(log, memory, propose: (t) async => brain.suggest(t)),
        TuneJob(
          log,
          memory,
          LocalTuningProbe(() => _localLlm, () => brain.tools),
        ),
        ModelUpgradeJob(
          models: m,
          store: memory,
          log: log,
          current: () async => _localLlm?.model,
          currentClient: () => _localLlm,
          tools: () => brain.tools,
          onUpgrade: () async => applyVoice(await AuraSettings.load(memory)),
        ),
      ],
    );
    void show(Map<String, int> s) => dashboard.setRested([
      for (final e in s.entries)
        if (e.value > 0) (e.key, '${e.value}'),
    ]);
    imp.onStats = show;
    show(await imp.stats());
    // Whatever Aura starts doing for the user stops the work at once.
    _phaseSub = brain.phases.listen((p) {
      if (p != AuraPhase.idle) imp.interrupt();
    });
    imp.start();
  }

  /// No real brain yet: no gateway and the on-device model is not in use.
  bool get demoMode => llm?.current is FakeLlm;
}

/// The PC brain as judge of past answers; silent when it is not loaded.
class _LocalJudge implements LlmClient {
  _LocalJudge(this.local);
  final LocalLlmClient? Function() local;

  @override
  Stream<LlmDelta> stream(LlmRequest request) =>
      local()?.stream(request) ?? const Stream.empty();
}
