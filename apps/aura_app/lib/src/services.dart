/// Composition root. The only place that knows which adapter runs on which
/// platform. Adding desktop or web = adding adapters here, nothing else.
library;

import 'package:aura_cloud/aura_cloud.dart';
import 'package:aura_core/aura_core.dart';

/// Gateway URL passed at build time: --dart-define=AURA_GATEWAY=https://...
const _gateway = String.fromEnvironment('AURA_GATEWAY');

class AuraServices {
  AuraServices._(this.brain);
  final AuraBrain brain;

  factory AuraServices.create({LlmClient? llm, TextToSpeech? tts}) {
    final brainLlm = llm ??
        (_gateway.isEmpty
            ? FakeLlm()
            : GatewayLlmClient(
                baseUrl: Uri.parse(_gateway),
                // Milestone 3: real subscription session token.
                tokenProvider: () async => 'dev'));
    return AuraServices._(AuraBrain(
      llm: brainLlm,
      // Milestone 2: on-device TTS (sherpa-onnx) behind this port.
      tts: tts ?? RecordingTts(),
      memory: InMemoryStore(),
    ));
  }

  bool get demoMode => _gateway.isEmpty;
}
