/// AuraBrain: the orchestrator. Wires activation, speech, routing, model,
/// voice and proactivity together through ports only.
library;

import 'dart:async';
import 'dart:convert';

import 'dates.dart';
import 'improve/adaptation.dart';
import 'improve/experience.dart';
import 'improve/route_learner.dart';
import 'improve/self_improver.dart';
import 'improve/text_sim.dart';
import 'models.dart';
import 'persona.dart';
import 'ports.dart';
import 'proactivity.dart';
import 'redactor.dart';
import 'features/context_reminders.dart';
import 'features/diary.dart';
import 'features/life.dart';
import 'features/deadlines.dart';
import 'features/cooking.dart';
import 'features/group_digest.dart';
import 'features/planner.dart';
import 'features/travel.dart';
import 'reminders.dart';
import 'router.dart';
import 'sentence_chunker.dart';
import 'trace.dart';

/// Something Aura says or shows, for the UI and the watch.
class AuraOutput {
  const AuraOutput(this.text, this.channel,
      {this.proactive = false, this.urgent = false});
  final String text;
  final OutputChannel channel;
  final bool proactive;

  /// Urgent alert: a strong tap on the wrist, even when Aura stays quiet.
  final bool urgent;
}

class AuraBrain {
  AuraBrain({
    required this.llm,
    required this.tts,
    this.memory,
    this.persona = const Persona(),
    this.router = const IntentRouter(),
    this.policy = const InterventionPolicy(),
    this.redactor = const Redactor(),
    this.clock = const SystemClock(),
    this.historyLimit = 12,
    List<AuraTool> tools = const [],
    StateEstimator? estimator,
  })  : tools = [...tools],
        estimator = estimator ?? StateEstimator();

  /// What Aura can do on the phone (timers, calls, apps...), offered to
  /// models that use tools. The memory tool is added by the brain itself.
  final List<AuraTool> tools;

  final LlmClient llm;
  final TextToSpeech tts;
  final MemoryStore? memory;
  Persona persona;
  final IntentRouter router;
  InterventionPolicy policy;
  final Redactor redactor;
  final Clock clock;
  final StateEstimator estimator;

  /// Signal kinds the user turned off in settings: they still update the
  /// state, but Aura only speaks up about them in an emergency.
  Set<SignalKind> mutedKinds = const {};

  /// Only the last turns go to the cloud: cheaper and more private.
  final int historyLimit;

  final _phase = StreamController<AuraPhase>.broadcast();
  final _outputs = StreamController<AuraOutput>.broadcast();
  final List<Turn> _history = [];
  final List<ContextSignal> _recent = [];
  final List<ContextSignal> _held = [];
  DateTime? _lastIntervention;
  int _generation = 0;
  AuraPhase _current = AuraPhase.idle;

  Stream<AuraPhase> get phases => _phase.stream;
  Stream<AuraOutput> get outputs => _outputs.stream;
  AuraPhase get phase => _current;
  UserState get state => estimator.state;
  List<Turn> get history => List.unmodifiable(_history);

  final _absorbed = StreamController<(String, String)>.broadcast();

  /// Turns that happened on another device (the phone through the PC at
  /// home), shown in the chat here.
  Stream<(String, String)> get absorbed => _absorbed.stream;

  /// Takes in a question and answer from another device, so the talk can
  /// go on here ("e poi?").
  void absorb(String question, String answer) {
    if (_mentionsAvoided(question) || _mentionsAvoided(answer)) return;
    // Background audio the phone chose to ignore is not a conversation.
    if (isFiller(question) || _silence.hasMatch(answer.trim())) return;
    final now = clock.now();
    _history
      ..add(Turn(TurnRole.user, question, at: now))
      ..add(Turn(TurnRole.aura, answer, at: now));
    while (_history.length > historyLimit * 2) {
      _history.removeAt(0);
    }
    _absorbed.add((question, answer));
  }

  /// Takes in the last turns of another device, skipping those already
  /// here; returns how many were new.
  int absorbTurns(List<Turn> turns) {
    var n = 0;
    for (final t in turns) {
      if (_mentionsAvoided(t.text)) continue;
      if (_history.any((h) => h.text == t.text && h.role == t.role)) continue;
      _history.add(t);
      n++;
    }
    _history.sort((a, b) => a.at.compareTo(b.at));
    while (_history.length > historyLimit * 2) {
      _history.removeAt(0);
    }
    return n;
  }
  List<ContextSignal> get held => List.unmodifiable(_held);

  void _setPhase(AuraPhase p) {
    if (p != _current) voiceTrace.mark('fase: ${p.name}');
    _current = p;
    _phase.add(p);
  }

  void _prepare(String sentence) {
    final t = tts;
    if (state.channel != OutputChannel.silent && t is PreparingTextToSpeech) {
      t.prepare(sentence);
    }
  }

  /// Called by the voice loop while the microphone is open.
  void setListening(bool on) =>
      _setPhase(on ? AuraPhase.listening : AuraPhase.idle);

  /// Barge-in: the user talks over Aura, or says "stop".
  Future<void> interrupt() async {
    _generation++;
    await tts.stop();
    _setPhase(AuraPhase.idle);
  }

  /// A written answer, not spoken (browser extension): Aura's character,
  /// the page as material, no actions. Shown in the chat afterwards.
  Future<String> answerInWriting(String question,
      {String page = '', ModelTier tier = ModelTier.fast}) async {
    final material = page.length > 12000 ? page.substring(0, 12000) : page;
    final req = LlmRequest(
      system: persona.systemPrompt(state,
          context: guestMode ? '' : _cloudContext()),
      turns: [Turn(TurnRole.user, question, at: clock.now())],
      tier: tier,
      maxTokens: 700,
      notes: [
        'risposta scritta in una finestra del browser: puoi usare elenchi '
            'brevi, resta sintetica',
        if (material.isNotEmpty)
          'materiale dalla pagina aperta (usalo, non inventare): $material',
      ].join('. '),
    );
    final out = await llm.stream(req).map((d) => d.text).join();
    final answer = out.trim();
    if (answer.isNotEmpty && !guestMode) absorb('(dal browser) $question', answer);
    return answer;
  }

  /// A short answer the user could send to [text] from [from], written as
  /// the user (not as Aura): shown on the watch with "Invia" / "Cambia".
  Future<String> suggestReply(String from, String text) async {
    const fallback = 'Ora non posso, ti scrivo dopo!';
    final style = adapt?.style.notes().join('; ') ?? '';
    final req = LlmRequest(
      system:
          'Scrivi tu, al posto dell\'utente, la risposta a un messaggio '
          'ricevuto. Una sola frase breve (massimo 15 parole), in italiano, '
          'naturale e cordiale, senza virgolette e senza spiegazioni. Non '
          'prendere impegni precisi (orari, soldi) che l\'utente non ha '
          'detto: in quel caso rispondi che ci sente dopo.'
          '${style.isEmpty ? '' : ' Tono dell\'utente: $style.'}',
      turns: [Turn(TurnRole.user, 'Da $from: $text', at: clock.now())],
      tier: ModelTier.fast,
      maxTokens: 60,
      toolsDisabled: true,
    );
    try {
      final out = await llm
          .stream(req)
          .map((d) => d.text)
          .join()
          .timeout(const Duration(seconds: 25));
      return cleanReply(out) ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  /// First usable line of a model's suggested reply, or null.
  static String? cleanReply(String raw) {
    var t = raw
        .replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '')
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    t = t.replaceAll(
      RegExp(r'^(risposta|reply)\s*:\s*', caseSensitive: false),
      '',
    );
    t = t.replaceAll(RegExp(r"""^["“«']+|["”»']+$"""), '').trim();
    if (t.isEmpty) return null;
    if (t.length > 160) t = '${t.substring(0, 157).trimRight()}...';
    return t;
  }

  /// Learning while talking: style, lessons, corrections (see
  /// [Adaptation]).
  late final Adaptation? adapt =
      memory == null ? null : Adaptation(memory!, now: clock.now);
  List<Learned> _justLearned = const [];

  /// Briefing hours follow when the user is really up (see
  /// [Adaptation.morningHour]); off keeps the fixed hours.
  bool learnHours = true;
  int _spokenNow = 0;
  DateTime _decayedAt = DateTime(2000);

