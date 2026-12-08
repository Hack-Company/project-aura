import 'dart:io';

/// All settings come from environment variables (Cloud Run / secrets).
class GatewayConfig {
  GatewayConfig({
    required this.anthropicKey,
    this.modelFast = 'claude-haiku-5-5',
    this.modelSmart = 'claude-sonnet-5-5',
    this.effortFast = 'low',
    this.effortSmart = 'medium',
    this.maxTokensCap = 1024,
    this.devTokens = const {},
    this.requestsPerMinute = 20,
    this.upstream = 'https://api.anthropic.com',
  });

  final String anthropicKey;

  /// Model per tier (owner's choice: Haiku for speed and cost, Sonnet for
  /// complex asks). Kept configurable so cost/latency can be tuned without
  /// shipping a new app version.
  final String modelFast;
  final String modelSmart;
  final String effortFast;
  final String effortSmart;
  final int maxTokensCap;

  /// Static tokens accepted until subscription auth (M6) is wired.
  final Set<String> devTokens;
  final int requestsPerMinute;
  final String upstream;

  factory GatewayConfig.fromEnv([Map<String, String>? env]) {
    final e = env ?? Platform.environment;
    String? v(String k) => (e[k]?.trim().isEmpty ?? true) ? null : e[k]!.trim();
    final key = v('ANTHROPIC_API_KEY');
    if (key == null) {
      throw StateError('ANTHROPIC_API_KEY is not set');
    }
    return GatewayConfig(
      anthropicKey: key,
      modelFast: v('AURA_MODEL_FAST') ?? 'claude-haiku-5-5',
      modelSmart: v('AURA_MODEL_SMART') ?? 'claude-sonnet-5-5',
      effortFast: v('AURA_EFFORT_FAST') ?? 'low',
      effortSmart: v('AURA_EFFORT_SMART') ?? 'medium',
      maxTokensCap: int.tryParse(v('AURA_MAX_TOKENS') ?? '') ?? 1024,
      devTokens: (v('AURA_DEV_TOKENS') ?? '')
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toSet(),
      requestsPerMinute: int.tryParse(v('AURA_RPM') ?? '') ?? 20,
      upstream: v('AURA_UPSTREAM') ?? 'https://api.anthropic.com',
    );
  }
}
