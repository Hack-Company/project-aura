/// Ports: the only contracts between Aura's brain and the outside world.
///
/// Every platform (Android, iOS, watch, desktop, web) provides adapters for
/// these interfaces. The brain never imports platform code, so adding a new
/// device means writing adapters, not changing the brain.
library;

import 'models.dart';

/// Activation sources: wake word, earbud button, on-screen button, watch tap.
enum ActivationSource { wakeWord, earbudButton, screen, watch, proactive }

/// Always-on, on-device keyword spotter ("Aura").
abstract interface class WakeWordEngine {
  Stream<ActivationSource> get activations;
  Future<void> start();
  Future<void> stop();
}

/// Hardware media buttons (earbud tap / play-pause long press).
abstract interface class MediaButtonSource {
  Stream<ActivationSource> get presses;
}

/// Partial or final transcription.
class Transcript {
  const Transcript(this.text, {required this.isFinal});
  final String text;
  final bool isFinal;
}

/// On-device speech recognition, streaming.
abstract interface class SpeechToText {
  /// Listens until end of speech (VAD) and emits partials then one final.
  Stream<Transcript> listen({String locale = 'it-IT'});
  Future<void> cancel();
}

/// Speech synthesis. Must accept text incrementally so Aura starts talking
/// before the full answer exists.
abstract interface class TextToSpeech {
  Future<void> speak(String sentence, {required OutputChannel channel});
  Future<void> stop();
}

/// Optional for a [TextToSpeech]: starts synthesizing [sentence] now, so it
/// plays without a gap when [TextToSpeech.speak] asks for it.
abstract interface class PreparingTextToSpeech implements TextToSpeech {
  void prepare(String sentence);
}

/// A provider of context signals (calendar, notifications, health...).
abstract interface class ContextSource {
  SignalKind get kind;

  /// False when the OS does not allow it (e.g. SMS on iOS) or the user
  /// did not grant permission. The brain degrades gracefully.
  Future<bool> isAvailable();
  Stream<ContextSignal> get signals;
}

/// Chunk of a streamed model answer.
class LlmDelta {
  const LlmDelta(this.text, {this.done = false});
  final String text;
  final bool done;
}

/// Model tiers. The router picks the cheapest one able to answer.
enum ModelTier {
  /// Fast, cheap model for most turns.
  fast,

  /// Stronger model for complex reasoning or planning.
  smart,
}

class LlmRequest {
  const LlmRequest({
    required this.system,
    required this.turns,
    this.tier = ModelTier.fast,
    this.maxTokens = 300,
    this.notes = '',
    this.tools = const [],
    this.toolsDisabled = false,
    this.preferredTools = const [],
  });

  /// Actions Aura learned fit this kind of request (from past ones that
  /// went well), best first: local models try them first.
  final List<String> preferredTools;

  /// The [tools] are described (so the request starts like an answer and a
  /// local model reuses what it already read) but must not be called.
  final bool toolsDisabled;

  /// What Aura can do during this answer; models that support tools call
  /// them and keep talking with the result. Others ignore them.
  final List<AuraTool> tools;
  final String system;

  /// Facts for this answer (today's date, remembered things), also inside
  /// [system]. Small on-device models follow them better next to the
  /// question, so local clients may repeat them there.
  final String notes;
  final List<Turn> turns;
  final ModelTier tier;
  final int maxTokens;
}

/// Something Aura can do on her own (set a timer, remember a fact, call
/// someone...), offered to the model as a tool.
abstract interface class AuraTool {
  /// snake_case, unique.
  String get name;

  /// For the model: what it does and when to use it.
  String get description;

  /// JSON Schema of the input object.
  Map<String, Object?> get inputSchema;

  /// Does it and returns a short result for the model ("timer avviato").
  Future<String> run(Map<String, Object?> input);
}

/// Start of a tool result that is a picture (a screenshot): the rest is the
/// JPEG in base64. Models that can see get the image itself.
const toolImagePrefix = '[immagine jpeg base64] ';

/// A tool from a plain function.
class FunctionTool implements AuraTool {
  const FunctionTool({
    required this.name,
    required this.description,
    required this.inputSchema,
    required Future<String> Function(Map<String, Object?> input) run,
  }) : _run = run;
  @override
  final String name;
  @override
  final String description;
  @override
  final Map<String, Object?> inputSchema;
  final Future<String> Function(Map<String, Object?> input) _run;
  @override
  Future<String> run(Map<String, Object?> input) => _run(input);
}

/// Cloud language model, always streamed.
abstract interface class LlmClient {
  Stream<LlmDelta> stream(LlmRequest request);
}

/// Encrypted on-device memory (preferences, facts, history).
abstract interface class MemoryStore {
  Future<void> remember(String key, String value);
  Future<String?> recall(String key);
  Future<Map<String, String>> all();
  Future<void> forget(String key);

  /// GDPR: full export and full erase, always available to the user.
  Future<String> exportJson();
  Future<void> eraseAll();
}

/// Clock abstraction for testability.
abstract interface class Clock {
  DateTime now();
}

class SystemClock implements Clock {
  const SystemClock();
  @override
  DateTime now() => DateTime.now();
}
