/// Plain text out of the user's documents: text files, Word, OpenDocument,
/// PowerPoint and PDFs that contain text (not scans). Local, no services.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

class DocReader {
  static const textExt = {
    'txt',
    'md',
    'csv',
    'log',
    'json',
    'rtf',
    'html',
    'htm',
  };
  static const zipExt = {'docx', 'odt', 'pptx', 'odp'};
  static bool supported(String path) {
    final e = _ext(path);
    return textExt.contains(e) || zipExt.contains(e) || e == 'pdf';
  }

  static String _ext(String p) {
    final d = p.lastIndexOf('.');
    return d < 0 ? '' : p.substring(d + 1).toLowerCase();
  }

  static Future<String> read(File f, {int maxBytes = 15 << 20}) async {
    if (await f.length() > maxBytes) return '';
    final bytes = await f.readAsBytes();
    return fromBytes(f.path, bytes);
  }

  static String fromBytes(String path, Uint8List bytes) {
    final e = _ext(path);
    try {
      if (e == 'pdf') return pdfText(bytes);
      if (zipExt.contains(e)) return _zip(e, bytes);
      final t = utf8.decode(bytes, allowMalformed: true);
      if (e == 'html' || e == 'htm') return _xmlText(t);
      if (e == 'rtf') {
        return t
            .replaceAll(RegExp(r'\\[a-z]+-?\d* ?'), '')
            .replaceAll(RegExp(r'[{}]'), '');
      }
      return t;
    } catch (_) {
      return '';
    }
  }

  static String _zip(String e, Uint8List bytes) {
    final a = ZipDecoder().decodeBytes(bytes);
    String part(String name) {
      final f = a.findFile(name);
      return f == null ? '' : utf8.decode(f.content, allowMalformed: true);
    }

    switch (e) {
      case 'docx':
        return _xmlText(part('word/document.xml'));
      case 'odt':
      case 'odp':
        return _xmlText(part('content.xml'));
      default:
        final slides =
            a.files
                .where(
                  (f) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(f.name),
                )
                .toList()
              ..sort((x, y) => _num(x.name).compareTo(_num(y.name)));
        return slides
            .map((s) => _xmlText(utf8.decode(s.content, allowMalformed: true)))
            .join('\n\n');
    }
  }

  static int _num(String s) =>
      int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(s)?.group(1) ?? '') ?? 0;

  static String _xmlText(String xml) => xml
      .replaceAll(RegExp(r'<(script|style)[^>]*>.*?</\1>', dotAll: true), ' ')
      .replaceAll(RegExp(r'</(w:p|text:p|text:h|a:p|p|div|li|h\d|tr)>'), '\n')
      .replaceAll(RegExp(r'<(w:tab|text:tab)[^>]*/>'), '\t')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n\s*\n+'), '\n')
      .trim();

  /// Text of a PDF's content streams (Tj / TJ strings). Scanned PDFs and
  /// unusual font encodings give nothing useful and are skipped.
  static String pdfText(Uint8List bytes) {
    final raw = latin1.decode(bytes);
    final out = StringBuffer();
    final streamRe = RegExp(r'stream\r?\n');
    var at = 0;
    while (true) {
      final it = streamRe.allMatches(raw, at).iterator;
      if (!it.moveNext()) break;
      final m = it.current;
      final start = m.end;
      final end = raw.indexOf('endstream', start);
      if (end < 0) break;
      final dictStart = raw.lastIndexOf('<<', m.start);
      final dict = dictStart < 0 ? '' : raw.substring(dictStart, m.start);
      at = end + 9;
      if (dict.contains('/Image') || dict.contains('/FontFile')) continue;
      var data = bytes.sublist(start, end);
      if (dict.contains('/FlateDecode')) {
        try {
          data = Uint8List.fromList(ZLibCodec().decode(data));
        } catch (_) {
          continue;
        }
      } else if (dict.contains('/Filter')) {
        continue;
      }
      final s = latin1.decode(data);
      if (!s.contains('Tj') && !s.contains('TJ')) continue;
      for (final line in RegExp(
        r'(\[(?:[^\]]*)\]\s*TJ|\((?:\\.|[^\\)])*\)\s*Tj|T\*|Td|TD|ET)',
      ).allMatches(s)) {
        final g = line.group(0)!;
        if (g == 'T*' || g == 'Td' || g == 'TD' || g == 'ET') {
          out.write('\n');
          continue;
        }
        for (final p in RegExp(r'\(((?:\\.|[^\\)])*)\)').allMatches(g)) {
          out.write(_pdfString(p.group(1)!));
        }
      }
    }
    final text = out
        .toString()
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r'\n\s*\n+'), '\n')
        .trim();
    // Font encodings that are not text come out as symbols: drop them.
    final letters = RegExp(r'[A-Za-zÀ-ÿ]').allMatches(text).length;
    return text.isEmpty || letters < text.length * .5 ? '' : text;
  }

  static String _pdfString(String s) => s
      .replaceAllMapped(
        RegExp(r'\\([0-7]{1,3})'),
        (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 8)),
      )
      .replaceAll(r'\n', '\n')
      .replaceAll(r'\(', '(')
      .replaceAll(r'\)', ')')
      .replaceAll(r'\\', '\\');
}
