/// User preferences, stored in the encrypted on-device memory.
library;

import 'brain.dart';
import 'models.dart';
import 'persona.dart';
import 'ports.dart';
import 'proactivity.dart';

/// How often Aura may speak up on her own.
enum Chattiness { minimal, balanced, talkative }

// Engine defaults are the on-device models: they are used only once
// downloaded (until then the system/cloud ones answer), and downloaded
// models are found again after a reinstall even if settings are lost.

/// Who speaks: the OS voice (no download) or Aura's own on-device voice.
/// [neural]: the more natural neural voice (PC).
enum VoiceEngine { system, aura, neural }

/// Who listens: the OS recognizer or Aura's offline model.
enum ListenEngine { system, offline }

/// Who thinks: the cloud model, or a model running on the device (free and
/// private; with the cloud available it is the backup brain). [deviceLite]
/// is the lighter one for phones: faster and cooler, less clever.
enum BrainEngine { cloud, device, deviceLite }

/// The look of Aura's core on the home screen.
enum AuraLook {
  prism('Nucleo prismatico'),
  plasma('Plasma'),
  fire('Fuoco'),
  nebula('Squarcio nello spazio');

  const AuraLook(this.label);
  final String label;
}

/// Kinds of things Aura may tell you on her own, each one can be turned off
/// in settings. Emergencies always get through.
enum NotifyCategory {
  appointments('Appuntamenti', 'Promemoria del calendario e quando partire', {
    SignalKind.calendar,
  }),
  messages('Messaggi e chiamate', 'Chi ti scrive o ti chiama', {
    SignalKind.notification,
    SignalKind.message,
    SignalKind.email,
  }),
  health('Salute', 'Battito, sonno e stress dall\'orologio', {
    SignalKind.heartRate,
    SignalKind.hrv,
    SignalKind.sleep,
    SignalKind.stress,
  }),
  movement('Spostamenti', 'Quando parti, arrivi o sei in movimento', {
    SignalKind.location,
    SignalKind.motion,
  }),
  battery('Batteria', 'Telefono e orologio quasi scarichi', {
    SignalKind.battery,
  });

  const NotifyCategory(this.label, this.description, this.kinds);
  final String label;
  final String description;
  final Set<SignalKind> kinds;
}

/// The language Aura listens and answers in. The app's screens stay in
/// Italian; the voice, the recognizer and the answers follow this.
enum AuraLanguage {
  it('Italiano', 'italiano', 'it-IT'),
  en('English', 'inglese', 'en-US'),
  es('Español', 'spagnolo', 'es-ES'),
  fr('Français', 'francese', 'fr-FR'),
  de('Deutsch', 'tedesco', 'de-DE');

  const AuraLanguage(this.label, this.italianName, this.locale);

  /// The name in the language itself, for the settings menu.
  final String label;

  /// The name in Italian, for Aura's instructions.
  final String italianName;

  /// Speech locale (recognizer and system voice).
  final String locale;
}

class AuraSettings {
  const AuraSettings({
    this.irony = 0.6,
    this.chattiness = Chattiness.balanced,
    this.onboarded = false,
    this.voice = VoiceEngine.aura,
    this.listen = ListenEngine.offline,
    this.brain = BrainEngine.device,
    this.muted = const {},
    this.permissionsAsked = false,
    this.batteryAsked = false,
    this.voiceVolume = 1.0,
    this.look = AuraLook.prism,
    this.hue = 0,
    this.language = AuraLanguage.it,
    this.reduceMotion = false,
    this.largeText = false,
    this.highContrast = false,
  });

  final AuraLanguage language;

  /// Accessibility: still core and no moving effects.
  final bool reduceMotion;

  /// Accessibility: text 30% larger everywhere.
  final bool largeText;

  /// Accessibility: brighter text and borders on a darker background.
  final bool highContrast;

  /// Theme of the core, and its color as a hue turn (0-1, 0 = natural).
  final AuraLook look;
  final double hue;

  /// Loudness of Aura's own voice, 0.1-1, apart from the system volume.
  final double voiceVolume;

  /// 0 = neutral assistant, 1 = maximum sarcasm.
  final double irony;
  final Chattiness chattiness;
  final bool onboarded;
  final VoiceEngine voice;
  final ListenEngine listen;
  final BrainEngine brain;

