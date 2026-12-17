/// The 0.8.0 "Prisma" functions on the PC, wired to the brain: documents,
/// meeting notes, translation, clipboard history, context reminders,
/// pomodoro, deep research, tidy files, drafts in the user's style, read
/// aloud, diary, PC guard and window commands.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../adapters/gpu_load_stub.dart'
    if (dart.library.ffi) '../adapters/gpu_load.dart';
import '../game_mode.dart';
import '../adapters/pc_monitor.dart';
import '../adapters/pc_tools.dart';
import '../adapters/sys_load_stub.dart'
    if (dart.library.ffi) '../adapters/sys_load.dart';
import '../adapters/crash_guard.dart' show AuraLog;
import 'doc_index_job.dart';
import 'doc_reader.dart';
import 'pc_guard.dart';
import 'tidy_files.dart';
import 'wellbeing.dart';
import 'window_commands.dart';

class PcFeatures {
  PcFeatures({
    required this.brain,
    required this.pc,
    required this.voice,
    http.Client? client,
  }) : _http = client ?? http.Client();

  final AuraBrain brain;
  final PcTools pc;
  final VoiceController? Function() voice;
  final http.Client _http;

  MemoryStore get _mem => brain.memory!;
  late final docs = DocIndexJob(
    folders: _userFolders(),
    indexFile: () async {
      final d = await getApplicationSupportDirectory();
      return File('${d.path}${Platform.pathSeparator}doc-index.json');
    },
  );
  late final contextReminders = ContextReminders(_mem);
  late final clipboard = ClipboardHistory(
    _mem,
    copy: (t) => Clipboard.setData(ClipboardData(text: t)),
  );
  late final style = WritingStyle(_mem);
  late final guard = PcGuard(_mem);
  late final meeting = MeetingNotes(
    voice: voice,
    llm: brain.llm,
    save: _saveNotes,
  );

  final _timers = <Timer>[];

  static List<Directory> _userFolders() {
    final home =
        Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    if (home == null) return const [];
    final s = Platform.pathSeparator;
    return [
      for (final n in ['Documents', 'Desktop', 'Downloads', 'OneDrive'])
        Directory('$home$s$n'),
    ];
  }

  /// The last long text copied, until the user takes or dismisses the
  /// offer to summarize or translate it.
  final copiedOffer = ValueNotifier<String?>(null);

  /// End of the focus session in progress, if any.
  DateTime? focusUntil;

  static const callNotesKey = 'setting:callNotes';

  /// Window titles that break a focus session.
  static final distracting = RegExp(
    r'youtube|instagram|facebook|tiktok|netflix|reddit|twitch|prime video|'
    r'disney\+|x\.com|twitter|steam|epic games|9gag',
    caseSensitive: false,
  );

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// Starts (minutes > 0) or ends the focus session, as the tool does.
  Future<String> focus(int minutes, [String goal = '']) =>
      _focusTool.run({'minuti': minutes, 'obiettivo': goal});

