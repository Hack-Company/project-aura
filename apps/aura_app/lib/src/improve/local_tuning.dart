import 'package:aura_core/aura_core.dart';

import '../adapters/local_llm.dart';

/// The PC brain's tunings, compared on the user's real past requests.
class LocalTuningProbe implements TuningProbe {
  LocalTuningProbe(this.client, this.tools);

  final LocalLlmClient? Function() client;
  final List<AuraTool> Function() tools;

  @override
  Future<List<String>> variants() async {
    final c = client();
    if (c == null) return const [];
    return [c.variant, ...LocalLlmClient.variants.where((v) => v != c.variant)];
  }

  @override
  Future<(String?, int)> probe(String variant, String question) async {
    final c = client();
    if (c == null) return (null, 0);
    return c.probeTool(question, tools(), withVariant: variant);
  }

  @override
  Future<void> apply(String variant) async => client()?.variant = variant;
}
