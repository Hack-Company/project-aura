/// User preferences, stored in the encrypted on-device memory.
library;

import 'brain.dart';
import 'persona.dart';
import 'ports.dart';
import 'proactivity.dart';

/// How often Aura may speak up on her own.
enum Chattiness { minimal, balanced, talkative }

class AuraSettings {
  const AuraSettings({
    this.irony = 0.6,
    this.chattiness = Chattiness.balanced,
    this.onboarded = false,
  });

  /// 0 = neutral assistant, 1 = maximum sarcasm.
  final double irony;
  final Chattiness chattiness;
  final bool onboarded;

  static const _prefix = 'settings:';

  AuraSettings copyWith({double? irony, Chattiness? chattiness, bool? onboarded}) =>
      AuraSettings(
        irony: irony ?? this.irony,
        chattiness: chattiness ?? this.chattiness,
        onboarded: onboarded ?? this.onboarded,
      );

  InterventionPolicy get policy => switch (chattiness) {
        Chattiness.minimal => const InterventionPolicy(
            speakThreshold: 0.75, nudgeThreshold: 0.5, minGap: Duration(minutes: 30)),
        Chattiness.balanced => const InterventionPolicy(),
        Chattiness.talkative => const InterventionPolicy(
            speakThreshold: 0.5, nudgeThreshold: 0.25, minGap: Duration(minutes: 4)),
      };

  void applyTo(AuraBrain brain) {
    brain
      ..persona = Persona(ironyLevel: irony)
      ..policy = policy;
  }

  static Future<AuraSettings> load(MemoryStore store) async {
    final all = await store.all();
    return AuraSettings(
      irony: double.tryParse(all['${_prefix}irony'] ?? '') ?? 0.6,
      chattiness: Chattiness.values.asNameMap()[all['${_prefix}chattiness']] ??
          Chattiness.balanced,
      onboarded: all['${_prefix}onboarded'] == 'true',
    );
  }

  Future<void> save(MemoryStore store) async {
    await store.remember('${_prefix}irony', irony.toStringAsFixed(2));
    await store.remember('${_prefix}chattiness', chattiness.name);
    await store.remember('${_prefix}onboarded', '$onboarded');
  }
}
