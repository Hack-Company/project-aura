/// Online brains with a daily token budget (Groq's free tier: 200,000 a
/// day) cannot read a hundred tool descriptions at every question: about
/// 9,000 tokens each, the day's budget is gone in twenty questions. Only
/// the tools the question hints at, plus a few always useful, are sent.
library;

import 'package:aura_core/aura_core.dart';

import 'local_llm.dart' show pickTools;

class TrimmedToolsLlm implements LlmClient {
  TrimmedToolsLlm(this.inner, {this.max = 24});
  final LlmClient inner;
  final int max;

  /// Always offered: what any sentence may need.
  static const core = [
    'ricorda',
    'promemoria',
    'timer',
    'elenca_promemoria',
    'modifica_promemoria',
    'cancella_promemoria',
    'briefing',
    'meteo',
    'agenda',
    'cerca_web',
  ];

  @override
  Stream<LlmDelta> stream(LlmRequest r) => inner.stream(trim(r, max: max));

  static LlmRequest trim(LlmRequest r, {int max = 24}) {
    if (r.toolsDisabled || r.tools.length <= max) return r;
    final last = r.turns.lastWhere(
      (t) => t.role == TurnRole.user,
      orElse: () => const Turn(TurnRole.user, ''),
    );
    final byName = {for (final t in r.tools) t.name: t};
    final keep = <String>{
      for (final n in r.preferredTools)
        if (byName.containsKey(n)) n,
      for (final t in pickTools(r.tools, last.text, max: max)) t.name,
      for (final n in core)
        if (byName.containsKey(n)) n,
    };
    return LlmRequest(
      system: r.system,
      turns: r.turns,
      tier: r.tier,
      maxTokens: r.maxTokens,
      notes: r.notes,
      tools: [
        for (final t in r.tools)
          if (keep.contains(t.name)) t,
      ].take(max + core.length).toList(),
      preferredTools: r.preferredTools,
    );
  }
}
