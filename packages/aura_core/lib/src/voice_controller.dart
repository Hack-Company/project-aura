/// Hands-free loop: activation → listen → think → speak → listen again
/// (a conversation) → back to standby after silence.
/// Pure Dart, driven only by ports, so the same loop runs on phone, tablet,
/// desktop and web with different adapters.
library;

import 'dart:async';

import 'brain.dart';
import 'models.dart';
import 'ports.dart';
import 'trace.dart';

class VoiceController {
  VoiceController({
    required this.brain,
    required this.stt,
    this.wakeWord,
    this.buttons = const [],
    this.locale = 'it-IT',
  });

  final AuraBrain brain;
  final SpeechToText stt;
  final WakeWordEngine? wakeWord;
  final List<MediaButtonSource> buttons;

  /// Recognizer locale; follows the language chosen in settings.
  String locale;

  final _partials = StreamController<String>.broadcast();
  final _heard = StreamController<String>.broadcast();
  final _subs = <StreamSubscription<Object?>>[];
  bool _listening = false;
  bool _running = false;
  int _conversation = 0;

  /// Live transcription for the UI.
  Stream<String> get partials => _partials.stream;

  /// What the user said, once per turn, for the chat.
  Stream<String> get heard => _heard.stream;
  bool get isListening => _listening;

  Future<void> start() async {
    if (_running) return;
    _running = true;
    brain.onFreeTalk = (on) => on ? startFreeTalk() : endFreeTalk();
    final ww = wakeWord;
    if (ww != null) {
      _subs.add(ww.activations.listen(activate));
      await ww.start();
    }
    for (final b in buttons) {
      _subs.add(b.presses.listen(activate));
    }
  }

