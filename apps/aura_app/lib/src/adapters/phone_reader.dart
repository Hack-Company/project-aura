/// "Leggimi questo" on the phone: an article (web address, also shared
/// from the browser as a link) or the copied text, read aloud in full.
library;

import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'pc_tools.dart';

class PhoneReader {
  PhoneReader(this.brain);
  final AuraBrain brain;

  static const _agent = {
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like '
        'Gecko) Chrome/131.0 Mobile Safari/537.36',
  };

  Future<String> _readUrl(String url) async {
    final res = await http
        .get(Uri.parse(url), headers: _agent)
        .timeout(const Duration(seconds: 15));
    final main = RegExp(
      r'<(article|main)[^>]*>(.*?)</\1>',
      dotAll: true,
      caseSensitive: false,
    ).firstMatch(res.body);
    return PcTools.htmlToText(main?.group(2) ?? res.body);
  }

  late final AuraTool tool = FunctionTool(
    name: 'leggi_ad_alta_voce',
    description:
        'Legge ad alta voce, per intero, un articolo (indirizzo web) o il '
        'testo copiato ("leggimi questo", "leggimi quello che ho copiato"). '
        'Dopo lo strumento di\' solo una frase breve: la lettura parte '
        'subito. "Aura" o "stop" la interrompono.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'fonte': {
          'type': 'string',
          'description': 'URL oppure "appunti" (il testo o link copiato)',
        },
      },
    },
    run: (i) async {
      var src = '${i['fonte'] ?? ''}'.trim();
      try {
        final copied =
            (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
        if (src.isEmpty || RegExp(r'appunti|copiat|questo').hasMatch(src)) {
          src = copied;
        }
        if (src.isEmpty) {
          return 'non hai copiato niente: copia il testo o il link';
        }
        String text;
        final link = RegExp(r'https?://\S+').firstMatch(src)?[0];
        if (link != null && src.length < 600) {
          text = await _readUrl(link);
        } else {
          text = src;
        }
        text = text.trim();
        if (text.isEmpty) return 'non trovo testo da leggere';
        if (text.length > 30000) text = text.substring(0, 30000);
        brain.queueReading(text);
        final minutes = (text.split(RegExp(r'\s+')).length / 150).ceil();
        return 'pronto: leggo (circa $minutes minuti). Di\' solo "Ecco".';
      } catch (e) {
        return 'non riuscito: ${'$e'.split('\n').first}';
      }
    },
  );
}
