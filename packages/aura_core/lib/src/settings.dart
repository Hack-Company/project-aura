/// User preferences, stored in the encrypted on-device memory.
library;

import 'brain.dart';
import 'persona.dart';
import 'ports.dart';
import 'proactivity.dart';

/// How often Aura may speak up on her own.
enum Chattiness { minimal, balanced, talkative }

/// Who speaks: the OS voice (no download) or Aura's own on-device voice.
enum VoiceEngine { system, aura }

/// Who listens: the OS recognizer or Aura's offline model.
enum ListenEngine { system, offline }

class AuraSettings {
  const AuraSettings({
    this.irony = 0.6,
    this.chattiness = Chattiness.balanced,
    this.onboarded = false,
    this.voice = VoiceEngine.system,
    this.listen = ListenEngine.system,
  });

  /// 0 = neutral assistant, 1 = maximum sarcasm.
  final double irony;
  final Chattiness chattiness;
  final bool onboarded;
  final VoiceEngine voice;
  final ListenEngine listen;

  static const _prefix = 'settings:';

  AuraSettings copyWith({
    double? irony,
    Chattiness? chattiness,
    bool? onboarded,
    VoiceEngine? voice,
    ListenEngine? listen,
  }) => AuraSettings(
    irony: irony ?? this.irony,
    chattiness: chattiness ?? this.chattiness,
    onboarded: onboarded ?? this.onboarded,
    voice: voice ?? this.voice,
    listen: listen ?? this.listen,
  );

  InterventionPolicy get policy => switch (chattiness) {
    Chattiness.minimal => const InterventionPolicy(
      speakThreshold: 0.75,
      nudgeThreshold: 0.5,
      minGap: Duration(minutes: 30),
    ),
    Chattiness.balanced => const InterventionPolicy(),
    Chattiness.talkative => const InterventionPolicy(
      speakThreshold: 0.5,
      nudgeThreshold: 0.25,
      minGap: Duration(minutes: 4),
    ),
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
      chattiness:
          Chattiness.values.asNameMap()[all['${_prefix}chattiness']] ??
          Chattiness.balanced,
      onboarded: all['${_prefix}onboarded'] == 'true',
      voice:
          VoiceEngine.values.asNameMap()[all['${_prefix}voice']] ??
          VoiceEngine.system,
      listen:
          ListenEngine.values.asNameMap()[all['${_prefix}listen']] ??
          ListenEngine.system,
    );
  }

  Future<void> save(MemoryStore store) async {
    await store.remember('${_prefix}irony', irony.toStringAsFixed(2));
    await store.remember('${_prefix}chattiness', chattiness.name);
    await store.remember('${_prefix}onboarded', '$onboarded');
    await store.remember('${_prefix}voice', voice.name);
    await store.remember('${_prefix}listen', listen.name);
  }
}
