/// The on-device brain: a small open model run by llama.cpp (llamadart).
/// Free, private and offline; on phones it is slower and less clever than
/// the cloud model, so answers stay short.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';
import 'package:llamadart/llamadart.dart';

import '../game_mode.dart';
import 'crash_guard.dart';
import 'model_store.dart';

class LocalLlmClient implements LlmClient {
  LocalLlmClient(
    this._models, {
    this.model = SpeechModel.offlineBrain,
    this.mobile = false,
    this.thermal,
    this.gpu = false,
  });

  /// PC with a dedicated graphics card: try it first, fall back to the CPU.
  final bool gpu;

  /// Where the brain runs, for the settings ("scheda video" or "CPU").
  String device = '';

  /// Screen vision on (Impostazioni › Vista dello schermo): the eyes are
  /// loaded with the brain. Off saves about 0,7 GB of video memory.
  bool eyesOn = true;

  /// Phone temperature (Android thermal status), checked before each answer.
  final Future<int> Function()? thermal;

  final ModelStore _models;
  final SpeechModel model;

  /// Phones: smaller context and shorter answers, to limit memory and heat.
  final bool mobile;
  Future<LlamaEngine>? _engine;

  /// Why the model could not start or answer, for the settings page.
  Object? lastError;

  /// Brain tuning chosen by the self-improvement at rest (see [variants]).
  String variant = 'base';

  /// Tunings the self-improvement compares on the user's real requests.
  static const variants = ['base', 'focus', 'wide', 'calm'];

  int get _toolsMax => switch (variant) {
    'focus' => _gpuLoaded ? 8 : 5,
    'wide' => _gpuLoaded ? 12 : 8,
    _ => _gpuLoaded ? 10 : 6,
  };

  double get _temp => switch (variant) {
    'focus' => 0.4,
    'calm' => 0.3,
    'wide' => 0.6,
    _ => 0.7,
  };

  /// Which action the model picks for [question] among [tools], without
  /// doing it, and how long it took (ms): the bench of the self-tuning.
  Future<(String?, int)> probeTool(
    String question,
    List<AuraTool> tools, {
    String? withVariant,
  }) async {
    final keep = variant;
    if (withVariant != null) variant = withVariant;
    String? picked;
    final watch = Stopwatch()..start();
    try {
      final stubs = [
        for (final t in tools)
          FunctionTool(
            name: t.name,
            description: t.description,
            inputSchema: t.inputSchema,
            run: (_) async {
              picked ??= t.name;
              return 'fatto';
            },
          ),
      ];
      await for (final _ in stream(
        LlmRequest(
          system: 'Sei Aura, assistente. Usa un\'azione se serve.',
          turns: [Turn(TurnRole.user, question, at: DateTime.now())],
          tools: stubs,
          maxTokens: 24,
        ),
      )) {
        if (picked != null) break;
      }
    } finally {
      variant = keep;
    }
    return (picked, watch.elapsedMilliseconds);
  }

  /// Loads the model in advance so the first answer is not slow.
  Future<void> warmUp() async {
    try {
      await _load();
    } catch (_) {
      _engine = null;
      rethrow;
    }
  }

  Future<LlamaEngine> _load() => _engine ??= () async {
    final engine = await _loadModel();
    // PC: the eyes, if downloaded, so the model can read screenshots.
    final eyes = SpeechModel.visionFor(model);
    // On the card the eyes take video memory too: guarded, so a driver
    // crash there switches only them off, not the whole brain.
    const eyesStep = 'vista sulla scheda video';
    final onCard = device.startsWith('scheda');
    if (!mobile &&
        eyesOn &&
        eyes != null &&
        !(onCard && eyesLeftOff) &&
        await _models.isReady(eyes) &&
        !(onCard && await CrashGuard.isOff(eyesStep))) {
      try {
        final path = await _models.path(eyes, eyes.files.first);
        Future<void> load() =>
            engine.loadMultimodalProjectorSource(ModelSource.path(path));
        await (onCard ? CrashGuard.guard(eyesStep, load) : load());
        vision = true;
      } catch (e) {
        // ignore: avoid_print
        print('Vista non disponibile: $e');
      }
    }
    return engine;
  }();

  /// The model can see images (screenshots).
  bool vision = false;

  /// Threads for the CPU: half the cores at most (never all of them, on
  /// any PC), at most 6, so voice, screen and the user's own
  /// programs always have room.
  static int get _pcThreads => pcThreadsFor(Platform.numberOfProcessors);

  static int pcThreadsFor(int cores) => (cores ~/ 2).clamp(1, 6);

  /// Where the brain runs and why, for "Tempi e consumi".
  static String status = 'cervello locale non caricato';

  /// Video memory of the card, set by the app (0 = unknown: all layers).
  int vramBytes = 0;

  /// The card to use (llama.cpp's index), set by the app. Without it
  /// llama.cpp splits the layers over every card, the integrated one too,
  /// which then does most of the work at 100%.
  int? gpuIndex;

