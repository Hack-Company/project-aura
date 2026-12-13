import 'dart:convert';

import 'text_sim.dart';

/// Learns which action fits which phrase from the user's own requests that
/// went well, so the next similar request picks it at once.
///
/// Nearest neighbours on character trigrams: a few hundred examples, no
/// training cost, explainable ("like when you said ...").
class RouteLearner {
  RouteLearner([List<(String, String)>? examples]) : _examples = [...?examples];

  final List<(String, String)> _examples;
  List<Map<String, double>>? _vectors;

  int get size => _examples.length;
  static const max = 400;

  /// Adds a (phrase, tool) example; near-copies of a known one are skipped.
  bool learn(String phrase, String tool) {
    final p = phrase.trim();
    if (p.length < 3) return false;
    final v = trigrams(p);
    final vs = _vectors ??= [for (final e in _examples) trigrams(e.$1)];
    for (var i = 0; i < _examples.length; i++) {
      if (_examples[i].$2 == tool && cosine(v, vs[i]) > 0.92) return false;
    }
    _examples.add((p, tool));
    vs.add(v);
    if (_examples.length > max) {
      _examples.removeAt(0);
      vs.removeAt(0);
    }
    return true;
  }

  /// The likely action for [text] and how sure (0-1), or null.
  (String, double)? predict(String text, {int k = 3}) {
    if (_examples.isEmpty) return null;
    final v = trigrams(text);
    final vs = _vectors ??= [for (final e in _examples) trigrams(e.$1)];
    final scored = [
      for (var i = 0; i < _examples.length; i++)
        (cosine(v, vs[i]), _examples[i].$2),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    final top = scored.take(k).where((s) => s.$1 > 0.35).toList();
    if (top.isEmpty) return null;
    final votes = <String, double>{};
    for (final (s, t) in top) {
      votes[t] = (votes[t] ?? 0) + s;
    }
    final best = votes.entries.reduce((a, b) => a.value >= b.value ? a : b);
    final total = votes.values.fold<double>(0, (a, b) => a + b);
    // Sure only when the neighbours agree and are really close.
    final conf = (best.value / total) * top.first.$1;
    return (best.key, conf);
  }

  String toJson() => jsonEncode([
    for (final (p, t) in _examples) [p, t],
  ]);

  static RouteLearner fromJson(String? raw) {
    if (raw == null || raw.isEmpty) return RouteLearner();
    try {
      return RouteLearner([
        for (final e in jsonDecode(raw) as List)
          ('${(e as List)[0]}', '${e[1]}'),
      ]);
    } catch (_) {
      return RouteLearner();
    }
  }
}
