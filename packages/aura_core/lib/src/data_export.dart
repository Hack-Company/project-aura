/// GDPR export: everything Aura keeps about the user, in one readable
/// file, grouped by kind. Secrets (keys, passwords, tokens) are never in
/// the memory, so they are never in the file either.
library;

import 'dart:convert';

abstract final class DataExport {
  /// Section titles (Italian, for the user) by key prefix.
  static const _sections = [
    ('fact:', 'Cosa so di te'),
    ('adapt:', 'Cosa ho imparato (stile, regole, orari)'),
    ('chat:', 'Conversazioni'),
    ('notes:', 'Note'),
    ('shared:', 'Liste, spese, abbonamenti, abitudini'),
    ('exp:', 'Diario delle esperienze (per migliorarmi)'),
    ('improve:', 'Auto-miglioramento'),
    ('setting:', 'Impostazioni'),
  ];

  /// The file content: pretty JSON with a short header.
  static String build(
    Map<String, String> all, {
    required String version,
    required DateTime at,
  }) {
    final groups = <String, Map<String, Object?>>{};
    for (final e in all.entries) {
      final title = _sections
          .firstWhere(
            (s) => e.key.startsWith(s.$1),
            orElse: () => ('', 'Altro'),
          )
          .$2;
      groups.putIfAbsent(title, () => {})[e.key] = _value(e.value);
    }
    final ordered = <String, Object?>{
      for (final (_, t) in _sections)
        if (groups[t] != null) t: groups[t],
      if (groups['Altro'] != null) 'Altro': groups['Altro'],
    };
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'AuraOS',
      'versione': version,
      'esportato': at.toIso8601String(),
      'nota':
          'Tutti i dati che Aura conserva su questo dispositivo. Le chiavi dei '
          'servizi e le password delle connessioni non sono incluse.',
      'voci': all.length,
      'dati': ordered,
    });
  }

  /// Values stored as JSON are shown as JSON, not as escaped strings.
  static Object? _value(String v) {
    final t = v.trimLeft();
    if (t.startsWith('{') || t.startsWith('[')) {
      try {
        return jsonDecode(v);
      } catch (_) {}
    }
    return v;
  }

  /// File name for [at], e.g. aura-i-miei-dati-2026-12-16.json.
  static String fileName(DateTime at) =>
      'aura-i-miei-dati-${at.year}-${_pad(at.month)}-${_pad(at.day)}.json';

  static String _pad(int n) => n.toString().padLeft(2, '0');
}
