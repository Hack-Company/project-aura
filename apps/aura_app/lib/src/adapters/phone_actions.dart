/// What Aura can do on an Android phone, offered to the cloud model as
/// tools (android/.../AuraActions.kt does the work).
library;

import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

class PhoneActions {
  static const _channel = MethodChannel('aura/actions');

  static Future<String> _call(String method, Map<String, Object?> args) async {
    try {
      return await _channel.invokeMethod<String>(method, args) ?? 'fatto';
    } on PlatformException catch (e) {
      return 'non ci sono riuscita: ${e.message}';
    } on MissingPluginException {
      return 'non disponibile su questo dispositivo';
    }
  }

  /// "Find my phone": rings loudly for a minute, even in silent mode.
  static Future<String> ring() => _call('ring', const {});
  static Future<String> stopRing() => _call('stopRing', const {});

  /// Asks the permissions the first time an action needs them (the app is
  /// usually on screen then). Always null: the action reports what failed.
  static Future<String?> _ask(List<Permission> ps) async {
    for (final p in ps) {
      try {
        if (!await p.isGranted) await p.request();
      } catch (_) {}
    }
    return null;
  }

  static const _who = {
    'type': 'string',
    'description': 'Nome del contatto in rubrica o numero di telefono.',
  };

  static final List<AuraTool> tools = [
    FunctionTool(
      name: 'sveglia',
      description: 'Imposta una sveglia nell\'app Orologio del telefono.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'ora': {'type': 'integer', 'description': '0-23'},
          'minuti': {'type': 'integer', 'description': '0-59'},
          'etichetta': {'type': 'string'},
        },
        'required': ['ora', 'minuti'],
      },
      run: (i) => _call('alarm', {
        'hour': (i['ora'] as num?)?.toInt() ?? 7,
        'minute': (i['minuti'] as num?)?.toInt() ?? 0,
        'label': '${i['etichetta'] ?? ''}',
      }),
    ),
    FunctionTool(
      name: 'chiama',
      description: 'Telefona a un contatto o a un numero.',
      inputSchema: const {
        'type': 'object',
        'properties': {'chi': _who},
        'required': ['chi'],
      },
      run: (i) async {
        await _ask([Permission.contacts, Permission.phone]);
        return _call('call', {'who': '${i['chi'] ?? ''}'});
      },
    ),
    FunctionTool(
      name: 'messaggio',
      description:
          'Prepara un SMS o un messaggio WhatsApp a un contatto: '
          'l\'utente deve solo toccare invia. Scrivi il testo come lo '
          'scriverebbe lui.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'chi': _who,
          'testo': {'type': 'string'},
          'app': {
            'type': 'string',
            'enum': ['sms', 'whatsapp'],
          },
        },
        'required': ['chi', 'testo'],
      },
      run: (i) async =>
          await _ask([Permission.contacts]) ??
          await _call('message', {
            'who': '${i['chi'] ?? ''}',
            'text': '${i['testo'] ?? ''}',
            'app': '${i['app'] ?? 'sms'}',
          }),
    ),
    FunctionTool(
      name: 'apri_app',
      description: 'Apre un\'app installata, dal nome (es. "Spotify").',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string'},
        },
        'required': ['nome'],
      },
      run: (i) => _call('open', {'name': '${i['nome'] ?? ''}'}),
    ),
    FunctionTool(
      name: 'naviga',
      description:
          'Avvia il navigatore verso un indirizzo o un luogo, in '
          'auto, a piedi o in bici; le indicazioni arrivano in cuffia.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'destinazione': {'type': 'string'},
          'mezzo': {
            'type': 'string',
            'enum': ['auto', 'piedi', 'bici'],
          },
        },
        'required': ['destinazione'],
      },
      run: (i) => _call('navigate', {
        'to': '${i['destinazione'] ?? ''}',
        'mode': switch ('${i['mezzo'] ?? ''}') {
          'piedi' => 'w',
          'bici' => 'b',
          _ => 'd',
        },
      }),
    ),
  ];
}
