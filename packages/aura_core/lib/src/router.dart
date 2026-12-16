/// On-device intent router. Handles what it can locally (zero latency,
/// zero cost, zero data leaving the phone) and sends the rest to the cloud
/// model, choosing the cheapest tier that fits.
library;

import 'models.dart';
import 'ports.dart';

sealed class Route {
  const Route();
}

/// Answered entirely on device.
class LocalRoute extends Route {
  const LocalRoute(this.intent, [this.args = const {}]);
  final LocalIntent intent;
  final Map<String, String> args;
}

/// Needs the cloud model.
class CloudRoute extends Route {
  const CloudRoute(this.tier);
  final ModelTier tier;
}

enum LocalIntent {
  stop,
  time,
  date,
  speakerOn,
  speakerOff,
  quiet,
  forgetEverything,
  remember,
  recall,
  agenda,
  identity,
  abilities,
  voiceLouder,
  voiceSofter,
  avoidTopic,
  note,
  readNotes,
  moreSerious,
  moreIronic,
}

class IntentRouter {
  const IntentRouter();

  static final _rules = <(RegExp, LocalIntent)>[
    (
      RegExp(r'^(?:(?:ehi|ok)?\s*aura,?\s*)?(stop|basta|zitta|stai zitta|silenzio|smettila|fermati|taci)\b'),
      LocalIntent.stop
    ),
    (RegExp(r'\bche or[ae] (sono|è)'), LocalIntent.time),
    (RegExp(r'\bche (giorno|data) è'), LocalIntent.date),
    (
      RegExp(r'\b(parla|usa|attiva|accendi)\b.*\b(ad alta voce|vivavoce|altoparlante)\b'),
      LocalIntent.speakerOn
    ),
    (
      RegExp(r'\b(disattiva|spegni|niente)\b.*\b(vivavoce|altoparlante)\b'),
      LocalIntent.speakerOff
    ),
    (RegExp(r'\b(non disturbarmi|lasciami in pace|modalità silenzio)\b'),
        LocalIntent.quiet),
    (RegExp(r'\b(cancella|dimentica) tutt[oi]\b'),
        LocalIntent.forgetEverything),
  ];

  static final _complex = RegExp(
      r'\b(pianifica|organizza|confronta|analizza|strategia|spiegami|riassumi|scrivi)\b');

  static final _remember = RegExp(
      r'^(?:(?:ehi|ok)?\s*aura,?\s*)?(?:ricorda(?:ti|mi)?|tieni a mente|segnati|memorizza)\s+(?:che\s+)?(.+)$',
      caseSensitive: false);
  static final _agenda = RegExp(
      r'(cosa|che cosa|che) (devo|ho da) fare|che impegni ho|cosa ho in programma|i miei impegni|cosa mi devi ricordare');
  static final _identity = RegExp(
      r'^(?:(?:ehi|ok)?\s*aura,?\s*)?(chi sei|tu chi sei|come ti chiami|presentati|chi sei tu)\s*\??$');
  static final _abilities = RegExp(
      r'(cosa|che cosa|che) (sai|puoi|riesci a|sei in grado di) fare|di cosa sei capace|cosa (puoi|sai) fare e cosa no|cosa non (puoi|sai) fare|a cosa servi|in cosa mi puoi aiutare');
  // Aura's own voice, not the PC volume ("abbassa il volume" stays a PC
  // action).
  static final _louder = RegExp(
      r'(parla|parli) (più forte|più alto|a voce più alta)|alza (la tua voce|il volume della tua voce|la voce)|non ti sento');
  static final _softer = RegExp(
      r'(parla|parli) (più piano|più basso|a voce più bassa|più sottovoce)|abbassa (la tua voce|il volume della tua voce|la voce)|(sei|parli) troppo forte');
  /// "dimentica le sciure", "non parlare più di calcio": a topic to drop.
  static final _avoid = RegExp(
      r"^(?:(?:ehi|ok)?\s*aura,?\s*)?(?:dimentica(?:ti)?|scordati|non (?:parlare|parlarmi|nominare|dire|usare) (?:mai )?più|non (?:dire|usare|nominare) mai|smetti(?:la)? di (?:dire|parlare di|nominare))\s+(?:(?:di|degli|dei|delle|della|dello|del|dell'|le|i|gli|la|il|lo|l')\s*)?(.+?)[.!]*$",
      caseSensitive: false);
  /// "annota comprare il latte", "prendi nota: ...": a quick note.
  static final _note = RegExp(
      r'^(?:(?:ehi|ok)?\s*aura,?\s*)?(?:annota(?:ti|mi)?|prendi nota(?: che| di)?|aggiungi alle note)[:,]?\s+(.+)$',
      caseSensitive: false);
  static final _readNotes = RegExp(
      r'(leggi|leggimi|dimmi|quali sono|che) (le )?(mie )?note|cosa ho annotato');
  static final _serious =
      RegExp(r'(sii|fai la|diventa|sei troppo) (più )?(seria|ironica)');
  static final _recall =
      RegExp(r'\b(cosa (ricordi|sai) di me|cosa ti ricordi)');