  /// Categories Aura must not bring up on her own.
  final Set<NotifyCategory> muted;

  /// All OS permissions were asked once (first run).
  final bool permissionsAsked;

  /// Android: asked once to skip battery optimization (screen-off wake word).
  final bool batteryAsked;

  static const _prefix = 'settings:';

  AuraSettings copyWith({
    double? irony,
    Chattiness? chattiness,
    bool? onboarded,
    VoiceEngine? voice,
    ListenEngine? listen,
    BrainEngine? brain,
    Set<NotifyCategory>? muted,
    bool? permissionsAsked,
    bool? batteryAsked,
    double? voiceVolume,
    AuraLook? look,
    double? hue,
    AuraLanguage? language,
    bool? reduceMotion,
    bool? largeText,
    bool? highContrast,
  }) => AuraSettings(
    irony: irony ?? this.irony,
    chattiness: chattiness ?? this.chattiness,
    onboarded: onboarded ?? this.onboarded,
    voice: voice ?? this.voice,
    listen: listen ?? this.listen,
    brain: brain ?? this.brain,
    muted: muted ?? this.muted,
    permissionsAsked: permissionsAsked ?? this.permissionsAsked,
    batteryAsked: batteryAsked ?? this.batteryAsked,
    voiceVolume: (voiceVolume ?? this.voiceVolume).clamp(0.1, 1.0),
    look: look ?? this.look,
    hue: (hue ?? this.hue) % 1.0,
    language: language ?? this.language,
    reduceMotion: reduceMotion ?? this.reduceMotion,
    largeText: largeText ?? this.largeText,
    highContrast: highContrast ?? this.highContrast,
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
      ..persona = Persona(ironyLevel: irony, language: language.name)
      ..policy = policy
      ..mutedKinds = {for (final c in muted) ...c.kinds};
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
          VoiceEngine.aura,
      listen:
          ListenEngine.values.asNameMap()[all['${_prefix}listen']] ??
          ListenEngine.offline,
      brain:
          BrainEngine.values.asNameMap()[all['${_prefix}brain']] ??
          BrainEngine.device,
      muted: {
        for (final n in (all['${_prefix}muted'] ?? '').split(','))
          ?NotifyCategory.values.asNameMap()[n],
      },
      permissionsAsked: all['${_prefix}permissionsAsked'] == 'true',
      batteryAsked: all['${_prefix}batteryAsked'] == 'true',
      voiceVolume: (double.tryParse(all['${_prefix}voiceVolume'] ?? '') ?? 1.0)
          .clamp(0.1, 1.0),
      look: AuraLook.values.asNameMap()[all['${_prefix}look']] ?? AuraLook.prism,
      hue: (double.tryParse(all['${_prefix}hue'] ?? '') ?? 0) % 1.0,
      language:
          AuraLanguage.values.asNameMap()[all['${_prefix}language']] ??
          AuraLanguage.it,
      reduceMotion: all['${_prefix}reduceMotion'] == 'true',
      largeText: all['${_prefix}largeText'] == 'true',
      highContrast: all['${_prefix}highContrast'] == 'true',
    );
  }

  Future<void> save(MemoryStore store) async {
    await store.remember('${_prefix}irony', irony.toStringAsFixed(2));
    await store.remember('${_prefix}chattiness', chattiness.name);
    await store.remember('${_prefix}onboarded', '$onboarded');
    await store.remember('${_prefix}voice', voice.name);
    await store.remember('${_prefix}listen', listen.name);
    await store.remember('${_prefix}brain', brain.name);
    await store.remember('${_prefix}muted', muted.map((c) => c.name).join(','));
    await store.remember('${_prefix}permissionsAsked', '$permissionsAsked');
    await store.remember('${_prefix}batteryAsked', '$batteryAsked');
    await store.remember(
      '${_prefix}voiceVolume',
      voiceVolume.toStringAsFixed(2),
    );
    await store.remember('${_prefix}look', look.name);
    await store.remember('${_prefix}hue', hue.toStringAsFixed(3));
    await store.remember('${_prefix}language', language.name);
    await store.remember('${_prefix}reduceMotion', '$reduceMotion');
    await store.remember('${_prefix}largeText', '$largeText');
    await store.remember('${_prefix}highContrast', '$highContrast');
  }
}