  /// How many layers to try on the graphics card, best first: all of them
  /// when the model fits with room for the screen's eyes and the working
  /// memory, else the share that fits, then smaller shares.
  /// Kept free on the card: Windows' own use of it and the context.
  static const cardReserve = 1100 * 1024 * 1024;

  /// The brain comes first: when it fits the card only without its eyes,
  /// the eyes stay off and the whole brain goes on the card (on a 4 GB
  /// card the eyes pushed a third of the 4B onto the processor, slow at
  /// every answer, for screenshots read once in a while).
  static bool eyesCrowdOut(int weightBytes, int eyesBytes, int vramBytes) =>
      vramBytes > 0 &&
      eyesBytes > 0 &&
      vramBytes - cardReserve >= weightBytes &&
      vramBytes - cardReserve < weightBytes + eyesBytes;

  /// The eyes were left off to keep the brain whole on the card.
  bool eyesLeftOff = false;

  static List<int> gpuLayerPlan(
    int neededBytes,
    int vramBytes, {
    int layers = 40,
    int? weightBytes,
  }) {
    if (vramBytes <= 0) return const [-1, 24, 12];
    final room = vramBytes - cardReserve;
    if (room >= neededBytes) return [-1, layers * 3 ~/ 4, layers ~/ 2];
    // What is left for the layers once the rest (the eyes) is placed.
    final weights = weightBytes ?? neededBytes;
    final forLayers = room - (neededBytes - weights);
    final fit = (layers * forLayers / weights).floor();
    if (fit < 4) return const [];
    return [fit, fit * 2 ~/ 3, fit ~/ 3];
  }

