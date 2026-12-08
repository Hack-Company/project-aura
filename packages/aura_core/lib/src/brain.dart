/// AuraBrain: the orchestrator. Wires activation, speech, routing, model,
/// voice and proactivity together through ports only.
library;

import 'dart:async';

import 'models.dart';
import 'persona.dart';
import 'ports.dart';
import 'proactivity.dart';
import 'redactor.dart';
import 'router.dart';
import 'sentence_chunker.dart';

/// Something Aura says or shows, for the UI and the watch.
class AuraOutput {
  const AuraOutput(this.text, this.channel, {this.proactive = false});
  final String text;
  final OutputChannel channel;
  final bool proactive;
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
    this.historyLimit = 8,
    StateEstimator? estimator,
  }) : estimator = estimator ?? StateEstimator();

  final LlmClient llm;
  final TextToSpeech tts;
  final MemoryStore? memory;
  final Persona persona;
  final IntentRouter router;
  final InterventionPolicy policy;
  final Redactor redactor;
  final Clock clock;
  final StateEstimator estimator;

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
  List<ContextSignal> get held => List.unmodifiable(_held);

  void _setPhase(AuraPhase p) {
    _current = p;
    _phase.add(p);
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

  /// Main entry point for a final transcript (voice or typed).
  Future<void> handleUtterance(String text) async {
    final input = text.trim();
    if (input.isEmpty) return;
    await interrupt();
    final gen = _generation;
    _history.add(Turn(TurnRole.user, input, at: clock.now()));

    final route = router.route(input);
    switch (route) {
      case LocalRoute():
        _applyLocal(route.intent);
        final answer = router.answer(route, clock.now(), state);
        if (route.intent == LocalIntent.forgetEverything) {
          await memory?.eraseAll();
          _history.clear();
        }
        if (answer != null) await _say(answer, gen);
      case CloudRoute(:final tier):
        await _askCloud(tier, gen);
    }
    if (gen == _generation) _setPhase(AuraPhase.idle);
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

  Future<void> _askCloud(ModelTier tier, int gen) async {
    _setPhase(AuraPhase.thinking);
    final turns = _history
        .skip(_history.length > historyLimit ? _history.length - historyLimit : 0)
        .map((t) => Turn(t.role, redactor.redact(t.text), at: t.at))
        .toList();
    final request = LlmRequest(
      system: persona.systemPrompt(state, context: _cloudContext()),
      turns: turns,
      tier: tier,
      maxTokens: state.cognitiveLoad > 0.7 ? 120 : 300,
    );
    final full = StringBuffer();
    try {
      final sentences = llm
          .stream(request)
          .takeWhile((_) => gen == _generation)
          .map((d) => d.text)
          .transform(const SentenceChunker());
      await for (final sentence in sentences) {
        if (gen != _generation) break;
        full.write(full.isEmpty ? sentence : ' $sentence');
        await _speakSentence(sentence, gen);
      }
    } catch (_) {
      if (gen == _generation) {
        await _say(LocalLines().pick(LocalLines.offline), gen);
        return;
      }
    }
    if (full.isNotEmpty) {
      _history.add(Turn(TurnRole.aura, full.toString(), at: clock.now()));
    }
  }

  /// Only low-sensitivity signals, redacted, from the last 30 minutes.
  String _cloudContext() {
    final cutoff = clock.now().subtract(const Duration(minutes: 30));
    return _recent
        .where((s) => s.sensitivity != Sensitivity.high && s.at.isAfter(cutoff))
        .take(6)
        .map((s) => redactor.redact(s.summary))
        .join('; ');
  }

  Future<void> _say(String text, int gen) async {
    _history.add(Turn(TurnRole.aura, text, at: clock.now()));
    await _speakSentence(text, gen);
  }

  Future<void> _speakSentence(String sentence, int gen,
      {bool proactive = false}) async {
    if (gen != _generation) return;
    final channel = state.channel;
    _outputs.add(AuraOutput(sentence, channel, proactive: proactive));
    if (channel == OutputChannel.silent) return;
    _setPhase(AuraPhase.speaking);
    await tts.speak(sentence, channel: channel);
  }

  /// Feed every context signal here. Returns the decision for logging/UI.
  Future<InterventionDecision> onSignal(ContextSignal signal) async {
    estimator.update(signal);
    _recent.add(signal);
    if (_recent.length > 50) _recent.removeAt(0);

    final decision = policy.evaluate(signal, state,
        lastIntervention: _lastIntervention, now: clock.now());
    switch (decision.action) {
      case InterventionAction.speak:
        _lastIntervention = clock.now();
        if (_current == AuraPhase.idle) {
          await _speakSentence(signal.summary, _generation, proactive: true);
          if (_current == AuraPhase.speaking) _setPhase(AuraPhase.idle);
        } else {
          _held.add(signal);
        }
      case InterventionAction.nudge:
        _lastIntervention = clock.now();
        _outputs.add(
            AuraOutput(signal.summary, OutputChannel.silent, proactive: true));
      case InterventionAction.hold:
        _held.add(signal);
      case InterventionAction.drop:
        break;
    }
    return decision;
  }

  Future<void> dispose() async {
    await _phase.close();
    await _outputs.close();
  }
}