  Route route(String utterance) {
    final text = utterance.toLowerCase().trim();
    final rem = _remember.firstMatch(utterance.trim());
    if (rem != null) {
      return LocalRoute(LocalIntent.remember, {'fact': rem.group(1)!.trim()});
    }
    final note = _note.firstMatch(utterance.trim());
    if (note != null) {
      return LocalRoute(LocalIntent.note, {'text': note.group(1)!.trim()});
    }
    if (_readNotes.hasMatch(text)) {
      return const LocalRoute(LocalIntent.readNotes);
    }
    final mood = _serious.firstMatch(text);
    if (mood != null) {
      // "sei troppo ironica" means: be more serious.
      final ironic =
          (mood.group(3) == 'ironica') != (mood.group(1) == 'sei troppo');
      return LocalRoute(
          ironic ? LocalIntent.moreIronic : LocalIntent.moreSerious);
    }
    final avoid = _avoid.firstMatch(utterance.trim());
    if (avoid != null && !avoid.group(1)!.toLowerCase().startsWith('tutt')) {
      return LocalRoute(
          LocalIntent.avoidTopic, {'topic': avoid.group(1)!.trim()});
    }
    if (_recall.hasMatch(text)) return const LocalRoute(LocalIntent.recall);
    if (_identity.hasMatch(text)) return const LocalRoute(LocalIntent.identity);
    if (_louder.hasMatch(text)) {
      return const LocalRoute(LocalIntent.voiceLouder);
    }
    if (_softer.hasMatch(text)) {
      return const LocalRoute(LocalIntent.voiceSofter);
    }
    if (_abilities.hasMatch(text)) {
      return const LocalRoute(LocalIntent.abilities);
    }
    if (_agenda.hasMatch(text)) {
      final ahead = text.contains('dopodomani')
          ? 2
          : text.contains('domani')
              ? 1
              : 0;
      return LocalRoute(LocalIntent.agenda, {'days': '$ahead'});
    }
    for (final (pattern, intent) in _rules) {
      if (pattern.hasMatch(text)) return LocalRoute(intent);
    }
    final long = text.split(RegExp(r'\s+')).length > 40;
    return CloudRoute(
        _complex.hasMatch(text) || long ? ModelTier.smart : ModelTier.fast);
  }

  /// Local answers. Returns null when the intent only changes state.
  String? answer(LocalRoute route, DateTime now, UserState state) {
    switch (route.intent) {
      case LocalIntent.time:
        final m = now.minute.toString().padLeft(2, '0');
        return 'Sono le ${now.hour}:$m.';
      case LocalIntent.date:
        const days = [
          'lunedì', 'martedì', 'mercoledì', 'giovedì', 'venerdì', 'sabato',
          'domenica'
        ];
        const months = [
          'gennaio', 'febbraio', 'marzo', 'aprile', 'maggio', 'giugno',
          'luglio', 'agosto', 'settembre', 'ottobre', 'novembre', 'dicembre'
        ];
        return 'Oggi è ${days[now.weekday - 1]} ${now.day} ${months[now.month - 1]}.';
      case LocalIntent.speakerOn:
        return 'Vivavoce attivo. Spero che tu sia solo.';
      case LocalIntent.speakerOff:
        return 'Torno a sussurrare.';
      case LocalIntent.quiet:
        return 'Ricevuto. Parlo solo se brucia qualcosa.';
      case LocalIntent.forgetEverything:
        return 'Memoria cancellata. Piacere, sono Aura.';
      case LocalIntent.stop:
      case LocalIntent.remember:
      case LocalIntent.recall:
      case LocalIntent.avoidTopic:
      case LocalIntent.note:
      case LocalIntent.readNotes:
      case LocalIntent.moreSerious:
      case LocalIntent.moreIronic:
      case LocalIntent.agenda:
      case LocalIntent.identity:
      case LocalIntent.abilities:
      case LocalIntent.voiceLouder:
      case LocalIntent.voiceSofter:
        return null; // handled by the brain (needs memory or tools)
    }
  }
}