  Future<LlamaEngine> _loadModel() async {
    final file = await _models.path(model, model.files.first);
    if (gpu && !gameMode.value && !await CrashGuard.isOff(gpuStep)) {
      // A GPU driver can take the whole app down instead of throwing: the
      // step is guarded, so a crash makes the next start use the CPU.
      final size = await File(file).length();
      final count = await ggufBlockCount(file) ?? 40;
      // The eyes go on the card too, with room to read a screenshot.
      final eyes = SpeechModel.visionFor(model);
      var eyesBytes = 0;
      if (eyes != null && await _models.isReady(eyes)) {
        eyesBytes =
            await File(await _models.path(eyes, eyes.files.first)).length() +
            512 * 1024 * 1024;
      }
      eyesLeftOff = eyesCrowdOut(size, eyesBytes, vramBytes);
      if (eyesLeftOff) eyesBytes = 0;
      for (final layers in gpuLayerPlan(
        size + eyesBytes,
        vramBytes,
        layers: count,
        weightBytes: size,
      )) {
        try {
          final engine = await CrashGuard.guard(gpuStep, () async {
            final e = await LlamaEngine.load(
              LlamaModel(ModelSource.path(file)),
              params: ModelParams(
                contextSize: 8192,
                device: ComputeDevice.gpu,
                gpuLayers: layers,
                preferredBackend: GpuBackend.vulkan,
                splitMode: gpuIndex == null
                    ? ModelSplitMode.layer
                    : ModelSplitMode.none,
                mainGpu: gpuIndex ?? 0,
                numberOfThreads: _pcThreads,
                numberOfThreadsBatch: _pcThreads,
              ),
            );
            // One word written: the driver really works.
            await e
                .create(
                  [
                    LlamaChatMessage.fromText(
                      role: LlamaChatRole.user,
                      text: 'ok',
                    ),
                  ],
                  enableThinking: false,
                  params: const GenerationParams(maxTokens: 1),
                )
                .drain<void>();
            return e;
          });
          // Partly on the processor: only the hinted actions, as there.
          _gpuLoaded = layers < 0;
          device = layers < 0
              ? 'scheda video'
              : 'scheda video ($layers livelli su $count) e processore'
                    '${layers < count * 3 ~/ 4 ? ': lento, il cervello non '
                              'sta nella scheda, meglio uno più piccolo' : ''}';
          status =
              '${model.title} su $device'
              '${eyesLeftOff ? ' (vista spenta per lasciare la scheda al '
                        'cervello)' : ''}';
          AuraLog.write('cervello: $status');
          return engine;
        } catch (e) {
          // ignore: avoid_print
          print('GPU con $layers livelli non riuscita: $e');
          status = 'scheda video non riuscita ($e)';
        }
      }
    } else if (gpu) {
      status = 'scheda video spenta: aveva chiuso l\'app';
    }
    device = 'processore';
    status =
        '${model.title} sul processore'
        '${gpu ? '' : ' (nessuna scheda video dedicata adatta)'}'
        '${status.startsWith('scheda video') ? ': $status' : ''}';
    AuraLog.write('cervello: $status');
    return LlamaEngine.load(
      LlamaModel(ModelSource.path(file)),
      // Phones: Aura only keeps the last turns of short spoken answers, so
      // a small context is enough and keeps memory low.
      params: ModelParams(
        // PC: room for the actions' descriptions and a long conversation.
        contextSize: mobile ? 2048 : 8192,
        device: _apple ? ComputeDevice.auto : ComputeDevice.cpu,
        numberOfThreads: mobile ? 3 : _pcThreads,
        numberOfThreadsBatch: mobile ? 3 : _pcThreads,
        // Smaller batches: reading the question comes in shorter bursts, so
        // the UI and audio threads still get CPU time.
        batchSize: mobile ? 256 : 512,
        microBatchSize: mobile ? 128 : 512,
      ),
    );
  }

  bool _gpuLoaded = false;

  /// The guarded step for the graphics card (loading and answering).
  static const gpuStep = 'cervello sulla scheda video';

  /// Never throws: a failure becomes a spoken explanation, so the user
  /// hears what went wrong instead of a generic line, and the next
  /// question tries to load the model again.
  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    // Answers on the card are guarded too: a driver crash there means the
    // processor from the next start. Closed however the answer ends.
    Future<void> Function()? close;
    try {
      await _load();
      if (device.startsWith('scheda')) close = await CrashGuard.open(gpuStep);
      // await-for, not yield*: errors of the inner stream must land in
      // the catch below instead of reaching the user raw.
      await for (final d in _generate(request)) {
        yield d;
      }
      lastError = null;
    } catch (e, st) {
      lastError = e;
      AuraLog.write('errore del cervello: $e');
      _engine = null;
      // ignore: avoid_print
      print('Offline brain failed: $e\n$st');
      yield LlmDelta(
        'Il mio cervello offline non è riuscito a partire. '
        'Dettaglio tecnico: ${_short(e)}. Riprovo alla prossima domanda. ',
      );
      yield const LlmDelta('', done: true);
    } finally {
      await close?.call();
    }
  }

  static String _short(Object e) {
    final t = e.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > 160 ? '${t.substring(0, 160)}…' : t;
  }

  Stream<LlmDelta> _generate(LlmRequest request) async* {
    // Hot phone: shorter answers; only when Android says it is about to
    // shut things down (critical) rest instead of cooking it. Samsung
    // reports "severe" early, while the phone is just warm.
    final heat = await (thermal?.call() ?? Future.value(0));
    voiceTrace.mark('stato termico $heat');
    if (heat >= 4) {
      yield const LlmDelta(
        'Il telefono è troppo caldo e il mio cervello si prende una pausa. '
        'Riprova tra qualche minuto.',
      );
      yield const LlmDelta('', done: true);
      return;
    }
    final engine = await _load();
    // One answer at a time: a new question (or Aura being interrupted)
    // stops the answer still running, then starts.
    final previous = _running;
    if (previous != null) {
      engine.cancelGeneration();
      await previous.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {},
      );
    }
    final running = _running = Completer<void>();
    try {
      yield* _answer(engine, request, heat);
    } finally {
      if (!running.isCompleted) running.complete();
      if (identical(_running, running)) _running = null;
    }
  }

  Completer<void>? _running;

  /// Tool rounds in one answer before the model must reply in words.
  static const maxToolRounds = 5;

  Stream<LlmDelta> _answer(
    LlamaEngine engine,
    LlmRequest request,
    int heat,
  ) async* {
    // The context (time, place, state) changes at every question: kept out
    // of the system prompt, the system prompt and the tools after it stay
    // the same and the model reuses them instead of reading them again.
    final (system, context) = splitContext(request.system);
    final notes = [
      if (context.isNotEmpty) context,
      if (request.notes.isNotEmpty) request.notes,
    ].join('; ');
    final turns = recentForLocal(request.turns);
    final messages = <LlamaChatMessage>[
      LlamaChatMessage.fromText(role: LlamaChatRole.system, text: system),
      for (final (i, t) in turns.indexed)
        LlamaChatMessage.fromText(
          role: t.role == TurnRole.user
              ? LlamaChatRole.user
              : LlamaChatRole.assistant,
          // Small models ignore facts far up in the system prompt: repeat
          // them right under the question being answered.
          text: i == turns.length - 1 && t.role == TurnRole.user
              ? '${t.text}\n\n(Note per rispondere: '
                    '${[if (notes.isNotEmpty) notes, _answerRule].join('; ')}.)'
              : t.text,
        ),
    ];
    // PC: the same actions as the cloud brain (apps, files, web...), run
    // by the model through its chat template's tool calls. Phones skip
    // them: the longer prompt costs seconds there.
    // On the processor only the actions the sentence hints at: every tool
    // described costs seconds there. A graphics card reads them all at once.
    final lastUser = request.turns.lastWhere(
      (t) => t.role == TurnRole.user,
      orElse: () => Turn(TurnRole.user, '', at: DateTime.now()),
    );
    final tools = mobile
        ? const <AuraTool>[]
        // Even on the card every description costs time before the first
        // word: only the hinted ones, a few more there.
        : withPreferred(
            request.tools,
            pickTools(request.tools, lastUser.text, max: _toolsMax),
            request.preferredTools,
            _toolsMax,
          );
    final byName = {for (final t in tools) t.name: t};
    final defs = [
      for (final t in tools)
        // Qwen's chat format takes tools described parameter by parameter.
        ToolDefinition(
          name: t.name,
          description: t.description,
          parameters: toolParams(t.inputSchema),
        ),
    ];
    // A clear command on the first round: the model must act, not guess.
    final clear = request.toolsDisabled
        ? null
        : clearTool(tools, lastUser.text);
    Stream<LlamaCompletionChunk> chunks(bool withTools, {bool force = false}) =>
        engine.create(
          messages,
          // Described even when they must not be used, so the prompt starts
          // the same as the previous answer and the model reuses it.
          tools: defs.isNotEmpty ? defs : null,
          toolChoice: !withTools || request.toolsDisabled
              ? ToolChoice.none
              : force
              ? ToolChoice.required
              : ToolChoice.auto,
          // Spoken answers: no hidden reasoning, it would only add delay.
          enableThinking: false,
          params: GenerationParams(
            maxTokens: !mobile
                ? request.maxTokens
                : heat >= 3
                ? 60
                : (request.maxTokens > 120 ? 120 : request.maxTokens),
            temp: _temp,
            topP: 0.8,
            topK: 20,
            penalty: 1.05,
          ),
        );
    // Runs the model's calls and adds them, with their results, to the
    // conversation.
    Future<void> runCalls(List<LlamaToolCallContent> reply) async {
      messages.add(
        LlamaChatMessage.withContent(
          role: LlamaChatRole.assistant,
          content: reply,
        ),
      );
      for (final call in reply) {
        final tool = byName[call.name];
        voiceTrace.mark('azione ${call.name}');
        String out;
        try {
          out = tool == null
              ? 'strumento sconosciuto'
              : await tool.run(Map<String, Object?>.from(call.arguments));
        } catch (e) {
          out = 'errore: ${_short(e)}';
        }
        final image = out.startsWith(toolImagePrefix);
        messages.add(
          LlamaChatMessage.withContent(
            role: LlamaChatRole.tool,
            content: [
              LlamaToolResultContent(
                id: call.id,
                name: call.name,
                result: !image
                    ? out
                    : vision
                    ? 'ecco la schermata'
                    : 'non posso vedere: la vista dello schermo non è '
                          'ancora scaricata',
                content: [
                  if (image && vision)
                    LlamaImageContent(
                      bytes: base64.decode(
                        out.substring(toolImagePrefix.length),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      }
    }

    var said = false;
    var finished = false;
    try {
      // A clear command for an action with nothing to fill in ("che tempo
      // fa", "guarda lo schermo"): done first, the model then only tells
      // the result, so it cannot answer by guessing.
      final c = clear;
      var first = 0;
      final args = c == null ? null : directArgs(c, lastUser.text);
      if (c != null && args != null) {
        await runCalls([
          LlamaToolCallContent(
            id: 'aura-0',
            name: c.name,
            arguments: args,
            rawJson: jsonEncode(args),
          ),
        ]);
        first = 1;
      }
      for (var round = first; ; round++) {
        late List<LlamaToolCallContent> reply;
        for (var attempt = 0; ; attempt++) {
          final acc = _ToolCalls();
          try {
            // After a few tool rounds the model must answer in words.
            await for (final c in chunks(
              round < maxToolRounds,
              force: round == 0 && clear != null,
            )) {
              acc.add(c);
              // Small models slip in emoji and markdown despite the prompt;
              // the voice would read them out, so drop them.
              final text = c.text.replaceAll(_unspeakable, '');
              if (text.isNotEmpty) {
                said = true;
                yield LlmDelta(text);
              }
            }
            reply = acc.calls;
            break;
          } on LlamaException catch (e) {
            // The answer just stopped is still winding down: wait for it.
            if (said || attempt >= 50 || !'$e'.contains('in progress')) {
              rethrow;
            }
            engine.cancelGeneration();
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        }
        if (reply.isEmpty || request.toolsDisabled) break;
        await runCalls(reply);
      }
      finished = true;
    } finally {
      // Cut short (Aura interrupted): stop the model writing on its own.
      if (!finished) engine.cancelGeneration();
    }
    yield const LlmDelta('', done: true);
  }

  static final _unspeakable = RegExp(
    r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}\u{200D}*#_`]',
    unicode: true,
  );

  static bool get _apple => Platform.isMacOS || Platform.isIOS;

  Future<void> dispose() async {
    final e = _engine;
    _engine = null;
    if (e == null) return;
    final engine = await e;
    // An answer still being written (a morning briefing, a learning pass):
    // stop it first, or freeing the model waits for it.
    engine.cancelGeneration();
    await _running?.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {},
    );
    await engine.dispose().timeout(
      const Duration(seconds: 20),
      onTimeout: () {},
    );
  }
}

/// Small models drift to earlier answers and fill gaps with made-up
/// facts: said right under each question.
const _answerRule =
    'rispondi solo a questa frase, senza ripetere cose dette prima; '
    'notizie, dati e fatti solo se vengono da uno strumento o dalle note, '
    'altrimenti dì che non lo sai';

/// Words that call for each action. On the processor every tool described
/// costs seconds of reading, so only the ones the sentence hints at go in.
const _toolHints = <String, List<String>>{
  'luminosita': ['luminosit', 'luce dello schermo', 'schermo più'],
  'blocca_pc': ['blocca', 'blocco'],
  'modalita_gioco': ['gioco', 'giocare', 'gaming', 'gioca'],
  'promemoria_da_schermo': [
    'questa mail',
    'questa pagina',
    'questo documento',
    'questa cosa',
    'ricordami',
  ],
  'apri_app': ['apri', 'avvia', 'lancia', 'programma', 'app'],
  'apri_sito': ['sito', 'pagina', 'apri', 'www', '.com', '.it', 'youtube'],
  'naviga': [
    'strada',
    'percorso',
    'portami',
    'navig',
    'arrivare',
    'mappa',
    'a piedi',
    'in bici',
  ],
  'lista_aggiungi': ['lista', 'spesa', 'aggiungi', 'compra', 'comprare'],
  'lista_leggi': ['lista', 'spesa', 'cosa devo comprare'],
  'lista_togli': ['lista', 'togli', 'preso', 'comprato', 'svuota'],
  'registra_spesa': ['speso', 'pagato', 'euro', 'spesa di'],
  'riepilogo_spese': ['speso', 'spese', 'quanto ho speso', 'budget'],
  'abbonamento': ['abbonament', 'rinnov', 'netflix', 'spotify', 'palestra'],
  'abbonamenti': ['abbonament', 'rinnov'],
  'abitudine': [
    'acqua',
    'bevuto',
    'bicchier',
    'sport',
    'allenat',
    'obiettivo',
    'abitudin',
  ],
  'abitudini_oggi': ['abitudin', 'obiettiv', 'come vado'],
  'promemoria_luogo': [
    'quando arrivo',
    'quando sono',
    'quando esco',
    'arrivo a casa',
  ],
  'traccia_pacco': ['pacco', 'spedizion', 'tracking', 'corriere'],
  'modalita_guida': ['guida', 'guidando', 'in macchina', 'in auto'],
  'modalita_ospite': ['ospite', 'ospiti', 'non sono solo', 'torna normale'],
  'riepilogo_settimana': ['settimana', 'settimanale'],
  'converti_valuta': ['valut', 'dollar', 'euro', 'sterlin', 'cambio', 'yen'],
  'imposta_casa': ['sono a casa', 'vivo qui'],
  'trova_buco': ['buco', 'libero', 'tempo libero', 'quando posso'],
  'pianifica_giornata': ['organizz', 'pianific', 'piano della giornata'],
  'riassunto_gruppi': ['gruppo', 'gruppi', 'chat di gruppo'],
  'trova_file_per_contenuto': [
    'trova il file',
    'trova il documento',
    'dove parlavo',
    'file dove',
  ],
  'foto_scontrino': ['scontrino', 'fotograf', 'foto', 'bolletta'],
  'documento': [
    'document',
    'dett',
    'scrivi una lettera',
    'verbale',
    'salva il',
  ],
  'traffico': ['traffico', 'quanto ci metto', 'coda', 'in macchina'],
  'come_funziona_aura': [
    'dove salv',
    'dove trovo',
    'come si fa',
    'funzion',
    'impostazion',
  ],
  'apri_cartella_aura': ['cartella', 'export', 'log'],
  'nuova_conversazione': ['svuota', 'nuova conversazione', 'ricominci'],
  'azzera_memoria': ['azzera', 'reset', 'cancella tutto', 'da zero'],
  'apri_percorso': ['google maps', 'waze', 'percorso', 'portami', 'navigat'],
  'trova_telefono': ['telefono', 'cellulare', 'squill'],
  'cerca_ricordi': [
    'cosa mi ha detto',
    'ricordi',
    'ti ricordi',
    'avevo detto',
    'quando ho',
  ],
  'concentrazione': ['concentra', 'focus', 'lavorare senza', 'distrazion'],
  'appunti_chiamate': ['appunti', 'chiamat', 'videochiamat', 'riunion'],
  'diario': ['diario', 'giornata', 'oggi è stata'],
  'notiziario': ['notiziario', 'notizie', 'aggiornami', 'cosa succede'],
  'timer': ['timer', 'minut', 'secondi', 'conto alla rovescia'],
  'sveglia': ['sveglia', 'svegliami'],
  'promemoria': ['ricordami', 'promemoria', 'sveglia', 'svegliami', 'avvisami'],
  'elenca_promemoria': ['promemoria', 'sveglie', 'timer', 'ricordar'],
  'modifica_promemoria': [
    'promemoria',
    'nota',
    'aggiungi',
    'sposta',
    'cambia',
    'timer',
    'sveglia',
  ],
  'conversazione_libera': [
    'parliamo',
    'chiacchier',
    'compagnia',
    'conversazione libera',
  ],
  'allenamento_colloquio': ['colloquio', 'intervista', 'selezion'],
  'backup_memoria': ['backup', 'copia di sicurezza'],
  'cancella_promemoria': ['cancella', 'togli', 'elimina', 'annulla'],
  'briefing': [
    'briefing',
    'buongiorno',
    'cosa mi aspetta',
    'riepilogo',
    'impegn',
    'agenda',
  ],
  'ricorda': ['ricorda', 'memorizza', 'tieni a mente', 'mi chiamo'],
  'cerca_file': ['file', 'document', 'cartella', 'trova', 'cerca', 'foto'],
  'apri_file': ['file', 'document', 'apri', 'foto'],
  'leggi_file': ['file', 'document', 'leggi', 'riassum'],
  'elenca_finestre': ['finestr', 'aperto', 'aperti', 'aperte'],
  'mostra_finestra': ['finestr', 'passa a', 'torna a', 'mostra', 'primo piano'],
  'media': [
    'musica',
    'canzone',
    'brano',
    'pausa',
    'play',
    'riprendi',
    'avanti',
    'indietro',
    'volume',
    'muto',
    'alza',
    'abbassa',
    'stop',
    'video',
    'successiv',
    'precedent',
  ],
  'imposta_volume': ['volume', 'alza', 'abbassa', 'per cento', '%'],
  'cosa_suona': ['suona', 'canzone', 'brano', 'ascoltando', 'musica'],
  'scrivi_testo': ['scrivi', 'detta', 'dettatura', 'digita'],
  'guarda_schermo': [
    'schermo',
    'guarda',
    'vedi',
    'errore',
    'finestra',
    'leggimi',
  ],
  'stato_pc': [
    'batteria',
    'disco',
    'spazio',
    'memoria',
    'computer',
    'pc',
    'bloccat',
    'lento',
  ],
  'cerca_web': [
    'chi è',
    'chi era',
    'cos\'è',
    'cosa è',
    'cerca',
    'quando è',
    'dove si trova',
    'storia',
    'spiegami',
    'informazioni',
  ],
  'notizie': [
    'notizi',
    'news',
    'ultime',
    'novità',
    'attualità',
    'giornale',
    'titoli',
    'cronaca',
    'cosa succede',
    'successo oggi',
  ],
  'leggi_pagina': ['pagina', 'articolo', 'sito', 'link', 'http'],
  'crea_routine': ['routine', 'modalità', 'quando dico'],
  'avvia_routine': ['routine', 'modalità'],
  'non_disturbare': ['disturbare', 'silenzio', 'concentr', 'notifiche'],
  'casa': [
    'luce',
    'luci',
    'lampad',
    'presa',
    'tapparell',
    'termostat',
    'riscaldamento',
    'casa',
    'accendi',
    'spegni',
    'scena',
    'gradi in',
  ],
  'agenda': [
    'agenda',
    'impegn',
    'calendario',
    'appuntament',
    'riunion',
    'oggi',
    'domani',
    'settimana',
    'cosa ho',
  ],
  'nuovo_evento': [
    'appuntamento',
    'evento',
    'calendario',
    'segna',
    'fissa',
    'aggiungi',
  ],
  'email_non_lette': ['email', 'mail', 'posta', 'messaggi'],
  'scrivi_email': ['email', 'mail', 'scrivi a', 'manda'],
  'leggi_email': [
    'leggi la mail',
    'leggimi la mail',
    'leggi l\'email',
    'leggimi l\'email',
    'cosa dice la mail',
    'rispondi',
  ],
  'testo_copiato': ['copiato', 'selezionato', 'appunti', 'questo testo'],
  'note': ['annota', 'note', 'appunta'],
  'calcola': [
    'quanto fa',
    'quanto è',
    'calcola',
    ' per ',
    ' più ',
    ' meno ',
    'diviso',
    'radice',
    'percent',
    '%',
  ],
  'meteo': [
    'meteo',
    'previsioni',
    'tempo fa',
    'che tempo',
    'piove',
    'pioggia',
    'gradi',
    'caldo',
    'freddo',
    'neve',
    'sole',
    'ombrello',
    'temperatura',
  ],
};

/// The input of [tool] when the sentence holds all of it, so the action
/// runs without the model filling it in (small models mangle names:
/// "Riccione" came out as "Ricci"). Null when the model must fill it.
/// "che tempo fa" -> {}, "meteo per riccione" -> {citta: Riccione}.
Map<String, Object?>? directArgs(AuraTool tool, String text) {
  if (((tool.inputSchema['required'] as List?) ?? const []).isNotEmpty) {
    return null;
  }
  final props = (tool.inputSchema['properties'] as Map?) ?? const {};
  if (props.isEmpty) return const {};
  final place = placeIn(text);
  if (place == null) return const {};
  if (props.length == 1 && props.containsKey('citta')) {
    return {'citta': place};
  }
  return null;
}

const _preps = {'a', 'ad', 'in', 'per', 'su', 'di', 'da'};

const _notPlaces = {
  'oggi', 'domani', 'dopodomani', 'stasera', 'stanotte', 'stamattina', //
  'adesso', 'ora', 'subito', 'il', 'lo', 'la', 'questo', 'questa',
  'weekend', 'fine', 'settimana', 'prossima', 'prossimo', 'pomeriggio',
  'sera', 'mattina', 'favore', 'piacere', 'me', 'te', 'noi', 'casa',
};

/// The place named after "a/ad/in/per/su/di" ("meteo per riccione domani"
/// -> "Riccione"), any case; null when there is none.
String? placeIn(String text) {
  final m = RegExp(
    r"(?:^|\s)(?:a|ad|in|per|su|di|da)\s+([\p{L}'][\p{L}' -]*)",
    caseSensitive: false,
    unicode: true,
  ).allMatches(text.trim().replaceAll(RegExp(r'[?!.,;]+$'), ''));
  for (final x in m.toList().reversed) {
    var words = x.group(1)!.trim().split(RegExp(r'\s+'));
    // "di oggi a roma": the place follows the last preposition.
    final cut = words.lastIndexWhere(_preps.contains);
    if (cut >= 0) words = words.sublist(cut + 1);
    while (words.isNotEmpty && _notPlaces.contains(words.last.toLowerCase())) {
      words.removeLast();
    }
    if (words.isEmpty || _notPlaces.contains(words.first.toLowerCase())) {
      continue;
    }
    if (words.length > 3) continue;
    return [
      for (final w in words)
        w.isEmpty ? w : w[0].toUpperCase() + w.substring(1),
    ].join(' ');
  }
  return null;
}

/// The tools [text] hints at, at most [max]; with no hint, none.
/// [picked] with the actions learned for this kind of request first (they
/// may have no keyword in the sentence at all), at most [max].
List<AuraTool> withPreferred(
  List<AuraTool> all,
  List<AuraTool> picked,
  List<String> preferred,
  int max,
) {
  if (preferred.isEmpty) return picked;
  final first = [for (final n in preferred) ...all.where((t) => t.name == n)];
  return [
    ...first,
    ...picked.where((t) => !preferred.contains(t.name)),
  ].take(max).toList();
}

List<AuraTool> pickTools(List<AuraTool> tools, String text, {int max = 6}) => [
  for (final s in scoreTools(tools, text).take(max)) s.$2,
];

/// The one tool the sentence clearly asks for ("guarda lo schermo e dimmi
/// cosa vedi"), which the model must then use instead of guessing.
AuraTool? clearTool(List<AuraTool> tools, String text) {
  final s = scoreTools(tools, text);
  if (s.isEmpty || s.first.$1 < 2) return null;
  if (s.length > 1 && s[1].$1 == s.first.$1) return null;
  return s.first.$2;
}

/// Tools with how many of their hints [text] contains, best first.
List<(int, AuraTool)> scoreTools(List<AuraTool> tools, String text) {
  final t = text.toLowerCase();
  final scored = <(int, AuraTool)>[];
  for (final tool in tools) {
    final hints =
        _toolHints[tool.name] ??
        tool.description
            .toLowerCase()
            .split(RegExp(r'[^\p{L}]+', unicode: true))
            .where((w) => w.length >= 6)
            .map((w) => w.substring(0, 5))
            .toList();
    // The action named outright ("il meteo di Riccione") weighs more than
    // a generic hint ("cerca").
    final named = !tool.name.contains('_') && t.contains(tool.name) ? 2 : 0;
    final score = hints.where(t.contains).length + named;
    if (score > 0) scored.add((score, tool));
  }
  scored.sort((a, b) => b.$1.compareTo(a.$1));
  return scored;
}

/// A JSON Schema object as llamadart parameters (types used by Aura's
/// tools: string, integer, number, boolean, enum, array, object).
List<ToolParam> toolParams(Map<String, Object?> schema) {
  final props = (schema['properties'] as Map?) ?? const {};
  final required = ((schema['required'] as List?) ?? const []).toSet();
  return [
    for (final MapEntry(:key, :value) in props.entries)
      _param(
        '$key',
        (value as Map).cast<String, Object?>(),
        required.contains(key),
      ),
  ];
}

ToolParam _param(String name, Map<String, Object?> s, bool required) {
  final d = s['description'] as String?;
  final values = s['enum'] as List?;
  if (values != null) {
    return ToolParam.enumType(
      name,
      values: [for (final v in values) '$v'],
      description: d,
      required: required,
    );
  }
  return switch (s['type']) {
    'integer' => ToolParam.integer(name, description: d, required: required),
    'number' => ToolParam.number(name, description: d, required: required),
    'boolean' => ToolParam.boolean(name, description: d, required: required),
    'array' => ToolParam.array(
      name,
      itemType: _param(
        'item',
        ((s['items'] as Map?) ?? const {'type': 'string'})
            .cast<String, Object?>(),
        false,
      ),
      description: d,
      required: required,
    ),
    'object' => ToolParam.object(
      name,
      properties: toolParams(s),
      description: d,
      required: required,
    ),
    _ => ToolParam.string(name, description: d, required: required),
  };
}

/// The system prompt without its "Contesto attuale" part, and that part.
(String, String) splitContext(String system) {
  final i = system.indexOf('Contesto attuale');
  if (i < 0) return (system, '');
  return (system.substring(0, i).trimRight(), system.substring(i).trim());
}

/// Tool calls streamed in fragments, put back together by index.
class _ToolCalls {
  final _byIndex = <int, (String?, StringBuffer, StringBuffer)>{};

  void add(LlamaCompletionChunk c) {
    for (final f in c.toolCalls) {
      final b = _byIndex.putIfAbsent(
        f.index,
        () => (f.id, StringBuffer(), StringBuffer()),
      );
      if (f.id != null && b.$1 == null) _byIndex[f.index] = (f.id, b.$2, b.$3);
      b.$2.write(f.function?.name ?? '');
      b.$3.write(f.function?.arguments ?? '');
    }
  }

  List<LlamaToolCallContent> get calls => [
    for (final (id, name, args) in _byIndex.values)
      if (name.isNotEmpty)
        LlamaToolCallContent(
          id: id,
          name: '$name',
          arguments: _args('$args'),
          rawJson: '$args',
        ),
  ];

  static Map<String, dynamic> _args(String raw) {
    try {
      final v = jsonDecode(raw.isEmpty ? '{}' : raw);
      return v is Map<String, dynamic> ? v : {};
    } catch (_) {
      return {};
    }
  }
}

/// The number of layers of a GGUF model (its `<arch>.block_count`), read
/// from the file header; null when not found.
Future<int?> ggufBlockCount(String path) async {
  final f = await File(path).open();
  try {
    // The metadata sits at the start; the tokenizer lists come after.
    final head = await f.read(8 * 1024 * 1024);
    final b = ByteData.sublistView(head);
    var at = 0;
    int u32() => b.getUint32((at += 4) - 4, Endian.little);
    int u64() => b.getUint64((at += 8) - 8, Endian.little);
    String str() {
      final n = u64();
      final s = utf8.decode(head.sublist(at, at + n), allowMalformed: true);
      at += n;
      return s;
    }

    const sizes = {
      0: 1,
      1: 1,
      2: 2,
      3: 2,
      4: 4,
      5: 4,
      6: 4,
      7: 1,
      10: 8,
      11: 8,
      12: 8,
    };
    void skip(int type) {
      if (type == 8) {
        str();
      } else if (type == 9) {
        final t = u32();
        final n = u64();
        for (var i = 0; i < n; i++) {
          skip(t);
        }
      } else {
        at += sizes[type] ?? (throw FormatException('tipo $type'));
      }
    }

    if (String.fromCharCodes(head.sublist(0, 4)) != 'GGUF') return null;
    at = 4;
    u32(); // version
    u64(); // tensors
    final kvs = u64();
    for (var i = 0; i < kvs; i++) {
      final key = str();
      final type = u32();
      if (key.endsWith('.block_count') && (type == 4 || type == 5)) {
        return u32();
      }
      skip(type);
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    await f.close();
  }
}

/// The turns a local model sees: the last three exchanges, without
/// repeated answers. Small models copy what they read above the question:
/// with ten "ho impostato il timer di 12 minuti" in view, they said it
/// again to anything. Fewer turns also mean a faster first word.
List<Turn> recentForLocal(List<Turn> turns, {int keep = 6}) {
  final last = turns.length > keep ? turns.sublist(turns.length - keep) : turns;
  final seen = <String>{};
  final out = <Turn>[];
  var dropQuestion = false;
  for (final t in last.reversed) {
    if (t.role == TurnRole.user && dropQuestion) {
      dropQuestion = false;
      continue;
    }
    dropQuestion = false;
    final k = t.text.trim().toLowerCase();
    // An answer already given later on is dropped with its question.
    if (t.role == TurnRole.aura && !seen.add(k)) {
      dropQuestion = true;
      continue;
    }
    out.add(t);
  }
  return out.reversed.toList();
}
