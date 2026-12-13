import 'dart:convert';

import '../ports.dart';

/// How the user writes, learned from what they type and dictate to Aura
/// (kept encrypted on the device): drafts of emails and messages come out
/// in their own voice. Aura never sends them: the user checks first.
class WritingStyle {
  WritingStyle(this.store, {this.max = 40});
  final MemoryStore store;
  final int max;
  static const key = 'style:samples';

  Future<List<String>> samples() async {
    final raw = await store.recall(key);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).map((e) => '$e').toList();
    } catch (_) {
      return [];
    }
  }

  /// Keeps sentences long enough to show a style (not commands).
  Future<void> observe(String text) async {
    final t = text.trim();
    if (t.length < 40 || t.split(' ').length < 8) return;
    final list = await samples()
      ..remove(t)
      ..insert(0, t);
    if (list.length > max) list.removeRange(max, list.length);
    await store.remember(key, jsonEncode(list));
  }

  /// Simple traits: greeting habits, formality, length, emoji.
  static String traits(List<String> s) {
    if (s.isEmpty) return 'nessun esempio ancora: tono cordiale e diretto';
    final all = s.join(' ').toLowerCase();
    final words = s.map((e) => e.split(' ').length).reduce((a, b) => a + b);
    final avg = words / s.length;
    final lei = RegExp(r'\b(lei|la ringrazio|cordiali saluti)\b').hasMatch(all);
    final emoji = RegExp(
      r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]',
      unicode: true,
    ).hasMatch(all);
    return [
      lei ? 'usa spesso il lei' : 'dà del tu',
      avg < 14 ? 'frasi brevi' : 'frasi articolate',
      if (emoji) 'usa emoji',
      if (all.contains('!')) 'tono vivace',
    ].join(', ');
  }

  AuraTool get tool => FunctionTool(
    name: 'bozza_messaggio',
    description:
        'Prima di scrivere una email o un messaggio per l\'utente: dà lo '
        'stile con cui scrive (esempi veri). Scrivi poi la bozza nel suo '
        'stile e MOSTRALA, chiedendo se va bene: si manda solo dopo il suo '
        'sì (email con scrivi_email, che la apre nel suo programma di '
        'posta).',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'a_chi': {'type': 'string'},
        'formale': {
          'type': 'boolean',
          'description': 'true per lavoro o sconosciuti',
        },
      },
    },
    run: (i) async {
      final s = await samples();
      return 'Stile dell\'utente: ${traits(s)}.'
          '${s.isEmpty ? '' : ' Esempi di come scrive: "${s.take(5).join('" / "')}"'}'
          '${i['formale'] == true ? ' Qui serve un registro formale.' : ''}'
          ' Firma col suo nome se lo conosci. Mostra la bozza e aspetta '
          'l\'ok prima di inviare.';
    },
  );
}
