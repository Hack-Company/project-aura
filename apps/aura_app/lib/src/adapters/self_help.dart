/// What Aura really is and has: her own buttons, settings and folders,
/// so she answers questions about herself with facts instead of making
/// them up, and opens her folder herself.
library;

import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:path_provider/path_provider.dart';

import '../chat_panel.dart' show hasAuraFolder, openAuraFolder;
import '../version.dart';

class SelfHelp {
  const SelfHelp();

  /// The folder with chats, exports, backups and the log (desktop).
  static Future<String?> folder() async {
    if (!hasAuraFolder) return null;
    final s = Platform.pathSeparator;
    return '${(await getApplicationDocumentsDirectory()).path}${s}AuraOS';
  }

  /// The facts, in Italian, ready to be told.
  static Future<String> facts() async {
    final dir = await folder();
    final s = Platform.pathSeparator;
    return [
      'Aura $auraVersion "$auraCodename".',
      if (dir != null) ...[
        'Cartella di Aura: $dir (la apro io con lo strumento '
            'apri_cartella_aura, oppure pulsante cartella nella chat e in '
            'Impostazioni › Sistema › I miei dati).',
        'Chat esportate: $dir${s}Chat (pulsanti "Esporta selezione" ed '
            '"Esporta tutto" nella chat a schermo intero).',
        'Registro degli errori: $dir${s}aura-log.txt.',
        'Dati esportati e backup cifrati: $dir.',
        'Documenti dettati: $dir${s}Documenti; verbali delle riunioni: '
            '$dir${s}Riunioni.',
      ],
      'Chat: icona "apri la chat" per vederla a schermo intero; icona '
          '"nuova conversazione" (si riparte da capo, i ricordi restano); '
          'nella chat a schermo intero anche "svuota chat". A voce: '
          'strumento nuova_conversazione.',
      'Reset completo della memoria: Impostazioni › Sistema › I miei dati › '
          '"Reset completo", oppure a voce con lo strumento azzera_memoria '
          '(chiede conferma); poi Aura si ripresenta.',
      'Impostazioni (sezioni): Cervello (cervello del PC, online gratuito '
          'Groq con riserve Cerebras e Gemini, cervello per il telefono), '
          'Voce e ascolto, Carattere, Aspetto, Collegamenti (meteo, '
          'calendario, email, casa, traffico con "Attiva traffico"), Sistema '
          '(avvio con Windows, blocco, cosa ho imparato, versione, I miei '
          'dati).',
      'Clic destro su un pannello della home: menu con "Aggiorna".',
      'Se una funzione non è in questo elenco, non dire che esiste: dì che '
          'non c\'è ancora.',
    ].join('\n');
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'come_funziona_aura',
      description:
          'Fatti veri su Aura stessa: dove salva chat esportate, log, '
          'backup e documenti, quali pulsanti e impostazioni ha, come si '
          'svuota la chat o si azzera la memoria. Usalo PRIMA di rispondere a '
          'qualsiasi domanda su Aura, l\'app o le sue funzioni; non inventare.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) => facts(),
    ),
    if (hasAuraFolder)
      FunctionTool(
        name: 'apri_cartella_aura',
        description:
            'Apre sul PC la cartella di Aura con chat esportate, log, '
            'backup e documenti ("apri la cartella degli export", "fammi '
            'vedere i log").',
        inputSchema: const {'type': 'object', 'properties': {}},
        run: (_) => openAuraFolder(),
      ),
  ];
}
