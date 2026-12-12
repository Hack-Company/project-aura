/// Voice routines ("modalità lavoro"): a named list of steps, each one an
/// existing Aura action with its value, saved on the device and run with
/// one sentence.
library;

import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';

class Routines {
  Routines(this._memory, this._tools, {Future<void> Function(bool on)? quiet})
    : _quiet = quiet ?? ((_) async {});

  final MemoryStore _memory;

  /// The actions a step can use, looked up when the routine runs.
  final List<AuraTool> Function() _tools;
  final Future<void> Function(bool on) _quiet;

  static const _prefix = 'routine:';

  static String _key(String name) =>
      '$_prefix${name.trim().toLowerCase().replaceFirst(RegExp(r'^modalit[àa] '), '')}';

  Future<String> save(String name, List<String> steps) async {
    if (name.trim().isEmpty || steps.isEmpty) return 'mancano nome o passi';
    await _memory.remember(_key(name), jsonEncode(steps));
    return 'routine "$name" salvata con ${steps.length} passi';
  }

  Future<List<String>> names() async => [
    for (final k in (await _memory.all()).keys)
      if (k.startsWith(_prefix)) k.substring(_prefix.length),
  ];

  /// Runs each step ("azione: valore") and reports what happened.
  Future<String> run(String name) async {
    final raw = await _memory.recall(_key(name));
    if (raw == null) {
      final all = await names();
      return 'non conosco la routine "$name"'
          '${all.isEmpty ? '' : '; ho: ${all.join(', ')}'}';
    }
    final steps = (jsonDecode(raw) as List).map((s) => '$s').toList();
    final tools = {for (final t in _tools()) t.name: t};
    final done = <String>[];
    for (final step in steps) {
      final i = step.indexOf(':');
      final action = (i < 0 ? step : step.substring(0, i)).trim();
      final value = i < 0 ? '' : step.substring(i + 1).trim();
      if (action == 'non_disturbare') {
        final on = !RegExp(r'^(off|no|spento|disattiva)').hasMatch(value);
        await _quiet(on);
        done.add('non disturbare ${on ? 'attivo' : 'spento'}');
        continue;
      }
      final tool = tools[action];
      if (tool == null) {
        done.add('$action: azione sconosciuta');
        continue;
      }
      final required = (tool.inputSchema['required'] as List?)?.cast<String>();
      final input = <String, Object?>{
        if (required != null && required.isNotEmpty)
          required.first: int.tryParse(value) ?? value,
      };
      try {
        done.add(await tool.run(input));
      } catch (e) {
        done.add('$action: non riuscito');
      }
    }
    return done.join('; ');
  }

  /// Windows' own "notifications from apps" switch.
  static Future<bool> setWindowsNotifications(bool on) async {
    if (!Platform.isWindows) return false;
    final r = await Process.run('reg.exe', [
      'add',
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\PushNotifications',
      '/v',
      'ToastEnabled',
      '/t',
      'REG_DWORD',
      '/d',
      on ? '1' : '0',
      '/f',
    ]);
    return r.exitCode == 0;
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'crea_routine',
      description:
          'Crea o sostituisce una routine a voce (es. "lavoro"). Ogni passo '
          'è "azione: valore" con le azioni che conosci, es. '
          '"apri_app: Outlook", "apri_sito: github.com", "media: play_pausa", '
          '"imposta_volume: 30", "non_disturbare: on".',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string'},
          'passi': {
            'type': 'array',
            'items': {'type': 'string'},
          },
        },
        'required': ['nome', 'passi'],
      },
      run: (i) => save(
        '${i['nome'] ?? ''}',
        [for (final s in (i['passi'] as List?) ?? const []) '$s'],
      ),
    ),
    FunctionTool(
      name: 'avvia_routine',
      description:
          'Esegue una routine salvata, es. quando l\'utente dice '
          '"modalità lavoro".',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string'},
        },
        'required': ['nome'],
      },
      run: (i) => run('${i['nome'] ?? ''}'),
    ),
    FunctionTool(
      name: 'non_disturbare',
      description:
          'Attiva o spegne il non disturbare: Aura tiene da parte gli '
          'avvisi e Windows silenzia le notifiche.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'attivo': {'type': 'boolean'},
        },
        'required': ['attivo'],
      },
      run: (i) async {
        final on = i['attivo'] != false && '${i['attivo']}' != 'false';
        await _quiet(on);
        return on ? 'non disturbare attivo' : 'non disturbare spento';
      },
    ),
  ];
}