  late final List<AuraTool> _learnTools = [
    FunctionTool(
      name: 'cosa_hai_imparato',
      description: 'Dice cosa Aura ha imparato sull\'utente e sul suo modo '
          'di rispondere ("cosa hai imparato?", "come ti sei adattata?").',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) async {
        await adapt?.load();
        return adapt?.describe() ?? 'niente';
      },
    ),
    FunctionTool(
      name: 'dimentica_lezioni',
      description: 'Cancella quello che Aura ha imparato sullo stile e le '
          'regole ("torna come prima", "dimentica le regole che ti ho dato").',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) async {
        await adapt?.load();
        adapt?.lessons.clear();
        await adapt?.resetStyle();
        return 'fatto: stile e regole imparate cancellati';
      },
    ),
  ];

  /// Earbud double tap: while Aura talks she goes quiet (without starting
  /// to listen); otherwise she says her last answer again.
  Future<void> silenceOrRepeat() async {
    if (_current == AuraPhase.speaking || _current == AuraPhase.thinking) {
      await interrupt();
      return;
    }
    if (_current != AuraPhase.idle) return;
    final last = _history.lastWhere(
      (t) => t.role == TurnRole.aura && t.text.trim().isNotEmpty,
      orElse: () => const Turn(TurnRole.aura, ''),
    );
    final gen = ++_generation;
    if (last.text.isEmpty) {
      await _speakSentence('Non ho ancora detto niente da ripetere.', gen);
    } else {
      // Spoken again sentence by sentence, so a new tap can cut it short.
      for (final s in last.text.split(RegExp(r'(?<=[.!?])\s+'))) {
        if (gen != _generation) break;
        if (s.trim().isNotEmpty) await _speakSentence(s.trim(), gen);
      }
    }
    if (gen == _generation && _current == AuraPhase.speaking) {
      _setPhase(AuraPhase.idle);
    }
  }

  /// True when the last utterance was judged background audio (TV, other
  /// people) and left unanswered: the conversation should stop listening.
  bool lastIgnored = false;
  bool _overheard = false;

  /// Main entry point for a final transcript (voice or typed). [overheard]:
  /// picked up while the microphone stayed open after an answer, so it may
  /// be a TV or other people rather than the user.
  Future<void> handleUtterance(String text, {bool overheard = false}) async {
    final input = text.trim();
    if (input.isEmpty) return;
    // Sounds and background talk ("Mm-hmm", "Oh", an English TV show while
    // Aura speaks Italian) are not questions: nothing is said, and the
    // conversation stops listening.
    if (isFiller(input) ||
        (overheard && looksForeign(input, persona.language)) ||
        // A monologue right after an answer is the TV, not a reply.
        (overheard && input.split(RegExp(r'\s+')).length > 30)) {
      lastIgnored = true;
      if (_current != AuraPhase.speaking) _setPhase(AuraPhase.idle);
      return;
    }
    // Family: whose voice this is (null = the user; typed text too).
    final who = takeSpeaker?.call();
    if (who != speaker) await setSpeaker(who);
    // Talked over a long answer: a hint that it was too long.
    final cutOff = _current == AuraPhase.speaking && _spokenNow >= 2;
    await interrupt();
    lastIgnored = false;
    _overheard = overheard;
    final gen = _generation;
    final prevAnswer = _history.isNotEmpty && _history.last.role == TurnRole.aura
        ? _history.last
        : null;
    final prevQuestion = prevAnswer == null
        ? null
        : _history.lastWhere((t) => t.role == TurnRole.user,
            orElse: () => const Turn(TurnRole.user, ''));
    _history.add(Turn(TurnRole.user, input, at: clock.now()));
    onUserText?.call(input);
    // Every sentence is also feedback: style, corrections, rules, praise.
    _justLearned = const [];
    if (!guestMode && !overheard && speaker == null) {
      try {
        await adapt?.noteActivity(clock.now());
        _justLearned = await adapt?.observe(input,
                prevQuestion: prevQuestion?.text,
                prevAnswer: prevAnswer?.text,
                cutOff: cutOff) ??
            const [];
      } catch (_) {}
    }

    // Practice interview: each sentence is an answer; after the final
    // summary the practice is over.
    if (coachFor != null) {
      if (RegExp(r'^(basta|stop|fine|interrompi|smettiamo)\b',
              caseSensitive: false)
          .hasMatch(input)) {
        coachFor = null;
      } else if (++_coachAnswers > coachTotal) {
        coachFor = null;
      }
    }

    // Asked about reminders: the real list goes in, so the answer cannot
    // say "nessuno" and then "due".
    _pendingLine = null;
    if (_aboutReminders.hasMatch(input.toLowerCase())) {
      try {
        _pendingLine = await pendingSpoken();
      } catch (_) {}
    }

    // "Brava", "grazie": a short reply, no model (it made up requests).
    final thanks = _thanks.firstMatch(input.toLowerCase());
    if (thanks != null) {
      await _say(thanks.group(1) == 'grazie' ? 'Figurati.' : 'Grazie.', gen);
      if (gen == _generation) _setPhase(AuraPhase.idle);
      return;
    }

    // Cooking: "avanti", "ripeti"... answered at once, no model.
    final cooking = await this.cooking.handle(input);
    if (cooking != null) {
      await _say(cooking, gen);
      if (gen == _generation) _setPhase(AuraPhase.idle);
      return;
    }

    if (translateTo != null) {
      await _translate(input, gen);
      if (gen == _generation) _setPhase(AuraPhase.idle);
      return;
    }

    final route = router.route(input);
    switch (route) {
      case LocalRoute():
        _applyLocal(route.intent);
        final answer = router.answer(route, clock.now(), state);
        if (route.intent == LocalIntent.forgetEverything) {
          await memory?.eraseAll();
          _history.clear();
          _facts = const [];
        }
        final memoryAnswer = await _memoryIntent(route);
        final reply = answer ?? memoryAnswer;
        if (reply != null) await _say(reply, gen);
      case CloudRoute(:final tier):
        // A question about something the user asked to remember is
        // answered from memory directly: reliable even with a tiny model.
        final recalled = _factAnswer(input);
        if (recalled != null) {
          await _say(recalled, gen);
        } else {
          await _askCloud(tier, gen);
        }
    }
    final reading = _toRead;
    _toRead = null;
    if (reading != null) await _readAll(reading, gen);
    if (gen == _generation) _setPhase(AuraPhase.idle);
    if (!lastIgnored && route is CloudRoute) _scheduleLearning();
  }

  static final _thanks = RegExp(
      r'^(?:aura,?\s*)?(brava|bravissima|ottimo|perfetto|grazie|grazie mille|ben fatto)(?:\s+aura)?[.!]*$');

  static final _filler = RegExp(
      r'^(?:m+h?m+|mm+-?hmm*|u+h+|u+m+|e+h+|e+hm+|o+h+|a+h+|h+m+|yeah|yep|uh-huh)$');

  /// Only sounds: "Mm-hmm.", "Oh.", "Uh", "Yeah."
  static bool isFiller(String text) {
    final words = text
        .toLowerCase()
        .replaceAll(RegExp(r'[.,!?…]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    return words.isNotEmpty && words.every(_filler.hasMatch);
  }

  static const _english = {
    'the', 'and', 'we', "we're", 'you', "you're", "it's", 'is', 'are', //
    'was', 'what', 'this', 'that', 'yeah', 'one', 'day', 'or', 'of', 'to',
    'on', 'my', 'your', "i'm", 'i', 'he', 'she', 'they', 'with', 'have',
    'just', 'like', 'know', 'so', 'do', "don't", 'oh', 'uh', 'okay',
  };
  static const _italian = {
    'il', 'lo', 'la', 'le', 'gli', 'che', 'di', 'e', 'è', 'un', 'una', //
    'per', 'non', 'mi', 'ti', 'ci', 'si', 'del', 'della', 'con', 'sono',
    'cosa', 'come', 'quanto', 'dove', 'quando', 'aura', 'metti', 'dimmi',
    'sì', 'no', 'ok', 'grazie', 'ho', 'hai', 'ha', 'al', 'alla', 'da',
  };

  /// Clearly in another language than [lang] (only Italian is checked:
  /// English words are many and short, and a TV in English is common).
  static bool looksForeign(String text, String lang) {
    if (lang != 'it') return false;
    final words = text
        .toLowerCase()
        .replaceAll(RegExp(r'[.,!?…"]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final en = words.where(_english.contains).length;
    final it = words.where(_italian.contains).length;
    return en >= 2 && en > it * 2;
  }

  /// Everything the user says or types, as said (style samples, diary).
  void Function(String text)? onUserText;

  // --- Live translation ----------------------------------------------------

  /// While set (e.g. "inglese"), what is said is translated between Italian
  /// and this language instead of answered. "Basta tradurre" ends it.
  String? translateTo;

  static final _stopTranslating = RegExp(
    r'^(aura[, ]*)?(basta|stop|fine|smetti( di)?|ferma( la)?) ?(tradurre|traduzione|tradurre per me)?[.!]?$',
    caseSensitive: false,
  );

  Future<void> _translate(String input, int gen) async {
    final lang = translateTo!;
    if (_stopTranslating.hasMatch(input.trim())) {
      translateTo = null;
      await _say('Fine della traduzione.', gen);
      return;
    }
    _setPhase(AuraPhase.thinking);
    final request = LlmRequest(
      system: 'Sei un interprete. Se il testo è in italiano traducilo in '
          '$lang; se è in $lang (o in un\'altra lingua) traducilo in italiano. '
          'Rispondi SOLO con la traduzione, naturale e fedele, senza '
          'commenti né virgolette.',
      turns: [Turn(TurnRole.user, input, at: clock.now())],
      maxTokens: 300,
    );
    try {
      final out = StringBuffer();
      await for (final d in llm.stream(request)) {
        if (gen != _generation) return;
        out.write(d.text);
      }
      final text = out.toString().trim();
      if (text.isNotEmpty) await _say(text, gen);
    } catch (e) {
      notice('Traduzione non riuscita: $e');
    }
  }

  // --- Reading aloud -------------------------------------------------------

  String? _toRead;

  /// Reads [text] aloud right after the current answer (an article, a
  /// document). "Aura" or "stop" interrupts it like any answer.
  void queueReading(String text) => _toRead = text;

  Future<void> _readAll(String text, int gen) async {
    final parts = <String>[];
    final chunker = const SentenceChunker();
    await for (final s in chunker.bind(Stream.value(text))) {
      parts.add(s);
    }
    for (final s in parts) {
      if (gen != _generation) return;
      _prepare(s);
      await _speakSentence(s, gen);
    }
  }

  // --- Context ------------------------------------------------------------

  /// Context reminders ("quando apro Excel ricordami..."), see
  /// [ContextReminders]. Checked on each email and app change.
  ContextReminders? contextReminders;

  /// Something happened on the device (an app came to the front, an email
  /// arrived): says the context reminders it triggers.
  Future<void> contextEvent(String what) async {
    final due = await contextReminders?.match(what) ?? const [];
    for (final t in due) {
      await speakUp('Ti ricordo: $t');
    }
  }

  /// Says [text] on her own initiative now if she is free, otherwise shows
  /// it on screen: never lost.
  Future<void> speakUp(String text) async {
    if (_current == AuraPhase.idle) {
      _history.add(Turn(TurnRole.aura, text, at: clock.now()));
      await _speakSentence(text, _generation, proactive: true);
      if (_current == AuraPhase.speaking) _setPhase(AuraPhase.idle);
    } else {
      _outputs.add(AuraOutput(text, OutputChannel.silent, proactive: true));
    }
  }

  /// Automatic memory for brains without tools (the on-device one): after
  /// each exchange, once Aura is quiet, the model is asked what is worth
  /// remembering about the user. Claude saves facts itself with a tool.
  bool autoLearn = false;
  Duration learnDelay = const Duration(seconds: 2);
  Timer? _learnTimer;
  Turn? _learnedUpTo;

  void _scheduleLearning() {
    if (!autoLearn || memory == null || guestMode) return;
    _learnTimer?.cancel();
    _learnTimer = Timer(learnDelay, () => unawaited(learn()));
  }

  static const _learnPrompt =
      'Sei il modulo memoria di un assistente personale. Dalle frasi '
      "dell'utente estrai solo fatti duraturi e utili su di lui: come si "
      'chiama, persone della sua vita con il loro ruolo, lavoro, luoghi, '
      'gusti, abitudini, salute, impegni con la data. Una riga per fatto, in '
      'terza persona, breve, con la data assoluta se serve. Niente opinioni, '
      'domande, saluti o cose dette per caso. Se non c\'è nulla da '
      'ricordare scrivi solo: NIENTE';

  /// Extracts durable facts from what the user said since the last time
  /// and saves them. Returns the new facts. Never runs while Aura talks.
  Future<List<String>> learn() async {
    if (memory == null || _current != AuraPhase.idle) return const [];
    final start = _learnedUpTo == null ? 0 : _history.indexOf(_learnedUpTo!) + 1;
    final said = [
      for (final t in _history.skip(start < 0 ? 0 : start))
        if (t.role == TurnRole.user) t.text,
    ];
    if (_history.isNotEmpty) _learnedUpTo = _history.last;
    if (said.isEmpty) return const [];
    final now = clock.now();
    final gen = _generation;
    final out = StringBuffer();
    try {
      // Same start as a normal answer (system prompt, tools, conversation):
      // a local model reuses what it already read and only reads the note.
      await for (final d in llm.stream(_request([
        ..._recentTurns(),
        Turn(
            TurnRole.user,
            '[Nota interna, non è l\'utente che parla e non rispondergli] '
            '$_learnPrompt\nOggi è ${dayLabel(now)} ${now.year}.\n'
            'Frasi dell\'utente:\n${said.join('\n')}',
            at: now),
      ], maxTokens: 120, toolsDisabled: true))) {
        // The user spoke again: drop it, the next pass covers it.
        if (gen != _generation) return const [];
        out.write(d.text);
      }
    } catch (_) {
      return const [];
    }
    final facts = [
      for (final raw in out.toString().split('\n')) ?_cleanFact(raw),
    ];
    for (final f in facts) {
      await rememberFact(f);
    }
    return facts;
  }

  static String? _cleanFact(String raw) {
    final f = raw.replaceFirst(RegExp(r'^\s*([-*•]|\d+[.)])\s*'), '').trim();
    if (f.length < 8 || f.length > 160) return null;
    if (RegExp(r'^niente\b', caseSensitive: false).hasMatch(f)) return null;
    if (f.endsWith('?')) return null;
    return f;
  }

  /// Guest mode: someone else is using Aura (or listening). Nothing
  /// personal is said or used, nothing is learned, and alerts wait; urgent
  /// ones only tap the wrist. Turns itself off after [guestFor].
  bool get guestMode {
    final until = _guestUntil;
    if (until == null) return false;
    if (clock.now().isAfter(until)) {
      _guestUntil = null;
      _guestChanges.add(false);
      return false;
    }
    return true;
  }

  DateTime? _guestUntil;
  Duration guestFor = const Duration(hours: 4);
  final _guestChanges = StreamController<bool>.broadcast();
  Stream<bool> get guestChanges => _guestChanges.stream;

  void setGuestMode(bool on) {
    if (on == guestMode) return;
    _guestUntil = on ? clock.now().add(guestFor) : null;
    _guestChanges.add(on);
    if (!on) _releaseHeldLater = true;
  }

  bool _releaseHeldLater = false;

  /// Tools that read or change the user's personal life.
  static final _personal = RegExp(
    r'mail|agenda|calend|ricord|memoria|diario|spes|abbonament|messagg|'
    r'whatsapp|telegram|chiam|contatt|nota|note|lista|abitudin|luogo|pacc|'
    r'salute|file|document|appunt|cronolog|incontr|ricerca_memoria',
  );

  late final AuraTool _guestTool = FunctionTool(
    name: 'modalita_ospite',
    description: "Attiva o disattiva la modalità ospite: quando c'è "
        "un'altra persona che usa Aura o ascolta (\"c'è un ospite\", "
        '"modalità ospite", "puoi tornare normale"). In modalità ospite non '
        "si dice né si usa nulla di personale dell'utente.",
    inputSchema: const {
      'type': 'object',
      'properties': {
        'attiva': {'type': 'boolean'},
      },
      'required': ['attiva'],
    },
    run: (input) async {
      final on = input['attiva'] != false;
      setGuestMode(on);
      return on
          ? "fatto: modalità ospite attiva per ${guestFor.inHours} ore. "
              'Confermalo in una frase breve senza dettagli personali.'
          : 'fatto: modalità ospite spenta. Confermalo in una frase breve.';
    },
  );

  /// Timers and reminders Aura says herself when due (see [tick]).
  late final Reminders? reminders =
      memory == null ? null : Reminders(memory!, clock: clock);

  /// Lists, expenses, habits, places, parcels, driving: see [LifeKit].
  late final LifeKit? life = memory == null
      ? null
      : (LifeKit(memory!, reminders!, now: clock.now)
        ..onDriving = (on) =>
            estimator.set(estimator.state.copyWith(driving: on)));

  /// Travel mode: local time, currency and language abroad.
  late final TravelKit? travel =
      memory == null ? null : TravelKit(memory!, now: clock.now);

  /// The app reports the device's time zone every few minutes; arriving
  /// abroad (or back home) Aura says so once.
  Future<void> travelUpdate(String zone, Duration offset) async {
    final say = await travel?.update(zone, offset);
    if (say == null) return;
    await onSignal(ContextSignal(
      kind: SignalKind.location,
      at: clock.now(),
      summary: say,
      urgency: 0.6,
    ));
  }

  /// The user's calendar between two times, as (start, end, title); set by
  /// the app where a calendar is connected.
  Future<List<(DateTime, DateTime, String)>> Function(DateTime, DateTime)?
  busyIn;

  late final List<AuraTool> _planTools = [
    FunctionTool(
      name: 'trova_buco',
      description: 'Trova tempo libero nel calendario ("quando ho un buco di '
          'un\'ora questa settimana?", "quando posso vedere Marco?").',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'minuti': {'type': 'integer', 'description': 'durata, default 60'},
          'giorni': {'type': 'integer', 'description': 'quanti giorni, default 7'},
          'weekend': {'type': 'boolean'},
        },
      },
      run: (i) async {
        final get = busyIn;
        if (get == null) {
          return 'calendario non collegato (Impostazioni › Collegamenti)';
        }
        final now = clock.now();
        final days = (i['giorni'] as num?)?.toInt() ?? 7;
        List<(DateTime, DateTime, String)> busy;
        try {
          busy = await get(now, now.add(Duration(days: days + 1)));
        } catch (e) {
          return 'calendario non disponibile: ${'$e'.split('\n').first}';
        }
        final slots = FreeSlots.find(
          [for (final (s, e, _) in busy) (s, e)],
          from: now,
          days: days,
          minutes: (i['minuti'] as num?)?.toInt() ?? 60,
          weekends: i['weekend'] == true,
          max: 4,
        );
        if (slots.isEmpty) return 'nessun buco libero abbastanza lungo';
        return 'liberi: ${slots.map(FreeSlots.spoken).join('; ')}';
      },
    ),
    FunctionTool(
      name: 'pianifica_giornata',
      description: 'Prepara un piano della giornata (oggi o domani) con '
          'impegni, promemoria, cose da fare e tempo libero ("organizzami la '
          'giornata", "come mi conviene organizzare domani?").',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'giorno': {
            'type': 'string',
            'enum': ['oggi', 'domani'],
          },
        },
      },
      run: (i) async {
        final now = clock.now();
        final tomorrow = i['giorno'] == 'domani';
        final day = DateTime(now.year, now.month, now.day + (tomorrow ? 1 : 0));
        final from = tomorrow ? day.add(const Duration(hours: 7)) : now;
        final to = day.add(const Duration(hours: 23));
        String hm(DateTime t) =>
            '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
        var events = const <(DateTime, DateTime, String)>[];
        try {
          events = await busyIn?.call(from, to) ?? events;
        } catch (_) {}
        final pending = await reminders?.pending();
        final todo = [
          for (final r in pending ?? const <({String key, DateTime at, String text, bool timer})>[])
            if (!r.timer && r.at.isAfter(from) && r.at.isBefore(to))
              '${hm(r.at)} ${r.text}',
        ];
        final shop = await life?.listItems('spesa') ?? const <String>[];
        final habits = await life?.habitsToday() ?? '';
        final free = FreeSlots.find(
          [for (final (s, e, _) in events) (s, e)],
          from: from,
          days: 1,
          minutes: 30,
          dayStart: 8,
          dayEnd: 21,
          weekends: true,
          max: 4,
        );
        return [
          'impegni: ${events.isEmpty ? 'nessuno' : events.map((e) => '${hm(e.$1)}-${hm(e.$2)} ${e.$3}').join('; ')}',
          'promemoria: ${todo.isEmpty ? 'nessuno' : todo.join('; ')}',
          if (shop.isNotEmpty) 'lista della spesa: ${shop.join(', ')}',
          if (habits.isNotEmpty) 'abitudini: $habits',
          'tempo libero: ${free.isEmpty ? 'poco' : free.map(FreeSlots.spoken).join('; ')}',
          'Proponi un piano a orari breve (massimo 5 punti), mettendo le '
              'cose da fare nei buchi liberi; non inventare impegni',
        ].join('\n');
      },
    ),
  ];

  /// Hands-free cooking: steps on command, timers from the steps.
  late final CookingMode cooking = CookingMode(
    startTimer: (minutes, label) async => reminders?.add(
      clock.now().add(Duration(minutes: minutes)),
      label,
      timer: true,
    ),
  );

  /// Group chats seen in notifications (Android), for summaries.
  late final GroupDigest? groups = memory == null
      ? null
      : GroupDigest(memory!, now: clock.now);

  /// Every action the model may use now (fewer in guest mode).
  List<AuraTool> get availableTools => [
    _guestTool,
    _explainTool,
    if (!guestMode && speaker == null) ..._chatTools,
    if (guestMode || speaker != null) ...[
      for (final t in [...tools, ...?reminders?.tools])
        if (!_personal.hasMatch(t.name)) t,
      // A family member keeps their own memories, lists and recipes.
      if (!guestMode && memory != null) _rememberTool,
      if (!guestMode) ...?life?.tools.where((t) => t.name.startsWith('lista')),
      if (!guestMode) cooking.tool,
    ],
    if (!guestMode && speaker == null) ...[
      ...tools,
      if (memory != null) _rememberTool,
      if (memory != null) _noteTool,
      if (memory != null) _weekTool,
      _briefingTool,
      _freeTalkTool,
      _coachTool,
      if (memory != null) ..._learnTools,
      ...?reminders?.tools,
      ...?life?.tools,
      ...?diary?.tools,
      ...?travel?.tools,
      ...?groups?.tools,
      ..._planTools,
      cooking.tool,
    ],
  ];

  /// Deadlines found in new email become reminders.
  late final DeadlineFinder? deadlines = memory == null
      ? null
      : DeadlineFinder(memory!, reminders!, now: clock.now);

  /// The app passes each new email here; a deadline is noted and said.
  Future<void> emailArrived(String from, String subject, String text) async {
    if (guestMode) return;
    final say = await deadlines?.fromEmail(from, subject, text);
    if (say == null) return;
    await onSignal(ContextSignal(
      kind: SignalKind.email,
      at: clock.now(),
      summary: say,
      urgency: 0.55,
    ));
  }

  /// The voice diary, summarized in the evening.
  late final Diary? diary =
      memory == null ? null : Diary(memory!, now: clock.now);
  DateTime _placesAt = DateTime(2000), _renewalsAt = DateTime(2000);

  /// Morning and evening summaries, on her own initiative. Off until a real
  /// model is connected (the services turn it on).
  bool briefings = false;

  /// Hours of the morning and evening summaries.
  int morningHour = 8, eveningHour = 21;

  DateTime _lastInitiative = DateTime(2000);

  /// True while the user is in a game, a video call or a full-screen app
  /// (set by the app): Aura then keeps her initiatives for later.
  bool Function()? busyNow;

  /// Longest answer, in sentences and in time spoken: a small model can
  /// ramble on, and nobody wants a monologue. Her own initiatives are
  /// shorter still; at night everything is.
  int maxSentences = 6;
  Duration maxTalk = const Duration(seconds: 60);
  static const initiativeSentences = 3;
  static const initiativeTalk = Duration(seconds: 30);

  /// Night mode (set by the app): softer voice and shorter answers.
  bool night = false;

  /// Speaks a summary prepared by the model for [task], on her own
  /// initiative (only when idle, and only if the user can hear).
  Future<void> initiative(String task) async {
    if (_current != AuraPhase.idle) return;
    if (state.channel == OutputChannel.silent || state.sleeping) return;
    // In a call, a film, a full-screen game: later (the PC monitor sets
    // focus mode).
    if (state.focusMode || (busyNow?.call() ?? false)) return;
    // One talk of her own at a time: never two in a row.
    final now = clock.now();
    if (now.difference(_lastInitiative) < const Duration(minutes: 10)) return;
    _lastInitiative = now;
    final gen = _generation;
    await _askCloud(ModelTier.fast, gen, task: task);
    if (gen == _generation) _setPhase(AuraPhase.idle);
  }

  /// PC switched on: the morning summary right away (once a day, until
  /// early afternoon) instead of waiting for [morningHour].
  Future<void> startupBriefing() async {
    final mem = memory;
    if (!briefings || mem == null) return;
    final now = clock.now();
    if (now.hour < 5 || now.hour >= 14) return;
    final day = now.toIso8601String().substring(0, 10);
    if (await mem.recall('briefing:mattina') == day) return;
    if (_current != AuraPhase.idle ||
        state.channel == OutputChannel.silent) {
      return;
    }
    await mem.remember('briefing:mattina', day);
    await initiative(await _withFacts(morningTask));
  }

  /// Fresh data for the morning summary (weather, agenda, unread email),
  /// fetched before the model writes it, so it reports instead of guessing.
  Future<String> Function()? briefingFacts;

  Future<String> _withFacts(String task) async {
    final facts = await todayFacts();
    return facts.isEmpty
        ? '$task\nNon hai dati su impegni o promemoria di oggi: non '
            'inventarne.'
        : '$task\nDati aggiornati da usare (non inventare altro, orari '
            'esatti come scritti): $facts';
  }

  /// Weather, today's agenda, unread email and today's reminders, fetched
  /// now: the material of a briefing.
  Future<String> todayFacts() async {
    final parts = <String>[];
    try {
      final f = (await briefingFacts?.call())?.trim() ?? '';
      if (f.isNotEmpty) parts.add(f);
    } catch (_) {}
    try {
      final now = clock.now();
      final end = DateTime(now.year, now.month, now.day + 1);
      final today = [
        for (final r in await reminders?.pending() ??
            const <({String key, DateTime at, String text, bool timer})>[])
          if (r.at.isBefore(end))
            '${Reminders.when(r.at, now)} ${r.timer ? 'timer' : 'promemoria'}: '
                '${r.text}',
      ];
      if (today.isNotEmpty) parts.add('promemoria di oggi: ${today.join('; ')}');
    } catch (_) {}
    return parts.join('; ');
  }

  /// Free conversation ("parliamo un po'"): set by the voice loop while
  /// the microphone stays open; answers become a chat, not commands.
  bool freeTalk = false;

  /// Set by the app: starts or ends the free conversation.
  Future<void> Function(bool on)? onFreeTalk;

  late final AuraTool _freeTalkTool = FunctionTool(
    name: 'conversazione_libera',
    description: 'Avvia o chiude una chiacchierata libera: il microfono resta '
        'aperto e si parla senza dire "Aura" ogni volta ("parliamo un po\'", '
        '"fammi compagnia", "chiacchieriamo"; "basta chiacchierare").',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'attiva': {'type': 'boolean'},
      },
      'required': ['attiva'],
    },
    run: (i) async {
      final on = i['attiva'] != false;
      final f = onFreeTalk;
      if (f == null) return 'qui non posso tenere il microfono aperto';
      _afterAnswer(() => f(on));
      return on
          ? 'fatto: dopo questa frase resto in ascolto, parliamo. Dillo in '
              'mezza frase e fai tu una domanda per cominciare'
          : 'fatto: chiacchierata chiusa. Salutalo in mezza frase';
    },
  );

  // --- Interview coach ------------------------------------------------------

  /// While set, Aura plays the interviewer for this job ("sviluppatore da
  /// Hi-Net") and coaches each answer.
  String? coachFor;
  String coachKind = 'conoscitivo';
  int coachTotal = 6;
  int _coachAnswers = 0;

  /// Starts a practice interview; Aura asks the first question herself.
  Future<void> startCoach(String job,
      {String kind = 'conoscitivo', int questions = 6}) async {
    coachFor = job.trim().isEmpty ? 'il lavoro che cerca' : job.trim();
    coachKind = kind;
    coachTotal = questions.clamp(3, 12);
    _coachAnswers = 0;
  }

  /// Started from a button: Aura opens the interview with her first
  /// question.
  Future<void> coachFirstQuestion() async {
    final n = _coachNote();
    if (n == null) return;
    await interrupt();
    final gen = _generation;
    await _askCloud(ModelTier.fast, gen, task: n);
    if (gen == _generation) _setPhase(AuraPhase.idle);
  }

  String? _coachNote() {
    final job = coachFor;
    if (job == null) return null;
    final base = 'allenamento colloquio $coachKind per: $job. Sei il '
        'selezionatore: realistica, cordiale ma esigente';
    if (_coachAnswers == 0) {
      return '$base. Presentati in mezza frase come selezionatore e fai la '
          'prima domanda (1 di $coachTotal). Solo la domanda.';
    }
    if (_coachAnswers >= coachTotal) {
      return '$base. Era l\'ultima risposta: fai il bilancio finale, '
          'esci dal ruolo: voto da 1 a 10, i due punti forti, le tre cose '
          'da migliorare con un esempio di frase migliore. Massimo 6 frasi.';
    }
    return '$base. Ha appena risposto alla domanda $_coachAnswers di '
        '$coachTotal: prima un riscontro in una frase (un punto forte e un '
        'miglioramento concreto, anche su sicurezza, lunghezza, esempi), poi '
        'la domanda ${_coachAnswers + 1}, diversa dalle precedenti e '
        'adatta al ruolo. Niente elenchi.';
  }

  late final AuraTool _coachTool = FunctionTool(
    name: 'allenamento_colloquio',
    description: 'Simula un colloquio di lavoro per allenarsi: Aura fa le '
        'domande da selezionatore e commenta ogni risposta ("allenami per '
        'il colloquio da...", "facciamo una prova di colloquio"). Con '
        'attiva=false lo interrompe.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'ruolo': {
          'type': 'string',
          'description': 'Lavoro e azienda, es. "tecnico IT da Hi-Net".',
        },
        'tipo': {
          'type': 'string',
          'enum': ['conoscitivo', 'tecnico', 'motivazionale'],
        },
        'domande': {'type': 'integer', 'description': 'Quante, 3-12.'},
        'attiva': {'type': 'boolean'},
      },
    },
    run: (i) async {
      if (i['attiva'] == false) {
        coachFor = null;
        return 'fatto: prova di colloquio interrotta';
      }
      await startCoach('${i['ruolo'] ?? ''}',
          kind: '${i['tipo'] ?? 'conoscitivo'}',
          questions: (i['domande'] as num?)?.toInt() ?? 6);
      // Answers by voice without saying "Aura" each time.
      final f = onFreeTalk;
      if (f != null) _afterAnswer(() => f(true));
      return 'fatto: da ora sei il selezionatore per $coachFor, '
          '$coachTotal domande. Fai subito la prima domanda.';
    },
  );

  late final AuraTool _briefingTool = FunctionTool(
    name: 'briefing',
    description: 'I dati veri per il briefing o il riepilogo di oggi (meteo, '
        'agenda, email, promemoria): "fammi il briefing", "vai avanti col '
        'briefing", "cosa mi aspetta oggi?". Riferisci solo questi.',
    inputSchema: const {'type': 'object', 'properties': {}},
    run: (_) async {
      final f = await todayFacts();
      return f.isEmpty
          ? 'nessun dato: né agenda né promemoria per oggi (dillo, non '
              'inventare)'
          : '$f. Riferisci tutto con gli orari esatti, in poche frasi.';
    },
  );

  /// The evening summary with what is really pending: reminders still to
  /// come, the notes, tomorrow's calendar.
  /// Sunday evening: the whole week in a few sentences. Off in settings.
  bool weeklySummary = true;

  static const weekTask =
      'È domenica sera. Fai all\'utente il riepilogo della settimana: come '
      'è andata (dal diario), spese, abitudini, cosa lo aspetta la '
      'settimana prossima. Tono caldo e breve, massimo 4 frasi, niente '
      'elenchi.';

  Future<String> _week(String task) async {
    final parts = <String>[];
    final now = clock.now();
    try {
      final d = await diary?.recent(days: 7) ?? const [];
      if (d.isNotEmpty) {
        parts.add('diario della settimana: '
            '${d.map((e) => e.$2.replaceAll('\n', ' ')).join(' | ')}');
      }
      parts.addAll(await life?.weekFacts() ?? const []);
    } catch (_) {}
    final pending = await reminders?.pending();
    final end = now.add(const Duration(days: 7));
    final soon = [
      for (final r in pending ?? const <({String key, DateTime at, String text, bool timer})>[])
        if (!r.timer && r.at.isBefore(end)) r.text,
    ];
    if (soon.isNotEmpty) {
      parts.add('promemoria della settimana prossima: ${soon.join('; ')}');
    }
    for (final t in tools) {
      if (t.name != 'agenda') continue;
      try {
        final a = (await t.run({'quando': 'settimana'})
                .timeout(const Duration(seconds: 15)))
            .trim();
        if (a.isNotEmpty && !a.contains('non disponibil')) {
          parts.add('agenda: $a');
        }
      } catch (_) {}
    }
    return parts.isEmpty
        ? '$task\nNon ho dati sulla settimana: dillo in una frase.'
        : '$task\nDati veri da usare (non inventare altro): '
            '${parts.join('. ')}';
  }

  late final AuraTool _weekTool = FunctionTool(
    name: 'riepilogo_settimana',
    description: 'Dati per il riepilogo della settimana (diario, spese, '
        'abitudini, cosa arriva): "com\'è andata la settimana?".',
    inputSchema: const {'type': 'object', 'properties': {}},
    run: (_) async {
      final t = await _week('');
      return t.trim().isEmpty ? 'nessun dato sulla settimana' : t.trim();
    },
  );

  Future<String> _evening(String task) async {
    final parts = <String>[];
    final now = clock.now();
    final end = DateTime(now.year, now.month, now.day + 2);
    final pending = await reminders?.pending();
    final soon = <String>[
      for (final r in pending ?? const <({String key, DateTime at, String text, bool timer})>[])
        if (r.at.isBefore(end)) r.text,
    ];
    if (soon.isNotEmpty) parts.add('promemoria in arrivo: ${soon.join('; ')}');
    final n = await notes();
    if (n.isNotEmpty) parts.add('note aperte: ${n.take(6).join('; ')}');
    try {
      parts.addAll(await life?.eveningFacts() ?? const []);
      final today = await diary?.read(now);
      if (today != null && today.trim().isNotEmpty) {
        parts.add('diario di oggi (riassumilo in una frase): '
            '${today.replaceAll('\n', ' ')}');
      }
    } catch (_) {}
    for (final t in tools) {
      if (t.name != 'agenda') continue;
      try {
        final a = (await t.run({'quando': 'domani'})
                .timeout(const Duration(seconds: 15)))
            .trim();
        if (a.isNotEmpty && !a.contains('non disponibil')) {
          parts.add('domani: $a');
        }
      } catch (_) {}
    }
    for (final t in tools) {
      if (t.name != 'meteo') continue;
      try {
        final w = (await t.run({'quando': 'domani'})
                .timeout(const Duration(seconds: 15)))
            .trim();
        if (w.startsWith('domani')) parts.add(w);
      } catch (_) {}
    }
    return parts.isEmpty
        ? task
        : '$task\nDati veri da usare (non inventare altro): '
            '${parts.join('. ')}';
  }

  static const morningTask =
      'È mattina e l\'utente è appena raggiungibile. Fagli un '
      'buongiorno da assistente: usa gli strumenti per meteo, agenda di oggi '
      'ed email importanti non lette se li hai; poi cosa lo aspetta oggi '
      '(impegni, promemoria). Massimo 3 frasi brevi, parlato, poi basta: '
      'niente domande, niente commenti, niente altro.';

  Future<void> _maybeBriefing() async {
    final mem = memory;
    if (!briefings || mem == null) return;
    final now = clock.now();
    final day = now.toIso8601String().substring(0, 10);
    final sunday = now.weekday == DateTime.sunday && weeklySummary;
    for (final (kind, hour, task) in [
      (
        'mattina',
        morningHour,
        morningTask,
      ),
      (
        'sera',
        eveningHour,
        'È sera. Fai all\'utente un breve riepilogo: cosa resta in sospeso, '
            'cosa lo aspetta domani. Poi chiedi com\'è andata la giornata, '
            'per il diario (se risponde, salvalo con lo strumento diario). '
            'Massimo 3 frasi.',
      ),
    ]) {
      if (now.hour != hour) continue;
      // On Sundays the evening summary covers the whole week.
      final weekly = kind == 'sera' && sunday;
      final key = weekly ? 'briefing:settimana' : 'briefing:$kind';
      if (await mem.recall(key) == day) continue;
      if (_current != AuraPhase.idle ||
          state.channel == OutputChannel.silent) {
        continue; // retried at the next tick within the hour
      }
      await mem.remember(key, day);
      await initiative(kind == 'mattina'
          ? await _withFacts(task)
          : weekly
              ? await _week(weekTask)
              : await _evening(task));
    }
  }

  /// Call about every 30 s: says the timers and reminders that are due,
  /// and the morning and evening summaries.
  Future<void> tick() async {
    if (_releaseHeldLater && !guestMode && _current == AuraPhase.idle) {
      _releaseHeldLater = false;
      if (_held.isNotEmpty) {
        final held = _held.take(3).map((s) => s.summary).join('. ');
        final more =
            _held.length > 3 ? ' E altre ${_held.length - 3} cose.' : '';
        _held.clear();
        await _speakSentence('Mentre c\'era l\'ospite: $held.$more', _generation,
            proactive: true);
        if (_current == AuraPhase.speaking) _setPhase(AuraPhase.idle);
      }
    }
    if (guestMode) return;
    final now0 = clock.now();
    if (adapt != null && now0.difference(_decayedAt).inHours >= 24) {
      _decayedAt = now0;
      try {
        await adapt!.decay();
        // Good morning and evening summary follow the user's real day.
        if (learnHours) {
          morningHour = adapt!.morningHour ?? morningHour;
          eveningHour = adapt!.eveningHour ?? eveningHour;
        }
      } catch (_) {}
    }
    await _maybeBriefing();
    final r = reminders;
    if (r == null) return;
    final now = clock.now();
    final l = life;
    if (l != null && now.difference(_placesAt).inSeconds >= 60) {
      _placesAt = now;
      try {
        for (final text in await l.checkPlaces()) {
          await r.add(now, text);
        }
      } catch (_) {}
    }
    if (l != null && now.difference(_renewalsAt).inHours >= 12) {
      _renewalsAt = now;
      try {
        await l.scheduleRenewals();
      } catch (_) {}
    }
    for (final due in await r.takeDue()) {
      await onSignal(ContextSignal(
        kind: SignalKind.custom,
        at: clock.now(),
        summary: due.timer ? due.text : 'Promemoria: ${due.text}',
        urgency: 1.0,
        sensitivity: Sensitivity.low,
      ));
    }
  }

  /// Facts the user asked Aura to remember. Stored only on the device.
  static const factPrefix = 'fact:';

  /// Family profiles: who is talking now (null = the user). Each family
  /// member has their own memories; the user's private things stay private.
  String? speaker;

  /// The voice recognizer says who spoke the phrase just heard (set by the
  /// app where family voices are recorded).
  String? Function()? takeSpeaker;

  /// Where the current speaker's facts live.
  String get _factKey => speaker == null
      ? factPrefix
      : 'fact@${speaker!.trim().toLowerCase()}:';

  Future<void> setSpeaker(String? name) async {
    speaker = name;
    await _refreshFacts();
  }

  /// Saves a durable fact about the user (from "ricordami" or noticed by
  /// the model during a conversation).
  Future<void> rememberFact(String fact) async {
    final mem = memory;
    if (mem == null || fact.trim().isEmpty) return;
    if (_mentionsAvoided(fact)) return;
    if (_facts.any((f) => f.toLowerCase() == fact.trim().toLowerCase())) return;
    final stamp =
        clock.now().microsecondsSinceEpoch.toString().padLeft(20, '0');
    await mem.remember('$_factKey$stamp-${_factSeq++}', fact.trim());
    await _refreshFacts();
  }

  late final AuraTool _rememberTool = FunctionTool(
    name: 'ricorda',
    description: 'Salva nella memoria permanente un fatto duraturo '
        "sull'utente: persone della sua vita, gusti, abitudini, impegni, "
        'luoghi, salute, lavoro. Usalo da solo ogni volta che lo scopri, '
        'senza annunciarlo. Una frase breve in terza persona, con la data se '
        'conta (es. "il 14 dicembre ha la cena da Marco").',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'fatto': {'type': 'string', 'description': 'Il fatto da ricordare.'},
      },
      'required': ['fatto'],
    },
    run: (input) async {
      await rememberFact('${input['fatto'] ?? ''}');
      return 'salvato';
    },
  );

  Future<String?> _memoryIntent(LocalRoute route) async {
    final mem = memory;
    switch (route.intent) {
      case LocalIntent.remember:
        if (mem == null) return 'Non ho dove scriverlo. Imbarazzante.';
        await rememberFact(route.args['fact']!);
        return 'Fatto, me lo ricordo.';
      case LocalIntent.agenda:
        final day = DateTime(clock.now().year, clock.now().month,
                clock.now().day)
            .add(Duration(days: int.parse(route.args['days'] ?? '0')));
        final when = switch (route.args['days']) {
          '1' => 'domani',
          '2' => 'dopodomani',
          _ => 'oggi',
        };
        final due = [
          for (final (said, text) in await _loadFactEntries())
            if (mentionedDays(text, said).contains(day)) withoutDayWords(text),
        ];
        // The real calendar first: "che impegni ho?" is about it.
        String? calendar;
        for (final t in tools) {
          if (t.name != 'agenda') continue;
          try {
            calendar = (await t
                    .run({'quando': when}).timeout(const Duration(seconds: 15)))
                .trim();
          } catch (_) {}
        }
        final known = calendar != null &&
            calendar.isNotEmpty &&
            !calendar.contains('non disponibil') &&
            !calendar.contains('non collegat');
        if (known) {
          return due.isEmpty
              ? calendar
              : '$calendar Inoltre mi avevi chiesto di ricordarti: '
                  '${due.join('; ')}.';
        }
        if (due.isEmpty) {
          return 'Per $when non mi hai chiesto di ricordarti niente. '
              'Giornata libera, almeno sulla carta.';
        }
        return 'Per $when mi hai chiesto di ricordarti: ${due.join('; ')}.';
      case LocalIntent.identity:
        return 'Sono ${persona.name}, la tua assistente personale: sto qui, '
            'ti ascolto quando mi chiami e mi ricordo quello che mi racconti. '
            'Il resto lo scopri usandomi.';
      case LocalIntent.abilities:
        return abilitiesLine();
      case LocalIntent.voiceLouder || LocalIntent.voiceSofter:
        final change = onVoiceVolume;
        if (change == null) return 'Il volume della mia voce si regola dal telefono.';
        final louder = route.intent == LocalIntent.voiceLouder;
        final pct = ((await change(louder ? 0.2 : -0.2)) * 100).round();
        if (louder) {
          return pct >= 100
              ? 'Sono già al massimo: più di così urlo.'
              : 'Alzo la voce, $pct per cento.';
        }
        return pct <= 10
            ? 'Più piano di così sussurro e basta.'
            : 'Abbasso la voce, $pct per cento.';
      case LocalIntent.avoidTopic:
        return avoidTopic(route.args['topic']!);
      case LocalIntent.note:
        await addNote(route.args['text']!);
        return 'Annotato.';
      case LocalIntent.readNotes:
        final notes = await this.notes();
        if (notes.isEmpty) return 'Nessuna nota. Di\' "annota" e poi cosa.';
        return 'Le tue note: ${notes.take(8).join('; ')}.';
      case LocalIntent.moreSerious || LocalIntent.moreIronic:
        final change = onIrony;
        if (change == null) return null;
        final more = route.intent == LocalIntent.moreIronic;
        final level = await change(more ? 0.25 : -0.25);
        if (more) {
          return level >= 0.95
              ? 'Più di così è cattiveria.'
              : 'Ricevuto. Mi lascerò andare un po\' di più.';
        }
        return level <= 0.05
            ? 'Modalità seria al massimo. Niente battute.'
            : 'D\'accordo, più seria.';
      case LocalIntent.recall:
        final facts = await _loadFacts();
        if (facts.isEmpty) return 'Di te so solo che mi parli. Dimmi tu cosa ricordare.';
        final shown = facts.take(3).join('; ');
        return facts.length <= 3
            ? 'Ricordo che: $shown.'
            : 'So ${facts.length} cose di te. Le ultime: $shown.';
      default:
        return null;
    }
  }

  /// Changes Aura's irony by a step (-1..1) and returns the new level
  /// (0-1); set by the app, which saves it.
  Future<double> Function(double step)? onIrony;

  /// Quick notes ("annota..."), newest last.
  static const notesKey = 'notes:list';

  Future<List<String>> notes() async {
    final raw = await memory?.recall(notesKey);
    if (raw == null) return const [];
    try {
      return [for (final e in jsonDecode(raw) as List) '$e'];
    } catch (_) {
      return const [];
    }
  }

  Future<void> addNote(String text) async {
    final mem = memory;
    if (mem == null || text.trim().isEmpty) return;
    await mem.remember(notesKey, jsonEncode([...await notes(), text.trim()]));
  }

  late final AuraTool _noteTool = FunctionTool(
    name: 'note',
    description: 'Note veloci dell\'utente: aggiungi una nota, leggile o '
        'cancellale tutte.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'azione': {
          'type': 'string',
          'enum': ['aggiungi', 'leggi', 'cancella_tutte'],
        },
        'testo': {'type': 'string'},
      },
      'required': ['azione'],
    },
    run: (i) async {
      switch ('${i['azione']}') {
        case 'aggiungi':
          await addNote('${i['testo'] ?? ''}');
          return 'nota salvata';
        case 'cancella_tutte':
          await memory?.forget(notesKey);
          return 'note cancellate';
        default:
          final n = await notes();
          return n.isEmpty ? 'nessuna nota' : n.join('; ');
      }
    },
  );

  /// Changes the loudness of Aura's own voice by a step and returns the
  /// new level (0.1-1); set by the app, which saves it.
  Future<double> Function(double step)? onVoiceVolume;

  /// What Aura can really do here, from the actions she has: small models
  /// asked "cosa sai fare" list things they cannot do.
  String abilitiesLine() {
    final names = {
      for (final t in [
        ...tools,
        ...?reminders?.tools,
        ...?life?.tools,
        ...?diary?.tools,
        ...?travel?.tools,
        ..._planTools,
      ])
        t.name,
      if (memory != null) 'ricorda',
    };
    final can = <String>{
      for (final (tool, what) in _abilities)
        if (names.contains(tool)) what,
    }.toList();
    final list = can.isEmpty
        ? 'chiacchierare e risponderti con quello che so'
        : can.length == 1
            ? can.first
            : '${can.take(can.length - 1).join(', ')} e ${can.last}';
    return 'Posso $list. Non compro niente, non mando email o messaggi senza '
        'che tu li confermi, e se una cosa non la so te lo dico invece di '
        'inventarla.';
  }

  static const _abilities = [
    ('apri_app', 'aprire programmi e siti'),
    ('apri_sito', 'aprire programmi e siti'),
    ('cerca_file', 'trovare, aprire e leggere i tuoi file'),
    ('mostra_finestra', 'passare da una finestra all\'altra'),
    ('guarda_schermo', 'guardare lo schermo e dirti cosa c\'è'),
    ('notizie', 'leggerti le ultime notizie'),
    ('cerca_web', 'cercare informazioni'),
    ('meteo', 'dirti che tempo fa'),
    ('agenda', 'leggere e segnare impegni in agenda'),
    ('email_non_lette', 'dirti le email nuove e prepararne di nuove'),
    ('timer', 'mettere timer e promemoria'),
    ('promemoria', 'mettere timer e promemoria'),
    ('media', 'comandare musica e volume'),
    ('casa', 'accendere e spegnere le cose di casa'),
    ('scrivi_testo', 'scrivere sotto dettatura dove vuoi'),
    ('stato_pc', 'controllare batteria, dischi e programmi bloccati'),
    ('avvia_routine', 'eseguire le tue routine a voce'),
    ('calcola', 'fare calcoli'),
    ('ricorda', 'ricordarmi quello che mi dici'),
  ];

  List<String> _facts = const [];
  int _factSeq = 0;

  /// Newest first, with the moment each fact was said (from its key), so
  /// "domani" keeps meaning the day after it was said.
  Future<List<(DateTime, String)>> _loadFactEntries() async {
    final all = await memory?.all() ?? const <String, String>{};
    final prefix = _factKey;
    final keys = all.keys.where((k) => k.startsWith(prefix)).toList()
      ..sort((a, b) => b.compareTo(a));
    return [
      for (final k in keys)
        (
          DateTime.fromMicrosecondsSinceEpoch(
            int.tryParse(k.substring(prefix.length).split('-').first) ??
                0,
          ),
          all[k]!,
        ),
    ];
  }

  /// Facts as Aura should understand them today: day words made absolute.
  Future<List<String>> _loadFacts() async => [
        for (final (said, text) in await _loadFactEntries())
          absolutize(text, said),
      ];

  Future<void> _refreshFacts() async => _facts = await _loadFacts();

  /// Load stored facts and topics to avoid at startup.
  Future<void> init() async {
    await _refreshFacts();
    await _loadAvoided();
    _meetLeft = int.tryParse(await memory?.recall(meetKey) ?? '') ?? 0;
  }

  /// The memory was changed from outside (the "I miei dati" page, a
  /// restored backup): read it again.
  Future<void> reloadMemory() => init();

  /// Lets a topic be talked about again.
  Future<void> allowTopic(String stem) async {
    _avoided = [for (final t in _avoided) if (t != stem) t];
    await memory?.remember(avoidKey, _avoided.join('\n'));
  }

  /// Topics the user asked Aura to drop ("non parlare più delle sciure"),
  /// as lowercase stems ("sciur"): never said again, never remembered.
  static const avoidKey = 'avoid:topics';
  List<String> _avoided = const [];
  List<String> get avoidedTopics => _avoided;

  Future<void> _loadAvoided() async {
    final raw = await memory?.recall(avoidKey);
    _avoided = raw == null
        ? const []
        : [for (final t in raw.split('\n')) if (t.trim().isNotEmpty) t.trim()];
    // Before 0.9.4 "dimentica la parola sciure" kept "parola sciure",
    // which never matched: repaired, and the forgetting done again.
    for (final t in _avoided.where((t) => t.contains(' ')).toList()) {
      final fixed = topicStem(t);
      if (fixed != t) {
        _avoided = [for (final a in _avoided) if (a != t) a];
        await avoidTopic(t);
      }
    }
  }

  /// "sciure" -> "sciur", "calcio" -> "calci": matches the singular and the
  /// plural. Short words stay whole.
  static String topicStem(String topic) {
    // "la parola «sciure»", "il discorso delle sciure": only the topic.
    final t = topic
        .toLowerCase()
        .replaceAll(RegExp('["«»“”]'), ' ')
        .replaceFirst(
          RegExp(r'^(?:(?:la |le )?parol[ae]|(?:il |l\x27)?(?:argomento|discorso|nome|frase|termine)|quella cosa)\s+'
              r'(?:(?:di|degli|dei|delle|della|dello|del|dell\x27|sulle|sui|sulla|sul)\s*)?'),
          '',
        )
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    if (t.contains(' ') || t.length < 5) return t;
    return t.replaceFirst(RegExp(r'[aeiouàèéìòù]$'), '');
  }

  bool _mentionsAvoided(String text) {
    if (_avoided.isEmpty) return false;
    final t = text.toLowerCase();
    return _avoided.any(t.contains);
  }

  /// Drops [topic]: forgets every fact, note and past exchange that names
  /// it, and keeps it out of what Aura says from now on.
  Future<String> avoidTopic(String topic) async {
    final stem = topicStem(topic);
    if (stem.length < 3) return 'Di cosa non devo più parlare?';
    final mem = memory;
    if (!_avoided.contains(stem)) _avoided = [..._avoided, stem];
    var dropped = 0;
    if (mem != null) {
      await mem.remember(avoidKey, _avoided.join('\n'));
      final all = await mem.all();
      for (final MapEntry(:key, :value) in all.entries) {
        if (key == avoidKey || !value.toLowerCase().contains(stem)) continue;
        // Lists (day logs, learned answers, clipboard...): keep the items
        // that do not name the topic.
        Object? list;
        try {
          list = jsonDecode(value);
        } catch (_) {}
        if (list is List) {
          await mem.remember(key, jsonEncode([
            for (final e in list)
              if (!jsonEncode(e).toLowerCase().contains(stem)) e,
          ]));
          dropped++;
          continue;
        }
        // Settings and learned routes are not about the topic: left alone.
        if (key.startsWith('settings') || key == ReviewJob.routesKey) continue;
        await mem.forget(key);
        dropped++;
      }
      _learnedAt = DateTime(2000); // reload what was learned at rest
    }
    _history.removeWhere((t) => t.text.toLowerCase().contains(stem));
    await _refreshFacts();
    return dropped == 0
        ? 'Va bene, non ne parlo più.'
        : 'Fatto: ho dimenticato tutto quello che ne sapevo e non ne parlo più.';
  }

  void _applyLocal(LocalIntent intent) {
    switch (intent) {
      case LocalIntent.speakerOn:
        estimator.set(state.copyWith(speakerAllowed: true));
      case LocalIntent.speakerOff:
        estimator.set(state.copyWith(speakerAllowed: false));
      case LocalIntent.quiet:
        estimator.set(state.copyWith(focusMode: true));
      default:
        break;
    }
  }

  /// The last turns, without questions left unanswered (cut off by a new
  /// one): small models would answer them again, mixed with the new one.
  List<Turn> _recentTurns() {
    final recent = _history
        .skip(_history.length > historyLimit ? _history.length - historyLimit : 0)
        .toList();
    return [
      for (final (i, t) in recent.indexed)
        if (t.role != TurnRole.user ||
            i == recent.length - 1 ||
            recent[i + 1].role != TurnRole.user)
          Turn(t.role, redactor.redact(t.text), at: t.at),
    ];
  }

  /// Where each exchange is kept for the review at rest (null: not kept).
  ExperienceLog? experience;

  /// Which brain answered ('local' or 'cloud'), for the experience log.
  String Function()? answerSource;

  /// What Aura learned while resting: actions per phrase, and the cloud's
  /// good answers as examples. Reloaded at most every few minutes.
  RouteLearner _routes = RouteLearner();
  List<(String, String)> _exemplars = const [];
  DateTime _learnedAt = DateTime(2000);

  Future<void> _refreshLearned() async {
    final mem = memory;
    if (mem == null) return;
    if (clock.now().difference(_learnedAt) < const Duration(minutes: 5)) return;
    _learnedAt = clock.now();
    _routes = RouteLearner.fromJson(await mem.recall(ReviewJob.routesKey));
    _exemplars = await DistillJob.load(mem);
  }

  /// Actions used during the current answer, in order.
  final _used = <String>[];
  static final _informative = RegExp(
    r'leggi|cerca|meteo|agenda|notizi|riassun|tradu|testo|document|file|'
    r'stato|email|ricord|web|calend|riepilog|^abbonamenti$|abitudini_oggi|'
    r'diario',
  );

  List<AuraTool> _recorded(List<AuraTool> list) => [
        for (final t in list)
          FunctionTool(
            name: t.name,
            description: t.description,
            inputSchema: t.inputSchema,
            run: (input) async {
              _used.add(t.name);
              final out = await t.run(input);
              if (t.name != 'spiega_scelta') {
                _trace.add('${t.name}(${_short(input.toString(), 80)}) → '
                    '${_short(out.startsWith(toolImagePrefix) ? '[foto]' : out, 120)}');
              }
              await _learnFromFailure(t.name, out);
              return out;
            },
          ),
      ];

  // --- Learning from mistakes, explaining choices -------------------------

  /// What happened in this answer (actions and results) and in the one
  /// before, for "perché hai fatto così?".
  List<String> _trace = [];
  List<String> _lastTrace = const [];
  String _lastLessons = '', _lessonsNow = '';
  String _lastQuestion = '';
  final _failures = <String, int>{};

  static String _short(String s, int n) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > n ? '${t.substring(0, n)}…' : t;
  }

  static final _failed = RegExp(
    r'^(non ci sono riuscit|non riuscit|non riesco|non disponibile|errore|'
    r'non trovo|non funziona|non è collegat|non collegat|manca)',
    caseSensitive: false,
  );

  /// The same action failing the same way twice becomes a lesson: next
  /// time Aura says so at once or tries another way, instead of insisting.
  Future<void> _learnFromFailure(String tool, String out) async {
    if (!_failed.hasMatch(out.trim()) || guestMode) return;
    final reason = _short(out, 90);
    final key = '$tool|$reason';
    final n = _failures[key] = (_failures[key] ?? 0) + 1;
    if (n != 2) return;
    final q = _history.lastWhere(
      (t) => t.role == TurnRole.user,
      orElse: () => const Turn(TurnRole.user, ''),
    ).text;
    try {
      await adapt?.learnLesson(
        q.isEmpty ? tool : q,
        'lo strumento $tool di solito non riesce ("$reason"): dillo subito '
        'all\'utente e proponi un\'alternativa invece di riprovare uguale',
      );
    } catch (_) {}
  }

  late final AuraTool _explainTool = FunctionTool(
    name: 'spiega_scelta',
    description: 'Spiega perché Aura ha risposto o agito così nella '
        'risposta precedente ("perché hai fatto così?", "come hai deciso?", '
        '"perché mi hai detto questo?"): azioni usate, risultati e regole '
        'imparate che ha seguito.',
    inputSchema: const {'type': 'object', 'properties': {}},
    run: (_) async {
      if (_lastTrace.isEmpty && _lastLessons.isEmpty) {
        return 'nella risposta precedente non ho usato azioni né regole '
            'particolari: ho risposto con quello che so';
      }
      return [
        if (_lastQuestion.isNotEmpty) 'richiesta: "$_lastQuestion"',
        if (_lastTrace.isNotEmpty) 'azioni: ${_lastTrace.join('; ')}',
        if (_lastLessons.isNotEmpty) 'regole imparate seguite: $_lastLessons',
        'Spiegalo in 2-3 frasi semplici, senza nomi tecnici degli strumenti',
      ].join('\n');
    },
  );

  /// The chat on screen is cleared and the talk starts over (the app
  /// listens and empties its chat list).
  final _resets = StreamController<void>.broadcast();
  Stream<void> get conversationResets => _resets.stream;

  /// "Nuova conversazione" / "svuota la chat": what was said so far is
  /// forgotten as a conversation (memories and facts stay), the screen is
  /// cleared. Anything Aura was saying stops.
  void newConversation() {
    _generation++;
    _history.clear();
    _used.clear();
    if (!_resets.isClosed) _resets.add(null);
    _setPhase(AuraPhase.idle);
  }

  /// Turns left in "getting to know you" after a full reset.
  static const meetKey = 'meet:turns';
  int _meetLeft = 0;

  /// "Reset completo": everything learned is erased, then Aura introduces
  /// herself and starts getting to know the user from scratch.
  Future<void> resetEverything() async {
    newConversation();
    await memory?.eraseAll();
    _facts = const [];
    await init();
    _meetLeft = 8;
    await memory?.remember(meetKey, '$_meetLeft');
    final gen = _generation;
    await _askCloud(ModelTier.fast, gen,
        task: 'Hai appena azzerato tutta la tua memoria su richiesta '
            'dell\'utente e ripartì da zero. Presentati in due frasi (sei '
            'Aura, la sua assistente, con il tuo carattere) e chiedigli come '
            'si chiama. Una domanda sola.');
    if (gen == _generation) _setPhase(AuraPhase.idle);
  }

  /// Runs [action] once the current answer is over, so a tool can clear
  /// the chat without cutting its own confirmation.
  void _afterAnswer(Future<void> Function() action) {
    unawaited(() async {
      try {
        await _phase.stream
            .firstWhere((p) => p == AuraPhase.idle)
            .timeout(const Duration(seconds: 40));
      } catch (_) {}
      await action();
    }());
  }

  late final List<AuraTool> _chatTools = [
    FunctionTool(
      name: 'nuova_conversazione',
      description: 'Svuota la chat sullo schermo e inizia una nuova '
          'conversazione da capo ("svuota la chat", "nuova conversazione", '
          '"ricominciamo"). I ricordi e le impostazioni restano.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) async {
        _afterAnswer(() async => newConversation());
        return 'fatto: appena finisci di parlare la chat si svuota. '
            'Conferma in mezza frase';
      },
    ),
    FunctionTool(
      name: 'azzera_memoria',
      description: 'Reset completo: cancella TUTTO quello che Aura sa '
          'dell\'utente (ricordi, abitudini, preferenze imparate) e riparte '
          'da zero presentandosi. Prima chiedi conferma all\'utente; chiama '
          'con conferma=true solo dopo un sì esplicito.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'conferma': {'type': 'boolean'},
        },
      },
      run: (i) async {
        if (i['conferma'] != true) {
          return 'non ancora: chiedi all\'utente di confermare che vuole '
              'cancellare tutta la memoria, non si può annullare';
        }
        _afterAnswer(resetEverything);
        return 'confermato: appena finisci di parlare cancello tutto e mi '
            'ripresento. Dillo in mezza frase';
      },
    ),
  ];

  List<String> _preferred() {
    final q = _history.isEmpty ? '' : _history.last.text;
    final p = _routes.predict(q);
    return p != null && p.$2 >= 0.55 ? [p.$1] : const [];
  }

  LlmRequest _request(List<Turn> turns,
          {ModelTier tier = ModelTier.fast,
          int? maxTokens,
          bool toolsDisabled = false}) =>
      LlmRequest(
        system: persona.systemPrompt(state,
            context: guestMode ? '' : _cloudContext()),
        turns: turns,
        tier: tier,
        maxTokens: maxTokens ??
            (state.cognitiveLoad > 0.7 || night ? 120 : 300),
        notes: _notes(),
        tools: _recorded(availableTools),
        toolsDisabled: toolsDisabled,
        preferredTools: toolsDisabled ? const [] : _preferred(),
      );

  Future<void> _askCloud(ModelTier tier, int gen, {String? task}) async {
    _setPhase(AuraPhase.thinking);
    await _refreshLearned();
    _used.clear();
    // The answer before this one, for "perché hai fatto così?".
    if (_trace.isNotEmpty || _lessonsNow.isNotEmpty) {
      _lastTrace = _trace;
      _lastLessons = _lessonsNow;
      final users = _history.where((t) => t.role == TurnRole.user).toList();
      _lastQuestion = users.length >= 2 ? users[users.length - 2].text : '';
    }
    _trace = [];
    _lessonsNow = '';
    final started = clock.now();
    int? firstMs;
    final turns = task != null
        ? [Turn(TurnRole.user, task, at: clock.now())]
        : _recentTurns();
    final request = _request(turns, tier: tier);
    final full = StringBuffer();
    try {
      final sentences = llm
          .stream(request)
          .takeWhile((_) => gen == _generation)
          .map((d) => d.text)
          .transform(const SentenceChunker());
      // The model keeps writing while Aura speaks (an await-for would pause
      // it), and each sentence starts its synthesis as soon as it exists.
      final queue = <String>[];
      var ended = false;
      Object? failure;
      var signal = Completer<void>();
      void poke() {
        if (!signal.isCompleted) signal.complete();
      }

      var first = true;
      final sub = sentences.listen(
        (s) {
          if (first && _silence.hasMatch(s)) {
            // Background audio, not for Aura: say nothing, forget it.
            lastIgnored = true;
            _generation++;
            poke();
            return;
          }
          first = false;
          if (queue.isEmpty && full.isEmpty) {
            voiceTrace.mark('prima frase pensata');
            firstMs ??= clock.now().difference(started).inMilliseconds;
          }
          queue.add(s);
          _prepare(s);
          poke();
        },
        onError: (Object e) {
          failure = e;
          ended = true;
          poke();
        },
        onDone: () {
          ended = true;
          poke();
        },
        cancelOnError: true,
      );
      final driving = estimator.state.driving;
      final limit = driving
          ? 1
          : task != null
              ? initiativeSentences
              : night
                  ? 3
                  : (adapt?.style.maxSentences ?? maxSentences);
      final talk = driving
          ? const Duration(seconds: 12)
          : task != null
              ? initiativeTalk
              : night
                  ? const Duration(seconds: 25)
                  : maxTalk;
      var spoken = 0;
      _spokenNow = 0;
      DateTime? talkStart;
      try {
        while (gen == _generation) {
          // Enough said: the rest of the answer is dropped.
          // After an action ("timer di 12 minuti") a short confirmation
          // is enough; answers that read or search keep the normal limit.
          final acted = _used.any((t) => !_informative.hasMatch(t));
          if (spoken >= (acted && limit > 2 ? 2 : limit) ||
              (talkStart != null &&
                  clock.now().difference(talkStart) > talk)) {
            break;
          }
          if (queue.isNotEmpty) {
            final sentence = queue.removeAt(0);
            talkStart ??= clock.now();
            spoken++;
            _spokenNow = spoken;
            full.write(full.isEmpty ? sentence : ' $sentence');
            await _speakSentence(sentence, gen);
            continue;
          }
          if (failure != null) throw failure!;
          if (ended) break;
          signal = Completer<void>();
          await signal.future;
        }
      } finally {
        await sub.cancel();
      }
    } catch (e) {
      if (gen == _generation) {
        // Only a real network problem is "no network"; anything else is
        // said as it is, so it can be fixed instead of guessed.
        final why = e.toString();
        final network = RegExp(r'Socket|ClientException|Timeout|Connection|HandshakeException|Failed host lookup')
            .hasMatch(why);
        // The technical detail goes to the log, never to the user.
        // ignore: avoid_print
        print('Aura brain error: $why');
        // The free online brain ran out of requests for a while: said as
        // it is, with how long, instead of "repeat it" (repeating does
        // not help and spends more of the limit).
        final pause = RegExp(r'troppe richieste a ([^(]+?)(?: \(pausa ([^)]+)\))?$')
            .firstMatch(why);
        final line = network
            ? LocalLines().pick(LocalLines.offline)
            : pause != null
                ? 'Il cervello online (${pause.group(1)}) ha finito il fiato '
                    'per ${pause.group(2) ?? 'qualche secondo'}. Riprova tra '
                    'poco, oppure aggiungi una riserva gratuita in '
                    'Impostazioni.'
                : 'Mi sono incartata un attimo. Ripetimelo, per favore.';
        try {
          await _say(line, gen);
        } catch (_) {
          // The voice itself failed: the line is already on screen.
        }
        return;
      }
    }
    if (lastIgnored) {
      if (_history.isNotEmpty && _history.last.role == TurnRole.user) {
        _history.removeLast();
      }
      _setPhase(AuraPhase.idle);
      return;
    }
    if (full.isNotEmpty) {
      final question = task == null && _history.isNotEmpty &&
              _history.last.role == TurnRole.user
          ? _history.last.text
          : null;
      _history.add(Turn(TurnRole.aura, full.toString(), at: clock.now()));
      if (question != null) {
        try {
          await experience?.add(Exchange(
            at: started,
            question: question,
            answer: full.toString(),
            tools: [..._used],
            ms: firstMs ?? 0,
            source: answerSource?.call() ?? 'local',
          ));
        } catch (_) {
          // Learning is a bonus: never in the way of an answer.
        }
      }
    }
  }

  /// Only low-sensitivity signals, redacted, from the last 30 minutes.
  /// Plus up to 5 remembered facts, redacted.
  String _cloudContext() {
    final cutoff = clock.now().subtract(const Duration(minutes: 30));
    final signals = (speaker != null ? const <ContextSignal>[] : _recent)
        .where((s) =>
            s.sensitivity != Sensitivity.high &&
            s.at.isAfter(cutoff) &&
            // Alerts already given (a program not responding): not a topic
            // for the next answers.
            s.data['alertOnly'] != true)
        .take(6)
        .map((s) => redactor.redact(s.summary));
    final facts = _facts.take(40).map((f) => redactor.redact(f));
    final now = clock.now();
    final today = 'Oggi è ${dayLabel(now)} ${now.year}, ore '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')} '
        '(${now.toIso8601String().substring(0, 16)})';
    final remembered = facts.isEmpty
        ? null
        : 'Cose che sai ${speaker == null ? 'dell\'utente' : 'di ${speaker!}'} '
            '(usale quando servono): '
            '${facts.join('; ')}';
    // Topics to avoid are NOT named here: naming them to a small model
    // makes it say them. Sentences that name one are dropped instead.
    return [today, ...signals, ?remembered].join('. ');
  }

  static const _stop = {
    'devo', 'deve', 'dovr', 'sono', 'cosa', 'come', 'oggi', 'doma', 'ieri',
    'ques', 'quel', 'qual', 'quan', 'dove', 'fare', 'hai', 'aura', 'ciao',
    'rico', 'dimm', 'sai', 'mio', 'mia', 'tuo', 'tua', 'anch', 'anco',
    'semp', 'tutt', 'molt', 'poco', 'perc', 'allo', 'dopo', 'prim', 'avev',
    'abbi', 'stat', 'esse', 'aver', 'devi', 'pote', 'vogl', 'mart',
    'lune', 'merc', 'giov', 'vene', 'saba', 'dome', 'genn', 'febb', 'marz',
    'apri', 'magg', 'giug', 'lugl', 'agos', 'sett', 'otto', 'nove', 'dice',
  };

  static Set<String> _stems(String text) => {
    for (final w in text.toLowerCase().split(RegExp(r'[^\p{L}]+', unicode: true)))
      if (w.length >= 4 && !_stop.contains(w.substring(0, 4))) w.substring(0, 4),
  };

  String? _factAnswer(String input) {
    final q = input.toLowerCase();
    final question = q.contains('?') ||
        RegExp(r'^(a chi|chi|cosa|che cosa|quando|dove|come|quale|quanto|ti ricordi|ricordi)\b')
            .hasMatch(q);
    if (!question || _facts.isEmpty) return null;
    final ask = _stems(q);
    if (ask.isEmpty) return null;
    final hits = [
      for (final f in _facts)
        if (_stems(f).intersection(ask).isNotEmpty) f,
    ];
    if (hits.isEmpty) return null;
    return 'Mi avevi chiesto di ricordarti: ${hits.take(3).join('; ')}.';
  }

  /// Only what the question is about: today's date when it talks about
  /// time, and the remembered facts that share a word with it. Small
  /// models answer "ciao" with a random fact if given all of them.
  static final _silence =
      RegExp(r'^\W*\[?\s*silenzio\s*\]?\W*$', caseSensitive: false);

  String? _pendingLine;
  static final _aboutReminders =
      RegExp(r'promemori|ricordar|ricordami|sveglia|sveglie|timer|nota');
  static final _aboutAgenda = RegExp(
      r'briefing|agenda|impegn|riunion|appuntament|colloqui|programma|'
      r'cosa (mi aspetta|ho oggi|devo fare)');

  /// Pending timers, alarms and reminders as said aloud ("oggi alle 07:00
  /// promemoria: ..."), "nessuno" when there are none.
  Future<String> pendingSpoken() async {
    final p = await reminders?.pending() ?? const [];
    if (p.isEmpty) return 'nessuno';
    final now = clock.now();
    return [
      for (final r in p) '${Reminders.when(r.at, now)} '
          '${r.timer ? 'timer' : 'promemoria'}: ${r.text}',
    ].join('; ');
  }

  String _notes() {
    final q = _history.isEmpty ? '' : _history.last.text.toLowerCase();
    final now = clock.now();
    final parts = <String>[];
    final learned =
        guestMode || speaker != null ? '' : (adapt?.notesFor(q) ?? '');
    if (learned.isNotEmpty) parts.add(learned);
    // Just reset: a few turns of getting to know the user.
    if (_meetLeft > 0 && !guestMode && speaker == null &&
        _history.isNotEmpty && _history.last.role == TurnRole.user) {
      _meetLeft--;
      unawaited(memory?.remember(meetKey, '$_meetLeft'));
      parts.add('stai conoscendo l\'utente da zero: salva con lo strumento '
          'di memoria quello che ti dice di sé, poi rispondi breve e fai UNA '
          'domanda per conoscerlo meglio (nome, lavoro, città, orari, '
          'abitudini, cosa vuole che tu faccia per lui, come preferisce che '
          'parli)');
    }
    _lessonsNow = learned;
    // Several things in one sentence: all of them, in order.
    if (RegExp(r'\b(e poi|poi|dopo|quindi|infine|e anche)\b').hasMatch(q) &&
        q.split(RegExp(r'\s+')).length >= 6) {
      parts.add('se la richiesta contiene più azioni, falle tutte una dopo '
          'l\'altra nell\'ordine detto (usa gli strumenti uno alla volta), '
          'poi conferma in una frase sola cosa hai fatto');
    }
    if (_justLearned.any((l) => l.kind == 'style' || l.kind == 'lesson')) {
      parts.add('hai appena imparato qualcosa dall\'utente '
          '(${_justLearned.map((l) => l.detail).join(', ')}): confermalo in '
          'mezza frase e applicalo da subito');
    } else if (_justLearned.any((l) => l.kind == 'correction')) {
      parts.add("l'utente ti ha appena corretta: riconoscilo in poche parole "
          'senza scuse lunghe e rispondi bene');
    }
    if (speaker != null && !guestMode) {
      parts.add(
        'sta parlando ${speaker!}, un familiare dell\'utente (riconosciuto '
        'dalla voce): chiamalo per nome, usa i suoi ricordi e non rivelare '
        'nulla di privato dell\'utente (email, messaggi, agenda, spese, '
        'salute)',
      );
    }
    final away = guestMode ? '' : (travel?.notes() ?? '');
    if (away.isNotEmpty) parts.add(away);
    if (guestMode) {
      parts.add(
        "modalità ospite: c'è un'altra persona. Non rivelare nulla di "
        "personale dell'utente (agenda, email, messaggi, ricordi, spese, "
        'salute, luoghi, persone). Se te lo chiedono, rispondi che in '
        'modalità ospite non puoi',
      );
    }
    if (_overheard) {
      parts.add(
        'questa frase è arrivata dal microfono rimasto aperto dopo la tua '
        'risposta: se sembra audio di sottofondo (TV, radio, altre persone, '
        'frasi spezzate o senza senso) e non è rivolta a te, rispondi '
        'soltanto [silenzio]; non chiedere mai di riformulare una frase '
        'senza senso arrivata così',
      );
    }
    if (_coachNote() case final c?) {
      parts.add(c);
    } else if (freeTalk) {
      parts.add('chiacchierata libera: rispondi come in una conversazione '
          'tra amici, col tuo carattere, 1-3 frasi; ogni tanto fai tu una '
          'domanda o un collegamento, ricordati di cosa ha detto prima; '
          'niente elenchi, niente proposte di servizi');
    }
    if (_pendingLine case final p?) {
      parts.add('promemoria, timer e sveglie in attesa adesso (questi e '
          'soltanto questi, con questi orari): $p');
    }
    if (_aboutAgenda.hasMatch(q)) {
      parts.add('non inventare mai impegni, riunioni, luoghi o orari: dilli '
          'solo se li hai da agenda, promemoria o strumento briefing, con '
          "l'orario esatto (11:30 resta 11:30)");
    }
    if (RegExp(r'oggi|domani|ieri|ora|orari|giorno|data|quando|settimana|stasera|stamattina|programma|impegn|devo')
        .hasMatch(q)) {
      parts.add('oggi è ${dayLabel(now)} ${now.year}, ore '
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}');
    }
    final words = {
      for (final w in q.split(RegExp(r'[^\p{L}]+', unicode: true)))
        if (w.length >= 4) w.substring(0, 4),
    };
    final relevant = [
      for (final f in _facts)
        if (f
            .toLowerCase()
            .split(RegExp(r'[^\p{L}]+', unicode: true))
            .any((w) => w.length >= 4 && words.contains(w.substring(0, 4))))
          f,
    ];
    if (relevant.isNotEmpty) {
      parts.add('cose che mi hai chiesto di ricordare: ${relevant.take(5).join('; ')}');
    }
    // A good answer the cloud gave to a very similar question: small local
    // models answer much better with it next to the question.
    if (q.isNotEmpty && _exemplars.isNotEmpty) {
      final best = _exemplars
          .map((e) => (similarity(e.$1, q), e))
          .reduce((a, b) => a.$1 >= b.$1 ? a : b);
      if (best.$1 > 0.6) {
        parts.add('a una domanda simile ("${best.$2.$1}") una buona risposta '
            'era: "${best.$2.$2}"');
      }
    }
    return parts.join('. ');
  }

  /// A proposal of Aura's own, on screen only (made while the user was
  /// away: speaking to an empty room helps nobody).
  void suggest(String text) =>
      _outputs.add(AuraOutput(text, OutputChannel.silent, proactive: true));

  /// A short on-screen note (never spoken), e.g. why listening failed.
  void notice(String text) =>
      _outputs.add(AuraOutput(text, OutputChannel.silent));

  Future<void> _say(String text, int gen) async {
    _history.add(Turn(TurnRole.aura, text, at: clock.now()));
    _prepare(text);
    await _speakSentence(text, gen);
  }

  Future<void> _speakSentence(String sentence, int gen,
      {bool proactive = false, bool urgent = false}) async {
    if (gen != _generation) return;
    // A topic the user asked to drop: the sentence is left out.
    if (_mentionsAvoided(sentence)) return;
    final channel = state.channel;
    _outputs.add(
        AuraOutput(sentence, channel, proactive: proactive, urgent: urgent));
    if (channel == OutputChannel.silent) return;
    _setPhase(AuraPhase.speaking);
    await tts.speak(sentence, channel: channel);
  }

  /// Feed every context signal here. Returns the decision for logging/UI.
  Future<InterventionDecision> onSignal(ContextSignal signal) async {
    if (signal.kind == SignalKind.email) {
      unawaited(contextEvent(signal.summary));
    }
    final wasBusy = estimator.state.focusMode || estimator.state.sleeping;
    estimator.update(signal);
    final nowFree = !estimator.state.focusMode && !estimator.state.sleeping;
    if (wasBusy && nowFree && _held.isNotEmpty) {
      // The call / film / focus is over: what was kept aside, in one go.
      final held = _held.take(3).map((s) => s.summary).join('. ');
      final more = _held.length > 3 ? ' E altre ${_held.length - 3} cose.' : '';
      _held.clear();
      final text = 'Mentre eri occupato: $held.$more';
      if (_current == AuraPhase.idle) {
        await _speakSentence(text, _generation, proactive: true);
        if (_current == AuraPhase.speaking) _setPhase(AuraPhase.idle);
      } else {
        // Aura is busy talking or listening: on screen, never lost.
        _outputs.add(AuraOutput(text, OutputChannel.silent, proactive: true));
      }
    }
    // "Busy / free again" only changes the state: nothing to say about it.
    if (signal.data.containsKey('busy')) {
      return const InterventionDecision(
          InterventionAction.drop, 0, 'stato utente');
    }
    _recent.add(signal);
    if (_recent.length > 50) _recent.removeAt(0);

    if (mutedKinds.contains(signal.kind) && signal.urgency < 0.9) {
      return const InterventionDecision(
          InterventionAction.drop, 0, 'categoria disattivata');
    }
    final decision = policy.evaluate(signal, state,
        lastIntervention: _lastIntervention, now: clock.now());
    final urgent = signal.urgency >= 0.9;
    if (guestMode) {
      // Nothing personal out loud while a guest is here.
      _held.add(signal);
      if (urgent) _wristTap(signal);
      return InterventionDecision(
          InterventionAction.hold, signal.urgency, 'ospite');
    }
    switch (decision.action) {
      case InterventionAction.speak:
        _lastIntervention = clock.now();
        if (_current == AuraPhase.idle) {
          await _speakSentence(signal.summary, _generation,
              proactive: true, urgent: urgent);
          if (_current == AuraPhase.speaking) _setPhase(AuraPhase.idle);
        } else {
          _held.add(signal);
          if (urgent) _wristTap(signal);
        }
      case InterventionAction.nudge:
        _lastIntervention = clock.now();
        _outputs.add(AuraOutput(signal.summary, OutputChannel.silent,
            proactive: true, urgent: urgent));
      case InterventionAction.hold:
        _held.add(signal);
        // Busy, driving or in a call: an urgent thing still reaches the
        // wrist, silently. Never while asleep.
        if (urgent && !state.sleeping) _wristTap(signal);
      case InterventionAction.drop:
        break;
    }
    return decision;
  }

  void _wristTap(ContextSignal signal) => _outputs.add(AuraOutput(
      signal.summary, OutputChannel.silent,
      proactive: true, urgent: true));

  Future<void> dispose() async {
    await _resets.close();
    await _guestChanges.close();
    await _phase.close();
    await _outputs.close();
  }
}
