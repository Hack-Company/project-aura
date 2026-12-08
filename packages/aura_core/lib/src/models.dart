/// Core domain models. Pure data, platform independent.
library;

/// Where a piece of context comes from. New sources are added here and
/// implemented behind [ContextSource] on each platform.
enum SignalKind {
  calendar,
  notification,
  message,
  email,
  location,
  motion,
  heartRate,
  hrv,
  sleep,
  stress,
  screenTime,
  battery,
  audioRoute,
  custom,
}

/// How sensitive a signal is. Drives redaction and whether it may leave
/// the device at all.
enum Sensitivity {
  /// Safe to send to the cloud model as is (e.g. "battery 12%").
  low,

  /// May be sent only after redaction (names, numbers, addresses removed).
  medium,

  /// Never leaves the device (health raw data, message bodies, location
  /// traces). Only derived summaries may be used locally.
  high,
}

/// One observation from a device, wearable or app.
class ContextSignal {
  const ContextSignal({
    required this.kind,
    required this.at,
    required this.summary,
    this.value,
    this.sensitivity = Sensitivity.medium,
    this.source = 'phone',
    this.urgency = 0,
    this.data = const {},
  });

  final SignalKind kind;
  final DateTime at;

  /// Short human readable summary, written by the adapter.
  final String summary;

  /// Optional numeric value (bpm, %, minutes...).
  final num? value;
  final Sensitivity sensitivity;

  /// Device that produced it: phone, watch, tablet, desktop...
  final String source;

  /// 0..1, how time critical this signal is according to its adapter.
  final double urgency;
  final Map<String, Object?> data;

  @override
  String toString() => 'ContextSignal($kind, $summary)';
}

/// What Aura is allowed to do right now.
enum OutputChannel {
  /// Earbuds / headphones connected: private voice output.
  earbuds,

  /// Phone or tablet speaker. Only when the user explicitly asked for it.
  speaker,

  /// Silent: on-screen text or a notification only.
  silent,
}

/// Estimated user state, derived on device from signals.
class UserState {
  const UserState({
    this.cognitiveLoad = 0.3,
    this.stress = 0.3,
    this.energy = 0.6,
    this.inConversation = false,
    this.driving = false,
    this.sleeping = false,
    this.focusMode = false,
    this.earbudsConnected = false,
    this.speakerAllowed = false,
  });

  /// 0..1. High means busy: Aura should speak less and shorter.
  final double cognitiveLoad;
  final double stress;
  final double energy;
  final bool inConversation;
  final bool driving;
  final bool sleeping;
  final bool focusMode;
  final bool earbudsConnected;

  /// Set only by an explicit user request ("parla ad alta voce").
  final bool speakerAllowed;

  OutputChannel get channel {
    if (earbudsConnected) return OutputChannel.earbuds;
    if (speakerAllowed) return OutputChannel.speaker;
    return OutputChannel.silent;
  }

  UserState copyWith({
    double? cognitiveLoad,
    double? stress,
    double? energy,
    bool? inConversation,
    bool? driving,
    bool? sleeping,
    bool? focusMode,
    bool? earbudsConnected,
    bool? speakerAllowed,
  }) =>
      UserState(
        cognitiveLoad: cognitiveLoad ?? this.cognitiveLoad,
        stress: stress ?? this.stress,
        energy: energy ?? this.energy,
        inConversation: inConversation ?? this.inConversation,
        driving: driving ?? this.driving,
        sleeping: sleeping ?? this.sleeping,
        focusMode: focusMode ?? this.focusMode,
        earbudsConnected: earbudsConnected ?? this.earbudsConnected,
        speakerAllowed: speakerAllowed ?? this.speakerAllowed,
      );
}

/// A message in the conversation.
class Turn {
  const Turn(this.role, this.text, {DateTime? at}) : _at = at;
  final TurnRole role;
  final String text;
  final DateTime? _at;
  DateTime get at => _at ?? DateTime.now();
}

enum TurnRole { user, aura, system }

/// What Aura's brain is doing; drives UI and audio.
enum AuraPhase { idle, listening, thinking, speaking }
