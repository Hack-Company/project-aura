/// Live subtitles for what the PC plays (a video, a call): the sound is
/// heard on the device, each sentence translated, and shown in a bar over
/// every window. Nothing is recorded; only the text goes to the brain to
/// be translated.
library;

import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'offline_stt.dart';

/// One subtitle: what was said and its translation.
class Subtitle {
  const Subtitle(this.original, this.text, this.at);
  final String original, text;
  final DateTime at;
}

class LiveSubtitles {
  LiveSubtitles({
    required this.pcm,
    required this.stopPcm,
    required this.spawn,
    required this.translate,
    MethodChannel? overlay,
  }) : _overlay = overlay ?? const MethodChannel('aura/subtitles');

  /// The latest sound of the PC (16 kHz mono).
  final Future<Float32List?> Function() pcm;
  final Future<void> Function() stopPcm;

  /// A recognizer of its own, or null when the offline model is missing.
  final Future<OfflineSttWorker?> Function() spawn;

  /// [text] in [into]; the same text when it already is.
  final Future<String> Function(String text, String into) translate;
  final MethodChannel _overlay;

  final active = ValueNotifier(false);
  final lines = ValueNotifier<List<Subtitle>>(const []);

  /// The language subtitles are written in.
  String into = 'italiano';

  /// The bar over every window; off: only in the panel.
  bool overlay = true;

  /// The words as said, small above the translation.
  bool showOriginal = true;

  OfflineSttWorker? _worker;
  int _run = 0;
  int _shown = 0;
  Timer? _fade;

  static const languages = [
    'italiano',
    'inglese',
    'spagnolo',
    'francese',
    'tedesco',
  ];

  Future<String> start({String? language}) async {
    if (language != null && language.trim().isNotEmpty) {
      into = language.trim().toLowerCase();
    }
    if (active.value) return 'sottotitoli già attivi, in $into';
    final w = await spawn();
    if (w == null) {
      return "manca il modello di ascolto offline: scaricalo in "
          "Impostazioni › Voce";
    }
    _worker = w;
    active.value = true;
    unawaited(_loop(++_run, w));
    return 'sottotitoli attivi, in $into';
  }

  Future<void> stop() async {
    _run++;
    active.value = false;
    _worker?.close();
    _worker = null;
    _fade?.cancel();
    await stopPcm();
    await _hide();
  }

  Future<void> _loop(int run, OfflineSttWorker w) async {
    var seq = 0;
    while (run == _run) {
      w.reset();
      final heard = w.result;
      var done = false;
      unawaited(heard.then((_) => done = true));
      while (run == _run && !done) {
        final s = await pcm();
        if (s != null && s.isNotEmpty) w.feed(s);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (run != _run) return;
      final text = (await heard).trim();
      if (text.isEmpty) continue;
      unawaited(_show(run, ++seq, text));
    }
  }

  Future<void> _show(int run, int seq, String original) async {
    String text;
    try {
      text = (await translate(
        original,
        into,
      ).timeout(const Duration(seconds: 12))).trim();
    } catch (_) {
      text = original;
    }
    // A late translation must not cover a newer one.
    if (run != _run || seq < _shown) return;
    _shown = seq;
    if (text.isEmpty) text = original;
    final same = text.toLowerCase() == original.toLowerCase();
    lines.value = [
      ...lines.value.length > 200
          ? lines.value.sublist(lines.value.length - 200)
          : lines.value,
      Subtitle(original, text, DateTime.now()),
    ];
    if (overlay) {
      try {
        await _overlay.invokeMethod('show', {
          'text': text,
          'original': showOriginal && !same ? original : '',
        });
      } catch (_) {}
      // Quiet for a while: the bar goes away.
      _fade?.cancel();
      _fade = Timer(const Duration(seconds: 7), _hide);
    }
  }

  Future<void> _hide() async {
    try {
      await _overlay.invokeMethod('hide');
    } catch (_) {}
  }

  /// Everything heard so far, as plain text.
  String get transcript => lines.value.map((l) => l.text).join('\n');

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'sottotitoli',
      description:
          "Sottotitoli dal vivo di quello che suona sul PC (video, film, "
          "chiamate), tradotti e mostrati sopra tutte le finestre. Usalo per "
          "\"metti i sottotitoli\", \"traducimi questo video\", \"togli i "
          "sottotitoli\".",
      inputSchema: const {
        'type': 'object',
        'properties': {
          'azione': {
            'type': 'string',
            'enum': ['avvia', 'ferma'],
          },
          'lingua': {
            'type': 'string',
            'description': 'lingua dei sottotitoli, di solito italiano',
          },
        },
        'required': ['azione'],
      },
      run: (i) async {
        if (i['azione'] == 'ferma') {
          await stop();
          return 'sottotitoli spenti';
        }
        return start(language: i['lingua'] as String?);
      },
    ),
  ];
}
