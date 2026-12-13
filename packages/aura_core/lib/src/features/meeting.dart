import 'dart:async';

import '../models.dart';
import '../ports.dart';
import '../voice_controller.dart';

/// Meeting notes: Aura transcribes a meeting or a call heard by the PC's
/// microphone, then writes a summary (points, decisions, things to do) and
/// saves both. "Aura, fine riunione" (or the tool, or 3 hours) stops it.
class MeetingNotes {
  MeetingNotes({
    required this.voice,
    required this.llm,
    required this.save,
    DateTime Function()? now,
    this.maxLength = const Duration(hours: 3),
  }) : _now = now ?? DateTime.now;

  final VoiceController? Function() voice;
  final LlmClient llm;

  /// Saves the notes; returns where (a file path) for Aura to say.
  final Future<String> Function(String title, String text) save;
  final DateTime Function() _now;
  final Duration maxLength;

  final List<String> _lines = [];
  DateTime? _started;
  Future<void>? _loop;
  bool _on = false;

  bool get running => _on;

  static final stopWords = RegExp(
    r'(fine|chiudi|termina|basta|stop)( (la|alla|alle|gli|con gli))? (riunione|appunti|verbale|registrazione)',
    caseSensitive: false,
  );

  /// Starts listening (after Aura's own answer).
  String start(void Function(String done) onDone) {
    final v = voice();
    if (v == null) return 'qui non posso ascoltare il microfono';
    if (_on) return 'sto già prendendo appunti';
    _on = true;
    _lines.clear();
    _started = _now();
    _loop = v
        .transcribe(
          keepGoing: () => _on && _now().difference(_started!) < maxLength,
          onText: (t) {
            if (stopWords.hasMatch(t)) {
              _on = false;
              return;
            }
            final s = _now().difference(_started!).inSeconds;
            _lines.add(
              '[${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}] $t',
            );
          },
        )
        .then((_) async {
          _on = false;
          onDone(await finish());
        });
    return 'appunti avviati: ascolto e trascrivo finché non dici "Aura, fine '
        'riunione"';
  }

  /// Stops from a tool or the screen.
  Future<void> stop() async {
    _on = false;
    await _loop;
  }

  /// Summary and save. Long meetings are summarized in parts first.
  Future<String> finish() async {
    if (_lines.isEmpty) return 'Appunti finiti: non ho sentito nulla.';
    final transcript = _lines.join('\n');
    final parts = <String>[];
    for (var i = 0; i < transcript.length; i += 6000) {
      parts.add(
        transcript.substring(i, (i + 6000).clamp(0, transcript.length)),
      );
    }
    var notes = '';
    try {
      final partial = <String>[];
      for (final p in parts) {
        partial.add(
          await _ask(
            'Riassumi questa parte di trascrizione di una riunione: punti '
            'discussi, decisioni, cose da fare (con chi, se detto). Elenco '
            'puntato, in italiano, niente inventato.\n\n$p',
          ),
        );
      }
      notes = partial.length == 1
          ? partial.first
          : await _ask(
              'Unisci questi riassunti parziali di una riunione in un solo '
              'verbale con tre sezioni: Punti discussi, Decisioni, Cose da '
              'fare. Elenco puntato, niente ripetizioni.\n\n'
              '${partial.join('\n\n')}',
            );
    } catch (_) {
      notes = '(riassunto non riuscito: c\'è la trascrizione completa)';
    }
    final s = _started ?? _now();
    final title =
        'Riunione ${s.year}-${s.month.toString().padLeft(2, '0')}-'
        '${s.day.toString().padLeft(2, '0')} '
        '${s.hour.toString().padLeft(2, '0')}.${s.minute.toString().padLeft(2, '0')}';
    final where = await save(
      title,
      '# $title\n\n## Riassunto\n\n$notes\n\n## Trascrizione\n\n$transcript\n',
    );
    final minutes = _now().difference(s).inMinutes;
    return 'Appunti della riunione pronti ($minutes minuti), salvati in '
        '$where.';
  }

  Future<String> _ask(String prompt) async {
    final out = StringBuffer();
    await for (final d in llm.stream(
      LlmRequest(
        system: 'Sei un\'assistente che scrive verbali chiari e fedeli.',
        turns: [Turn(TurnRole.user, prompt, at: _now())],
        maxTokens: 700,
      ),
    )) {
      out.write(d.text);
    }
    return out.toString().trim();
  }

  AuraTool tool(void Function(String done) onDone) => FunctionTool(
    name: 'appunti_riunione',
    description:
        'Prende appunti di una riunione o chiamata ascoltando il microfono '
        'del PC: "inizia" trascrive tutto (Aura non risponde finché dura), '
        '"finisci" chiude, riassume e salva il verbale nei Documenti.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'azione': {
          'type': 'string',
          'enum': ['inizia', 'finisci'],
        },
      },
      'required': ['azione'],
    },
    run: (i) async {
      if ('${i['azione']}' == 'finisci') {
        if (!_on) return 'non sto prendendo appunti';
        unawaited(stop());
        return 'chiudo gli appunti e preparo il verbale';
      }
      return start(onDone);
    },
  );
}
