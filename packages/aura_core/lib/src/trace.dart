/// Timestamps of the last voice turn (wake word, listening, thinking,
/// speaking...), shown on the "Tempi e consumi" page to see where the time
/// goes on a real phone.
library;

class VoiceTrace {
  final _marks = <(String, Duration)>[];
  Stopwatch? _watch;

  /// The steps of the current (or last) turn, from its start.
  List<(String, Duration)> get marks => List.unmodifiable(_marks);

  /// Starts a new turn.
  void start(String label) {
    _watch = Stopwatch()..start();
    _marks
      ..clear()
      ..add((label, Duration.zero));
  }

  /// Adds a step to the current turn (ignored before the first [start]).
  void mark(String label) {
    final w = _watch;
    if (w == null || _marks.length > 60) return;
    _marks.add((label, w.elapsed));
  }
}

/// The app has one voice loop: one shared trace that adapters can mark too.
final voiceTrace = VoiceTrace();