  /// Any activation: wake word, earbud button, screen, watch.
  /// While Aura talks, an activation means "stop and listen to me".
  ///
  /// Then it is a conversation: after each answer Aura keeps listening, no
  /// need to say "Aura" again, until the user stays silent or says goodbye.
  /// While she answers the wake word stays on, so "Aura" interrupts her.
  Future<void> activate([
    ActivationSource source = ActivationSource.screen,
  ]) async {
    if (_listening) {
      // Second press while listening = cancel.
      await endConversation();
      return;
    }
    // Claim the conversation first: the one being interrupted must see it
    // is no longer current as soon as its answer stops.
    final id = ++_conversation;
    if (brain.phase == AuraPhase.speaking ||
        brain.phase == AuraPhase.thinking) {
      await brain.interrupt();
    }
    voiceTrace.start('attivazione (${source.name})');
    var followUp = false;
    var lastHeard = DateTime.now();
    _loop = id;
    while (id == _conversation) {
      final text = await _listenOnce(source, followUp || freeTalk);
      if (id != _conversation) break;
      if (text == null) {
        // Free conversation: pauses are part of talking, until a long
        // silence ends it.
        if (freeTalk && DateTime.now().difference(lastHeard) < freeTalkIdle) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
          continue;
        }
        if (freeTalk) {
          _setFreeTalk(false);
          brain.notice('Chiacchierata finita: non ti sento da un po\'.');
        }
        break;
      }
      lastHeard = DateTime.now();
      _heard.add(text);
      // Barge-in: "Aura" or the button interrupt her while she answers.
      if (_running) await wakeWord?.start();
      // In a free conversation the user talks to Aura on purpose.
      await brain.handleUtterance(text, overheard: followUp && !freeTalk);
      // A new activation took over (barge-in): it owns the loop now.
      if (id != _conversation) return;
      voiceTrace.mark('risposta finita');
      if (_goodbye.hasMatch(text.trim())) {
        if (freeTalk) _setFreeTalk(false);
        break;
      }
      // Background audio (TV, other people): stop listening, unless the
      // user asked for a free conversation.
      if (brain.lastIgnored && !freeTalk) break;
      followUp = true;
      voiceTrace.start('continuo ad ascoltare');
    }
    if (_loop == id) _loop = -1;
    if (id != _conversation) return;
    voiceTrace.mark('conversazione finita');
    if (_running) await wakeWord?.start();
    voiceTrace.mark('parola chiave di nuovo attiva');
  }

  /// Meeting notes: while [keepGoing], everything heard is transcribed to
  /// [onText] and not answered (no wake word: the microphone is busy).
  /// Ends the current conversation first and waits for Aura to be quiet.
  Future<void> transcribe({
    required bool Function() keepGoing,
    required void Function(String text) onText,
  }) async {
    final id = ++_conversation;
    while (brain.phase == AuraPhase.speaking ||
        brain.phase == AuraPhase.thinking) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    _transcribing = true;
    try {
      while (keepGoing() && id == _conversation) {
        final text = await _listenOnce(ActivationSource.screen, true);
        if (id != _conversation) break;
        if (text != null) {
          _heard.add(text);
          onText(text);
        } else {
          // Silence: a short rest so a broken microphone never spins.
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
      }
    } finally {
      _transcribing = false;
      if (_running && id == _conversation) await wakeWord?.start();
    }
  }

  bool _transcribing = false;
  bool get isTranscribing => _transcribing;

  // --- Free conversation ---------------------------------------------------

  /// "Parliamo un po'": the microphone stays open between turns, no "Aura"
  /// needed, until a goodbye, [freeTalkIdle] of silence or [endFreeTalk].
  bool freeTalk = false;
  Duration freeTalkIdle = const Duration(minutes: 2);
  final _freeTalkChanges = StreamController<bool>.broadcast();
  Stream<bool> get freeTalkChanges => _freeTalkChanges.stream;

  void _setFreeTalk(bool on) {
    freeTalk = on;
    brain.freeTalk = on;
    _freeTalkChanges.add(on);
  }

  /// Starts it; waits for Aura to finish what she is saying first.
  Future<void> startFreeTalk() async {
    _setFreeTalk(true);
    while (brain.phase == AuraPhase.speaking ||
        brain.phase == AuraPhase.thinking) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    // Said by voice: the conversation already going on just carries on.
    if (_loop == _conversation) return;
    unawaited(activate());
  }

  /// The conversation whose listening loop is running.
  int _loop = -1;

  Future<void> endFreeTalk() async {
    if (!freeTalk) return;
    _setFreeTalk(false);
    await endConversation();
  }

  /// The user typed instead: the voice conversation is over, so that no
  /// sound picked up meanwhile interrupts the typed question's answer.
  Future<void> endConversation() async {
    _conversation++;
    if (_listening) await stt.cancel();
    if (_running) await wakeWord?.start();
  }

  /// "Grazie", "basta così", "a dopo"...: the conversation is over.
  static final _goodbye = RegExp(
    r'^(ok(ay)?[, ]*)?(grazie( mille)?|basta( così)?|a (dopo|più tardi)|'
    r'ciao( ciao)?|niente|nient.altro|è tutto|fine|a posto così|perfetto,? grazie)[.!]?$',
    caseSensitive: false,
  );

  /// One turn of listening. Null when nothing was said.
  Future<String?> _listenOnce(ActivationSource source, bool followUp) async {
    _listening = true;
    // The microphone is exclusive on most platforms: pause the spotter.
    await wakeWord?.stop();
    voiceTrace.mark('parola chiave in pausa');
    String finalText = '';
    String lastPartial = '';
    Object? error;
    try {
      brain.setListening(true);
      var first = true;
      await for (final t in stt.listen(locale: locale)) {
        if (first) voiceTrace.mark('primo segnale dall\'ascolto');
        first = false;
        _partials.add(t.text);
        if (t.text.trim().isNotEmpty) lastPartial = t.text;
        if (t.isFinal) {
          voiceTrace.mark('trascritto');
          finalText = t.text;
          break;
        }
      }
    } catch (e) {
      error = e;
    } finally {
      _listening = false;
      brain.setListening(false);
    }
    // Some recognizers end without a final result: the last partial is
    // what the user said.
    if (finalText.trim().isEmpty) finalText = lastPartial;
    // Some recognizers return just "…" for noise: that is not speech.
    if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(finalText)) {
      finalText = '';
    }
    if (finalText.trim().isNotEmpty) return finalText;
    // Silence after an answer just ends the conversation.
    if (!followUp && (source != ActivationSource.wakeWord || error != null)) {
      // Say on screen why nothing happened instead of failing silently.
      brain.notice(
        error == null
            ? 'Non ho sentito nulla. Riprova.'
            : 'Non ho capito: il riconoscimento vocale ha risposto "$error".',
      );
    }
    return null;
  }

  Future<void> stop() async {
    _running = false;
    _conversation++;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await wakeWord?.stop();
    await stt.cancel();
  }

  Future<void> dispose() async {
    await stop();
    await _partials.close();
    await _heard.close();
  }
}
