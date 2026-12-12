/// The on-device brain: a small open model run by llama.cpp (llamadart).
/// Free, private and offline; on phones it is slower and less clever than
/// the cloud model, so answers stay short.
library;

import 'dart:async';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:llamadart/llamadart.dart';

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

  /// Phone temperature (Android thermal status), checked before each answer.
  final Future<int> Function()? thermal;

  final ModelStore _models;
  final SpeechModel model;

  /// Phones: smaller context and shorter answers, to limit memory and heat.
  final bool mobile;
  Future<LlamaEngine>? _engine;

  /// Why the model could not start or answer, for the settings page.
  Object? lastError;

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
    final file = await _models.path(model, model.files.first);
    if (gpu && !await _gpuCrashedBefore()) {
      // A GPU driver can take the whole app down instead of throwing: leave
      // a mark while trying, so a crash makes the next start use the CPU.
      final mark = await _gpuMark();
      await mark.writeAsString('trying');
      try {
        final engine = await LlamaEngine.load(
          LlamaModel(ModelSource.path(file)),
          params: const ModelParams(
            contextSize: 8192,
            device: ComputeDevice.gpu,
            numberOfThreads: 4,
            numberOfThreadsBatch: 4,
          ),
        );
        device = 'scheda video';
        _gpuLoaded = true;
        return engine;
      } catch (e) {
        // ignore: avoid_print
        print('GPU non disponibile, uso il processore: $e');
        await mark.delete().catchError((Object _) => mark);
      }
    }
    device = 'processore';
    return LlamaEngine.load(
      LlamaModel(ModelSource.path(file)),
      // Aura only keeps the last turns of short spoken answers, so a small
      // context is enough and keeps memory low. Four threads use the fast
      // cores and leave the rest to the app.
      params: ModelParams(
        contextSize: mobile ? 2048 : 4096,
        device: _apple ? ComputeDevice.auto : ComputeDevice.cpu,
        numberOfThreads: mobile ? 3 : 4,
        numberOfThreadsBatch: mobile ? 3 : 4,
        // Smaller batches: reading the question comes in shorter bursts, so
        // the UI and audio threads still get CPU time.
        batchSize: mobile ? 256 : 512,
        microBatchSize: mobile ? 128 : 512,
      ),
    );
  }();

  bool _gpuLoaded = false;

  Future<File> _gpuMark() async =>
      File('${(await _models.dirOf(model)).parent.path}/gpu_attempt');

  /// True when the last GPU attempt never finished (the app died in the
  /// driver): from then on this PC uses the CPU, as a "gpu_off" file says.
  Future<bool> _gpuCrashedBefore() async {
    final mark = await _gpuMark();
    final off = File('${mark.parent.path}/gpu_off');
    if (await off.exists()) return true;
    if (await mark.exists()) {
      await off.writeAsString('crash during a GPU load or answer');
      await mark.delete();
      return true;
    }
    return false;
  }

  /// The first full answer on the GPU proves it works: clear the mark.
  Future<void> _gpuProven() async {
    if (!_gpuLoaded) return;
    _gpuLoaded = false;
    final mark = await _gpuMark();
    if (await mark.exists()) await mark.delete();
  }

  /// Never throws: a failure becomes a spoken explanation, so the user
  /// hears what went wrong instead of a generic line, and the next
  /// question tries to load the model again.
  @override
  Stream<LlmDelta> stream(LlmRequest request) async* {
    try {
      yield* _generate(request);
      lastError = null;
    } catch (e, st) {
      lastError = e;
      _engine = null;
      // ignore: avoid_print
      print('Offline brain failed: $e\n$st');
      yield LlmDelta(
        'Il mio cervello offline non è riuscito a partire. '
        'Dettaglio tecnico: ${_short(e)}. Riprovo alla prossima domanda. ',
      );
      yield const LlmDelta('', done: true);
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
    final messages = [
      LlamaChatMessage.fromText(
        role: LlamaChatRole.system,
        text: request.system,
      ),
      for (final (i, t) in request.turns.indexed)
        LlamaChatMessage.fromText(
          role: t.role == TurnRole.user
              ? LlamaChatRole.user
              : LlamaChatRole.assistant,
          // Small models ignore facts far up in the system prompt: repeat
          // them right under the question being answered.
          text:
              i == request.turns.length - 1 &&
                  t.role == TurnRole.user &&
                  request.notes.isNotEmpty
              ? '${t.text}\n\n(Note per rispondere: ${request.notes}.)'
              : t.text,
        ),
    ];
    final chunks = engine.create(
      messages,
      // Spoken answers: no hidden reasoning, it would only add delay.
      enableThinking: false,
      params: GenerationParams(
        maxTokens: !mobile
            ? request.maxTokens
            : heat >= 3
            ? 60
            : (request.maxTokens > 120 ? 120 : request.maxTokens),
        temp: 0.7,
        topP: 0.8,
        topK: 20,
        penalty: 1.05,
      ),
    );
    await for (final c in chunks) {
      // Small models slip in emoji and markdown despite the prompt; the
      // voice would read them out, so drop them.
      final text = c.text.replaceAll(_unspeakable, '');
      if (text.isNotEmpty) yield LlmDelta(text);
    }
    await _gpuProven();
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
    if (e != null) await (await e).dispose();
  }
}
