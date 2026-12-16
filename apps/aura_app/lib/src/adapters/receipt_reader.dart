/// Photos and receipts (phone): "leggi questo scontrino" opens the camera;
/// the photo goes to the model, which records the expense or the deadline.
library;

import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:image_picker/image_picker.dart';

class ReceiptReader {
  final _picker = ImagePicker();

  late final AuraTool tool = FunctionTool(
    name: 'foto_scontrino',
    description:
        'Apre la fotocamera (o la galleria) per leggere uno scontrino, una '
        'bolletta o un documento ("leggi questo scontrino", "fotografa la '
        'bolletta"). Ricevi la foto: leggi negozio, totale e data e '
        'registra la spesa con registra_spesa; per una bolletta crea un '
        'promemoria per la scadenza. Poi conferma in una frase.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'galleria': {
          'type': 'boolean',
          'description': 'true per scegliere una foto già fatta',
        },
      },
    },
    run: (i) async {
      try {
        final shot = await _picker.pickImage(
          source: i['galleria'] == true
              ? ImageSource.gallery
              : ImageSource.camera,
          // Small enough for any model, sharp enough for the numbers.
          maxWidth: 1280,
          maxHeight: 1280,
          imageQuality: 80,
        );
        if (shot == null) return 'foto annullata';
        return '$toolImagePrefix${base64.encode(await shot.readAsBytes())}';
      } catch (e) {
        return 'fotocamera non disponibile: ${'$e'.split('\n').first}';
      }
    },
  );
}
