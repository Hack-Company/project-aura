/// Decides IF and HOW Aura interrupts the user. The core of
/// "intervene only when useful". Runs on device, no cloud involved.
library;

import 'models.dart';

enum InterventionAction {
  /// Say it now (earbuds, or speaker if explicitly allowed).
  speak,

  /// Silent notification / watch haptic only.
  nudge,

  /// Keep it and mention it at the next good moment.
  hold,

  /// Not worth the user's attention.
  drop,
}

class InterventionDecision {
  const InterventionDecision(this.action, this.score, this.reason);
  final InterventionAction action;
  final double score;
  final String reason;
  @override
  String toString() => '$action(${score.toStringAsFixed(2)}: $reason)';
}

class InterventionPolicy {
  const InterventionPolicy({
    this.speakThreshold = 0.6,
    this.nudgeThreshold = 0.35,
    this.holdThreshold = 0.15,
    this.minGap = const Duration(minutes: 10),
  });

  final double speakThreshold;
  final double nudgeThreshold;
  final double holdThreshold;

  /// Minimum spacing between proactive interventions at medium load.
  final Duration minGap;

  InterventionDecision evaluate(
    ContextSignal signal,
    UserState state, {
    DateTime? lastIntervention,
    required DateTime now,
  }) {
    final urgency = signal.urgency.clamp(0.0, 1.0);

    // Hard gates first.
    if (state.sleeping && urgency < 1.0) {
      return InterventionDecision(InterventionAction.hold, urgency, 'sleeping');
    }
    if (state.driving && urgency < 0.8) {
      return InterventionDecision(InterventionAction.hold, urgency, 'driving');
    }
    if (state.focusMode && urgency < 0.9) {
      return InterventionDecision(InterventionAction.hold, urgency, 'focus');
    }

    // Busy, stressed or talking to someone: raise the bar.
    var score = urgency;
    score -= 0.35 * state.cognitiveLoad;
    if (state.inConversation) score -= 0.2;
    if (state.driving) score -= 0.1;
    // Tired (short night): only what really matters gets through.
    if (state.energy < 0.4) score -= 0.15;
    score += 0.15 * (urgency >= 0.9 ? 1 : 0); // emergencies cut through

    // Rate limit, stricter when the user is loaded.
    if (lastIntervention != null && urgency < 0.9) {
      final gap = minGap * (0.5 + state.cognitiveLoad);
      if (now.difference(lastIntervention) < gap) {
        score -= 0.25;
      }
    }

    final s = score.clamp(0.0, 1.0);
    if (s >= speakThreshold) {
      if (state.channel == OutputChannel.silent) {
        return InterventionDecision(InterventionAction.nudge, s, 'no audio');
      }
      return InterventionDecision(InterventionAction.speak, s, 'useful now');
    }
    if (s >= nudgeThreshold) {
      return InterventionDecision(InterventionAction.nudge, s, 'low key');
    }
    if (s >= holdThreshold) {
      return InterventionDecision(InterventionAction.hold, s, 'later');
    }
    return InterventionDecision(InterventionAction.drop, s, 'noise');
  }
}

/// Derives the user's state from raw signals, on device.
class StateEstimator {
  UserState _state = const UserState();
  UserState get state => _state;

  UserState update(ContextSignal s) {
    switch (s.kind) {
      case SignalKind.heartRate:
        final bpm = (s.value ?? 70).toDouble();
        _state = _state.copyWith(
            stress: _blend(_state.stress, ((bpm - 60) / 60).clamp(0, 1)));
      case SignalKind.stress:
        _state = _state.copyWith(
            stress: _blend(_state.stress, (s.value ?? 0.3).toDouble()));
      case SignalKind.sleep:
        // Little sleep or a still day: less energy, fewer interruptions.
        final slept = (s.data['sleptHours'] as num?)?.toDouble();
        final steps = (s.data['steps'] as num?)?.toInt();
        var energy = _state.energy;
        if (slept != null) energy = ((slept - 3) / 5).clamp(0.1, 1.0);
        if (steps != null && steps > 6000) energy = (energy + 0.1).clamp(0, 1);
        _state = _state.copyWith(
            sleeping: s.data['asleep'] == true, energy: energy);
      case SignalKind.motion:
        _state = _state.copyWith(driving: s.data['activity'] == 'driving');
      case SignalKind.calendar:
        if (s.data['ongoing'] == true) {
          _state = _state.copyWith(
              inConversation: true,
              cognitiveLoad: _blend(_state.cognitiveLoad, 0.8));
        } else if (s.data['ongoing'] == false) {
          _state = _state.copyWith(inConversation: false);
        }
      case SignalKind.audioRoute:
        _state = _state.copyWith(earbudsConnected: s.data['earbuds'] == true);
      case SignalKind.custom when s.data.containsKey('busy'):
        // PC: a call, a film or a full-screen app. Null when it ends.
        _state = _state.copyWith(focusMode: s.data['busy'] != null);
      case SignalKind.screenTime:
        _state = _state.copyWith(
            cognitiveLoad: _blend(_state.cognitiveLoad,
                ((s.value ?? 0).toDouble() / 60).clamp(0, 1)));
      default:
        break;
    }
    return _state;
  }

  void set(UserState state) => _state = state;

  static double _blend(double old, double now) => old * 0.6 + now * 0.4;
}