  late final _focusTool = FunctionTool(
    name: 'concentrazione',
    description:
        'Sessione di concentrazione per un tot di minuti: Aura mette da '
        'parte social, video e giochi che si aprono, tace le iniziative e '
        'avvisa a fine sessione. "minuti": 0 per chiuderla.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'minuti': {'type': 'integer'},
        'obiettivo': {'type': 'string', 'description': 'Su cosa lavora.'},
      },
      'required': ['minuti'],
    },
    run: (i) async {
      final m = (i['minuti'] as num?)?.toInt() ?? 50;
      if (m <= 0) {
        focusUntil = null;
        brain.estimator.set(brain.estimator.state.copyWith(focusMode: false));
        return 'fatto: sessione chiusa';
      }
      final until = DateTime.now().add(Duration(minutes: m.clamp(5, 240)));
      focusUntil = until;
      brain.estimator.set(brain.estimator.state.copyWith(focusMode: true));
      final goal = '${i['obiettivo'] ?? ''}'.trim();
      await brain.reminders?.add(
        until,
        'Fine della sessione di concentrazione'
        '${goal.isEmpty ? '' : ' su $goal'}: com\'è andata?',
        timer: true,
      );
      return 'fatto: concentrazione fino alle ${_hm(until)}';
    },
  );

  late final _callNotesTool = FunctionTool(
    name: 'appunti_chiamate',
    description:
        'Attiva o spegne gli appunti automatici delle videochiamate: a fine '
        'chiamata Aura dice i punti chiave e le cose da fare e salva il '
        'verbale nei Documenti.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'attiva': {'type': 'boolean'},
      },
      'required': ['attiva'],
    },
    run: (i) async {
      final on = i['attiva'] != false;
      if (on) {
        await _mem.remember(callNotesKey, 'true');
      } else {
        await _mem.forget(callNotesKey);
      }
      return on
          ? 'fatto: da ora prendo appunti delle videochiamate (sento solo il '
                'tuo microfono)'
          : 'fatto: appunti delle chiamate spenti';
    },
  );

  /// Topics the user cares about, from what Aura learned ("tifa Inter",
  /// "appassionato di tecnologia"), plus the ones asked with
  /// "mi interessa ...".
  /// The topics the user follows (saved, plus what Aura learned).
  Future<List<String>> interests() async {
    final out = <String>[];
    final saved = await _mem.recall('interests');
    if (saved != null) out.addAll(saved.split('|').where((e) => e.isNotEmpty));
    for (final e in (await _mem.all()).entries) {
      if (!e.key.startsWith(AuraBrain.factPrefix)) continue;
      final m = RegExp(
        r'(?:tifa|tifoso (?:del|della|dell.)?|appassionat[oa] di|'
        r'interessa(?:no)?|segue|ama) ([\wàèéìòù ]{3,30})',
        caseSensitive: false,
      ).firstMatch(e.value);
      if (m != null) out.add(m.group(1)!.trim());
    }
    return out.toSet().take(3).toList();
  }

  /// Replaces the saved topics (from the news panel).
  Future<void> setInterests(List<String> topics) => _mem.remember(
    'interests',
    topics.where((t) => t.trim().isNotEmpty).join('|'),
  );

  late final _newsTool = FunctionTool(
    name: 'notiziario',
    description:
        'Notiziario personalizzato di un minuto: le notizie principali più '
        'quelle sui temi che interessano all\'utente. "interessi" per '
        'aggiungere temi (es. "Inter, tecnologia").',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'interessi': {'type': 'string'},
      },
    },
    run: (i) async {
      final add = '${i['interessi'] ?? ''}'.trim();
      if (add.isNotEmpty) {
        final old = await _mem.recall('interests') ?? '';
        await _mem.remember(
          'interests',
          {
            ...old.split('|').where((e) => e.isNotEmpty),
            ...add.split(RegExp(r',|\se\s')).map((e) => e.trim()),
          }.where((e) => e.isNotEmpty).join('|'),
        );
      }
      final parts = <String>[];
      try {
        parts.add('principali: ${await pc.news('principali')}');
      } catch (_) {}
      for (final t in await interests()) {
        try {
          parts.add('$t: ${await pc.news(t)}');
        } catch (_) {}
      }
      if (parts.isEmpty) return 'notizie non disponibili ora';
      return '${parts.join(' || ')}\nRiassumi in al massimo un minuto: due '
          'notizie principali e una per tema, citando la fonte.';
    },
  );

  /// Frees the graphics card (set by the app: the brain reloads on the
  /// processor).
  Future<void> Function(bool on)? onGameMode;

  Future<String> setGameMode(bool on, {bool auto = false}) async {
    if (gameMode.value == on) return on ? 'già attiva' : 'già spenta';
    gameMode.value = on;
    _autoGame = on && auto;
    brain.estimator.set(brain.estimator.state.copyWith(focusMode: on));
    await onGameMode?.call(on);
    return on
        ? 'fatto: modalità gioco attiva. Scheda video libera, animazioni '
              'ferme, parlo solo se è importante'
        : 'fatto: modalità gioco spenta';
  }

  bool _autoGame = false;
  int _awayFromGame = 0;

  /// Games, by window title or program, that turn game mode on by itself.
  static final games = RegExp(
    r'league of legends|valorant|'
    r'fortnite|minecraft|counter-strike|cs2|dota|gta|call of duty|'
    r'apex legends|overwatch|elden ring|cyberpunk|roblox|rocket league|'
    r'fifa|ea sports fc|the sims|assassin.s creed|hogwarts legacy|'
    r'baldur.s gate|warzone|pubg|genshin impact',
    caseSensitive: false,
  );

  late final _gameTool = FunctionTool(
    name: 'modalita_gioco',
    description:
        'Modalità gioco: libera la scheda video per i giochi, ferma le '
        'animazioni e parla solo per cose importanti. "attiva": true/false.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'attiva': {'type': 'boolean'},
      },
      'required': ['attiva'],
    },
    run: (i) => setGameMode(i['attiva'] != false),
  );

  /// "Ricordami questa mail domani": the reminder carries what was on
  /// screen (window title and any selected text), so it makes sense later.
  late final _screenReminderTool = FunctionTool(
    name: 'promemoria_da_schermo',
    description:
        'Promemoria su quello che l\'utente ha davanti ora sul PC ("questa '
        'mail", "questa pagina", "questo documento"): Aura annota la finestra '
        'aperta e il testo selezionato e lo ricorda al momento indicato.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'quando': {
          'type': 'string',
          'description': 'Data e ora locali, formato AAAA-MM-GGTHH:MM.',
        },
        'nota': {'type': 'string', 'description': 'Cosa fare, se detto.'},
      },
      'required': ['quando'],
    },
    run: (i) async {
      final rem = brain.reminders;
      if (rem == null) return 'promemoria non disponibili';
      final at = DateTime.tryParse('${i['quando']}');
      if (at == null) return 'data non valida';
      if (at.isBefore(DateTime.now())) return 'quel momento è già passato';
      final title = lastOtherWindow;
      var picked = '';
      try {
        picked = (await pc.selectedText()).trim();
      } catch (_) {}
      if (picked.length > 160) picked = '${picked.substring(0, 160)}…';
      final note = '${i['nota'] ?? ''}'.trim();
      final what = [
        if (note.isNotEmpty) note else 'riprendi quello che avevi aperto',
        if (title.isNotEmpty) 'era aperto: $title',
        if (picked.isNotEmpty) 'testo: "$picked"',
      ].join(' — ');
      await rem.add(at, what);
      return 'promemoria salvato per ${_hm(at)}'
          '${title.isEmpty ? '' : ' su "$title"'}';
    },
  );

  /// The last window in front that was not Aura's own.
  String lastOtherWindow = '';

  List<AuraTool> get tools => [
    _newsTool,
    ...wellbeing.tools,
    _focusTool,
    _gameTool,
    _screenReminderTool,
    _callNotesTool,
    DocIndex.tool(() => docs.index),
    DocIndex.findTool(() => docs.index),
    meeting.tool((done) => unawaited(brain.speakUp(done))),
    translationTool(brain),
    ...clipboard.tools,
    ...contextReminders.tools,
    if (brain.reminders != null) ...Pomodoro(brain.reminders!).tools,
    DeepResearch(search: webSearch, read: _readUrl).tool,
    ...TidyFiles().tools,
    style.tool,
    _readAloudTool,
    _textTool,
    ...guard.tools,
    ...WindowCommands().tools,
  ];

  /// Starts the light watchers: clipboard, front window (only while some
  /// context reminder waits), and the PC guard every 6 hours.
  bool _started = false;

  Future<void> start() async {
    // Once: a second start doubled every watcher (each warning said twice).
    if (_started) return;
    _started = true;
    unawaited(wellbeing.load());
    brain.contextReminders = contextReminders;
    brain.onUserText = (t) => unawaited(style.observe(t));
    unawaited(docs.load());
    final sys = SysLoad.instance;
    var seq = sys.clipboardSeq();
    _timers.add(
      Timer.periodic(const Duration(milliseconds: 1500), (_) async {
        final now = sys.clipboardSeq();
        if (now == seq || now == 0) return;
        seq = now;
        try {
          final d = await Clipboard.getData(Clipboard.kTextPlain);
          final t = d?.text;
          if (t != null) await clipboard.add(t);
          // A long text copied: Aura offers to summarize or translate it.
          if (t != null && t.trim().length >= 400) {
            copiedOffer.value = t.trim();
          }
        } catch (_) {}
      }),
    );
    var waiting = await contextReminders.any;
    contextReminders.onAdd = () => waiting = true;
    var title = '';
    _timers.add(
      Timer.periodic(const Duration(minutes: 1), (_) async {
        waiting = await contextReminders.any;
      }),
    );
    _timers.add(
      Timer.periodic(const Duration(seconds: 4), (_) async {
        final t0 = sys.foregroundTitle();
        if (t0.isNotEmpty && !RegExp(r'^Aura(OS)?$').hasMatch(t0.trim())) {
          lastOtherWindow = t0;
        }
        // A game in front: game mode on by itself, off once it is gone.
        if (t0.isNotEmpty && games.hasMatch(t0) && !gameMode.value) {
          await setGameMode(true, auto: true);
          _tell(
            'Modalità gioco: ti lascio la scheda video. Buon divertimento.',
          );
        } else if (_autoGame &&
            t0.isNotEmpty &&
            !games.hasMatch(t0) &&
            ++_awayFromGame >= 30) {
          _awayFromGame = 0;
          await setGameMode(false);
        }
        if (t0.isNotEmpty && games.hasMatch(t0)) _awayFromGame = 0;
        if (!waiting) return;
        final t = sys.foregroundTitle();
        if (t.isEmpty || t == title) return;
        title = t;
        await brain.contextEvent(t);
      }),
    );
    // --- The PC's health and the user's: memory or heat too high, too
    // long at the screen, new messages on Telegram and WhatsApp ----------
    var ramHigh = 0;
    var warnedAt = DateTime(2000);
    var episode = false;
    var active = 0; // seconds at the PC without a real break
    var unread = <String, int>{};
    _timers.add(
      Timer.periodic(const Duration(seconds: 30), (_) async {
        try {
          final s = sys.sample();
          final now = DateTime.now();
          // Memory: twice in a row above 92%, then the heaviest program.
          ramHigh = s.ramPercent >= 92 ? ramHigh + 1 : 0;
          final hot = [
            for (final g in GpuLoad.instance.sample())
              if ((g.tempC ?? 0) >= 87) g,
          ];
          // Once per episode: again only after memory went back under 85%
          // and the card cooled down, or after 3 hours.
          if (s.ramPercent < 85 && hot.isEmpty) episode = false;
          if ((ramHigh >= 2 || hot.isNotEmpty) &&
              (!episode ||
                  now.difference(warnedAt) > const Duration(hours: 3))) {
            warnedAt = now;
            episode = true;
            if (hot.isNotEmpty) {
              _tell(
                'La scheda video è a ${hot.first.tempC} gradi: '
                'meglio darle respiro.',
              );
            } else {
              final top = (await runPowerShell(
                r"Get-Process | Where-Object { $_.ProcessName -notin "
                r"'Memory Compression','System','Registry','Idle','vmmem' } | "
                r"Sort-Object WorkingSet64 -Descending | "
                r"Select-Object -First 1 | ForEach-Object { $_.ProcessName + "
                r"'|' + [math]::Round($_.WorkingSet64/1GB,1) }",
              )).trim().split('|');
              if (top.first.toLowerCase().startsWith('aura')) {
                // Aura herself: she frees what she holds (the brain reloads
                // at the next question) instead of complaining in the chat.
                AuraLog.write(
                  'memoria piena (${s.ramPercent.round()}%): '
                  'Aura libera i modelli',
                );
                await onSelfHeavy?.call();
              } else if (brain.phase == AuraPhase.idle) {
                _tell(
                  'La memoria è quasi piena (${s.ramPercent.round()}%)'
                  '${top.length == 2 ? ': ${top[0]} usa ${top[1].replaceAll('.', ',')} GB' : ''}.',
                );
              } else {
                // Mid-conversation: said at the next check instead.
                episode = false;
              }
            }
          }
          // Screen break: 90 minutes in front of the PC without 5 away.
          // Smart pause: never in the middle of a game, a focus session or
          // a meeting; at a natural stop (a few seconds without typing),
          // or at the latest 30 minutes later.
          if (s.idleSeconds >= 300) {
            active = 0;
          } else {
            active += 30;
            final busy =
                gameMode.value || focusUntil != null || meeting.running;
            final natural = s.idleSeconds >= 15;
            if (!busy && active >= 90 * 60 && (natural || active >= 120 * 60)) {
              final minutes = active ~/ 60;
              active = 0;
              _tell(
                'Sei al computer da ${minutes >= 120 ? 'due ore' : 'un\'ora e mezza'}: '
                'è un buon momento per cinque minuti di pausa, occhi e '
                'schiena ringraziano.',
              );
            }
          }
          unawaited(wellbeing.tick(idleSeconds: s.idleSeconds));
          // Telegram and WhatsApp show the unread count in their title.
          final counts = <String, int>{};
          for (final t in sys.windowTitles()) {
            final m = RegExp(
              r'^(?:\((\d+)\)\s*)?(Telegram|WhatsApp)(?:\s*\((\d+)\))?',
            ).firstMatch(t);
            if (m == null) continue;
            final n = int.tryParse(m.group(1) ?? m.group(3) ?? '') ?? 0;
            counts[m.group(2)!] = n;
          }
          // A window that disappears for a moment (minimized to the tray)
          // is not "0 unread": the last count stays, so the same messages
          // are never announced twice. Only a title with no number resets.
          for (final MapEntry(key: app, value: n) in counts.entries) {
            if (n > (unread[app] ?? 0)) {
              _tell(
                n - (unread[app] ?? 0) == 1
                    ? 'Hai un messaggio nuovo su $app.'
                    : 'Hai ${n - (unread[app] ?? 0)} messaggi nuovi su $app.',
              );
            }
            unread[app] = n;
          }
        } catch (_) {}
      }),
    );

    Future<void> guardCheck() async {
      try {
        for (final n in await guard.news()) {
          await brain.speakUp(n);
        }
      } catch (_) {}
    }

    _timers.add(
      Timer(const Duration(minutes: 3), () => unawaited(guardCheck())),
    );
    _timers.add(
      Timer.periodic(const Duration(hours: 6), (_) => unawaited(guardCheck())),
    );
    // --- Focus coach: during a session, distractions are minimized -----
    var nudged = DateTime(2000);
    _timers.add(
      Timer.periodic(const Duration(seconds: 5), (_) {
        final until = focusUntil;
        if (until == null) return;
        if (DateTime.now().isAfter(until)) {
          focusUntil = null;
          brain.estimator.set(brain.estimator.state.copyWith(focusMode: false));
          return;
        }
        final t = sys.foregroundTitle();
        if (t.isEmpty || !distracting.hasMatch(t)) return;
        sys.minimizeForeground();
        if (DateTime.now().difference(nudged) > const Duration(minutes: 2)) {
          nudged = DateTime.now();
          _tell(
            'Sei in concentrazione fino alle ${_hm(until)}: l\'ho messa da '
            'parte per ora.',
          );
        }
      }),
    );
    // --- Call notes: when another app takes the microphone (a call) ---
    var auto = false, freeChecks = 0;
    _timers.add(
      Timer.periodic(const Duration(seconds: 20), (_) async {
        try {
          if (await _mem.recall(callNotesKey) != 'true') return;
          final inCall = await PcMonitor.microphoneInUseByOthers();
          if (inCall && !meeting.running) {
            auto = true;
            freeChecks = 0;
            meeting.start((done) => unawaited(brain.speakUp(done)));
          } else if (!inCall && auto && meeting.running) {
            // Two quiet checks in a row: the call is really over.
            if (++freeChecks >= 2) {
              auto = false;
              unawaited(meeting.stop());
            }
          }
        } catch (_) {}
      }),
    );
  }

  void stop() {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
  }

  Future<String> _saveNotes(String title, String text) async {
    final base = (await getApplicationDocumentsDirectory()).path;
    final s = Platform.pathSeparator;
    final dir = Directory('$base${s}AuraOS${s}Riunioni');
    await dir.create(recursive: true);
    final f = File('${dir.path}$s$title.md');
    await f.writeAsString(text);
    return 'Documenti\\AuraOS\\Riunioni';
  }

  // --- Web -----------------------------------------------------------------

  /// Wikipedia wants clients to say who they are (a browser name is
  /// refused).
  static const _wikiAgent = {
    'User-Agent':
        'AuraOS/0.8 (assistente vocale; github.com/Hack-Company/project-aura)',
  };

  static const _agent = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0 Safari/537.36',
  };

  /// Web results from DuckDuckGo's plain page, Wikipedia as a fallback.
  Future<List<WebHit>> webSearch(String q) async {
    final out = <WebHit>[];
    try {
      final r = await _http
          .post(
            Uri.https('html.duckduckgo.com', '/html/'),
            headers: _agent,
            body: {'q': q, 'kl': 'it-it'},
          )
          .timeout(const Duration(seconds: 15));
      out.addAll(parseDuckDuckGo(r.body));
    } catch (_) {}
    if (out.length < 3) {
      try {
        final r = await _http
            .get(
              Uri.https('www.bing.com', '/search', {
                'q': q,
                'setlang': 'it',
                'cc': 'IT',
              }),
              headers: _agent,
            )
            .timeout(const Duration(seconds: 15));
        final seen = {for (final h in out) h.url};
        out.addAll(parseBing(r.body).where((h) => seen.add(h.url)));
      } catch (_) {}
    }
    // Engine pages and redirects that could not be unwrapped are no source.
    out.removeWhere(
      (h) => RegExp(
        r'(bing|duckduckgo|msn)\.com',
      ).hasMatch(Uri.tryParse(h.url)?.host ?? ''),
    );
    {
      // Wikipedia's full-text search, always reachable: one solid source.
      try {
        final r = await _http.get(
          Uri.https('it.wikipedia.org', '/w/api.php', {
            'action': 'query',
            'list': 'search',
            'srsearch': q,
            'srlimit': '2',
            'format': 'json',
          }),
          headers: _wikiAgent,
        );
        final hits = (jsonDecode(r.body) as Map)['query']?['search'] as List?;
        for (final h in hits ?? const []) {
          final t = '${(h as Map)['title']}';
          // Second place: always among the pages read.
          out.insert(out.isEmpty ? 0 : 1, (
            title: t,
            url:
                'https://it.wikipedia.org/wiki/${Uri.encodeComponent(t.replaceAll(' ', '_'))}',
          ));
        }
      } catch (_) {}
    }
    return out;
  }

  static List<WebHit> parseBing(String html) {
    final out = <WebHit>[];
    for (final m in RegExp(
      r'<li class="b_algo"[^>]*>.*?<h2[^>]*>\s*<a[^>]*href="(https?://[^"]+)"[^>]*>(.*?)</a>',
      dotAll: true,
    ).allMatches(html)) {
      var url = m.group(1)!.replaceAll('&amp;', '&');
      // Bing's own redirect: the target is base64 in "u=a1...".
      final u = RegExp(r'[?&]u=a1([^&]+)').firstMatch(url);
      if (url.contains('bing.com/ck/') && u != null) {
        try {
          var b = u.group(1)!.replaceAll('-', '+').replaceAll('_', '/');
          while (b.length % 4 != 0) {
            b += '=';
          }
          url = utf8.decode(base64.decode(b));
        } catch (_) {
          continue;
        }
      }
      out.add((title: PcTools.htmlToText(m.group(2)!), url: url));
      if (out.length >= 8) break;
    }
    return out;
  }

  static List<WebHit> parseDuckDuckGo(String html) {
    final out = <WebHit>[];
    for (final m in RegExp(
      r'<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>',
      dotAll: true,
    ).allMatches(html)) {
      var url = m.group(1)!.replaceAll('&amp;', '&');
      final uddg = RegExp(r'uddg=([^&]+)').firstMatch(url);
      if (uddg != null) url = Uri.decodeComponent(uddg.group(1)!);
      if (url.startsWith('//')) url = 'https:$url';
      if (!url.startsWith('http') || url.contains('duckduckgo.com/y.js')) {
        continue;
      }
      final title = PcTools.htmlToText(m.group(2)!);
      out.add((title: title, url: url));
      if (out.length >= 8) break;
    }
    return out;
  }

  Future<String> _readUrl(String url, {int max = 20000}) async {
    final res = await _http
        .get(
          Uri.parse(url),
          headers: url.contains('wikipedia.org') ? _wikiAgent : _agent,
        )
        .timeout(const Duration(seconds: 15));
    final body = res.body;
    final main = RegExp(
      r'<(article|main)[^>]*>(.*?)</\1>',
      dotAll: true,
      caseSensitive: false,
    ).firstMatch(body);
    final text = PcTools.htmlToText(main?.group(2) ?? body);
    return text.length > max ? text.substring(0, max) : text;
  }

  /// Said aloud, or only on screen while the user is busy (a call, a
  /// film, a game).
  /// Eyes, water, posture and screen time.
  late final wellbeing = Wellbeing(
    _mem,
    tell: _tell,
    busy: () => gameMode.value || focusUntil != null || meeting.running,
  );

  /// Set by the app: Aura is the program filling the memory; frees what
  /// it can (models that reload on demand).
  Future<void> Function()? onSelfHeavy;

  void _tell(String text) {
    if (brain.state.focusMode) {
      brain.suggest(text);
    } else {
      unawaited(brain.speakUp(text));
    }
  }

  // --- Copied or selected text ------------------------------------------

  AuraTool get _textTool => FunctionTool(
    name: 'testo_copiato',
    description:
        'Il testo copiato (appunti) o quello selezionato nel programma in '
        'uso: usalo per riassumerlo, tradurlo, correggerlo o spiegarlo '
        'quando l\'utente dice "questo", "il testo copiato", "quello che '
        'ho selezionato".',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'fonte': {
          'type': 'string',
          'enum': ['appunti', 'selezione'],
        },
      },
    },
    run: (i) async {
      try {
        final text = '${i['fonte']}' == 'selezione'
            ? await pc.selectedText()
            : (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
        if (text.trim().isEmpty) return 'nessun testo';
        return text.length > 6000 ? '${text.substring(0, 6000)}…' : text;
      } catch (e) {
        return 'non riesco a leggerlo: $e';
      }
    },
  );

  // --- Read aloud --------------------------------------------------------

  AuraTool get _readAloudTool => FunctionTool(
    name: 'leggi_ad_alta_voce',
    description:
        'Legge ad alta voce, per intero, un articolo (indirizzo web), un '
        'documento dell\'utente (nome o percorso del file) o il testo '
        'copiato ("appunti"). Dopo lo strumento di\' solo una frase breve: '
        'la lettura parte subito dopo. "Aura" o "stop" la interrompono.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'fonte': {
          'type': 'string',
          'description':
              'URL, nome del file, "appunti" o "selezione" (il testo '
              'evidenziato nel programma in uso)',
        },
      },
      'required': ['fonte'],
    },
    run: (i) async {
      final src = '${i['fonte'] ?? ''}'.trim();
      if (src.isEmpty) return 'manca cosa leggere';
      try {
        String text;
        String what;
        if (RegExp(r'^(https?://|www\.)').hasMatch(src)) {
          text = await _readUrl(src.startsWith('www.') ? 'https://$src' : src);
          what = Uri.tryParse(src)?.host ?? src;
        } else if (RegExp(
          r'selezion|evidenziat',
          caseSensitive: false,
        ).hasMatch(src)) {
          text = await pc.selectedText();
          what = 'il testo selezionato';
        } else if (RegExp(
          r'appunti|copiato|clipboard',
          caseSensitive: false,
        ).hasMatch(src)) {
          text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
          what = 'il testo copiato';
        } else {
          File? f = File(src);
          if (!await f.exists() || !pc.allowed(f.path)) {
            final found = await pc.findFiles(src, limit: 20);
            f = found.where((x) => DocReader.supported(x.path)).firstOrNull;
          }
          if (f == null) return 'non trovo il file "$src"';
          text = await DocReader.read(f);
          what = f.uri.pathSegments.last;
        }
        text = text.trim();
        if (text.isEmpty) return 'non c\'è testo da leggere in $what';
        if (text.length > 30000) text = text.substring(0, 30000);
        brain.queueReading(text);
        final minutes = (text.split(RegExp(r'\s+')).length / 150).ceil();
        return 'pronto: leggo $what (circa $minutes minuti) appena finisci '
            'la frase. Di\' solo qualcosa come "Ecco".';
      } catch (e) {
        return 'non riuscito: ${'$e'.split('\n').first}';
      }
    },
  );
}
