import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One line of text found in an image, with where it is (pixels).
typedef TextLine = ({String text, double x, double y, double w, double h});

/// Text read from an image by the Windows OCR engine (offline).
class ScreenText {
  const ScreenText({
    required this.text,
    this.lines = const [],
    this.language = '',
  });
  final String text;
  final List<TextLine> lines;
  final String language;

  static ScreenText fromMap(Map m) => ScreenText(
    text: '${m['text'] ?? ''}'.trim(),
    language: '${m['language'] ?? ''}',
    lines: [
      for (final l in (m['lines'] as List? ?? const []))
        if (l is Map)
          (
            text: '${l['text']}',
            x: (l['x'] as num?)?.toDouble() ?? 0,
            y: (l['y'] as num?)?.toDouble() ?? 0,
            w: (l['w'] as num?)?.toDouble() ?? 0,
            h: (l['h'] as num?)?.toDouble() ?? 0,
          ),
    ],
  );
}

/// The OCR channel of the Windows runner ("aura/ocr").
class Ocr {
  Ocr({MethodChannel? channel})
    : _ch = channel ?? const MethodChannel('aura/ocr');
  final MethodChannel _ch;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// The text in a PNG or JPEG image; null when OCR is not available.
  Future<ScreenText?> read(
    Uint8List image, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    try {
      final id = await _ch.invokeMethod<int>('start', {'png': image});
      if (id == null) return null;
      final end = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
        final r = await _ch.invokeMethod<Map>('result', {'id': id});
        if (r == null) continue;
        if (r['error'] != null) throw StateError('${r['error']}');
        return ScreenText.fromMap(r);
      }
    } on MissingPluginException {
      return null;
    }
    return null;
  }

  /// Keeps Aura's own window out of screen captures while [on].
  Future<void> hideFromCapture(bool on) async {
    try {
      await _ch.invokeMethod<bool>('hide', {'on': on});
    } on MissingPluginException {
      // Older runner: Aura may appear in the capture.
    }
  }
}

/// Captures the main screen at full size as PNG (no Aura window in it)
/// and reads its text.
Future<ScreenText?> readScreen(
  Future<List<int>> Function({bool full}) screenshot, {
  Ocr? ocr,
}) async {
  if (!Platform.isWindows) return null;
  final o = ocr ?? Ocr();
  await o.hideFromCapture(true);
  List<int> png;
  try {
    png = await screenshot(full: true);
  } finally {
    await o.hideFromCapture(false);
  }
  return o.read(Uint8List.fromList(png));
}
