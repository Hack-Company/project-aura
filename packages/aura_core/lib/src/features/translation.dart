import '../brain.dart';
import '../ports.dart';

/// "Aura, traduci in inglese": from now on what is said is translated
/// both ways (Italian and that language) until "basta tradurre".
AuraTool translationTool(AuraBrain brain) => FunctionTool(
  name: 'traduzione_dal_vivo',
  description:
      'Avvia la traduzione dal vivo: da ora ogni frase detta viene tradotta '
      'tra l\'italiano e la lingua scelta, nei due sensi, finché l\'utente '
      'non dice "basta tradurre". Usalo per "fammi da interprete", '
      '"traduci quello che dico in...".',
  inputSchema: const {
    'type': 'object',
    'properties': {
      'lingua': {
        'type': 'string',
        'description': 'es. inglese, spagnolo, tedesco',
      },
    },
    'required': ['lingua'],
  },
  run: (i) async {
    final l = '${i['lingua'] ?? ''}'.trim();
    if (l.isEmpty) return 'manca la lingua';
    brain.translateTo = l;
    return 'traduzione attiva: italiano e $l. Di\' all\'utente in una frase '
        'che può parlare e che "basta tradurre" la ferma.';
  },
);
