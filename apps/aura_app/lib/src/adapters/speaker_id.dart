/// "Solo la mia voce": a voice print of the user (CAM++ embeddings, on the
/// device) so Aura ignores the TV and other people. Only the print is
/// stored, never the recordings.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart' show MemoryStore;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

class SpeakerProfile {
  const SpeakerProfile(this.print, this.threshold);
  final Float32List print;

  /// Minimum similarity for a phrase to count as the user's.
  final double threshold;
}

class SpeakerId {
  static Future<Directory> _dir() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/wake');

  static Future<File> _file() async =>
      File('${(await _dir()).path}/voice_print.bin');

  /// The saved profile, or null when the user has not recorded one.
  static Future<SpeakerProfile?> load() async => _read(await _file());

  static Future<SpeakerProfile?> _read(File f) async {
    if (!f.existsSync()) return null;
    final bytes = await f.readAsBytes();
    if (bytes.length < 8) return null;
    final data = ByteData.sublistView(bytes);
    final threshold = data.getFloat32(0, Endian.little);
    final n = (bytes.length - 4) ~/ 4;
    final v = Float32List(n);
    for (var i = 0; i < n; i++) {
      v[i] = data.getFloat32(4 + i * 4, Endian.little);
    }
    return SpeakerProfile(v, threshold);
  }

  /// Averages the prints of the enrollment phrases and picks a threshold
  /// from how similar they are to each other. Returns the profile.
  static Future<SpeakerProfile> save(List<Float32List> prints) async =>
      _write(await _file(), prints);

  static Future<SpeakerProfile> _write(File f, List<Float32List> prints) async {
    final dim = prints.first.length;
    final mean = Float32List(dim);
    for (final p in prints) {
      final u = normalized(p);
      for (var i = 0; i < dim; i++) {
        mean[i] += u[i] / prints.length;
      }
    }
    final profile = normalized(mean);
    var weakest = 1.0;
    for (final p in prints) {
      weakest = math.min(weakest, cosine(p, profile));
    }
    final threshold = thresholdFor(weakest);
    final out = ByteData(4 + dim * 4)..setFloat32(0, threshold, Endian.little);
    for (var i = 0; i < dim; i++) {
      out.setFloat32(4 + i * 4, profile[i], Endian.little);
    }
    await f.parent.create(recursive: true);
    await f.writeAsBytes(out.buffer.asUint8List(), flush: true);
    return SpeakerProfile(profile, threshold);
  }

  /// Well below the weakest enrollment phrase (another day, another room,
  /// a cold), but above what other voices usually score.
  static double thresholdFor(double weakest) => (weakest * 0.6).clamp(0.3, 0.5);

  // --- Family: other voices Aura knows by name (separate memories) -------

  static Future<Directory> _familyDir() async =>
      Directory('${(await _dir()).path}/family');

  /// File names keep the name readable and safe.
  static String _slug(String name) => name
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9àèéìòù]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');

  static Future<SpeakerProfile> saveMember(
    String name,
    List<Float32List> prints,
  ) async {
    final d = await _familyDir();
    return _write(File('${d.path}/${_slug(name)}.bin'), prints);
  }

  /// Family voices by name (as typed when recorded, lower case).
  static Future<Map<String, SpeakerProfile>> loadFamily() async {
    final d = await _familyDir();
    if (!d.existsSync()) return {};
    final out = <String, SpeakerProfile>{};
    for (final f in d.listSync().whereType<File>()) {
      if (!f.path.endsWith('.bin')) continue;
      final name = f.uri.pathSegments.last.replaceAll('.bin', '');
      final p = await _read(f);
      if (p != null) out[name.replaceAll('_', ' ')] = p;
    }
    return out;
  }

  static Future<void> forgetMember(String name) async {
    final f = File('${(await _familyDir()).path}/${_slug(name)}.bin');
    if (f.existsSync()) await f.delete();
  }

  /// Who spoke: the best match above its threshold among the user
  /// ([owner], name null) and the [family]. Returns (matched, name).
  static (bool, String?) identify(
    Float32List print,
    SpeakerProfile? owner,
    Map<String, SpeakerProfile> family,
  ) {
    var best = -1.0;
    String? who;
    var found = false;
    if (owner != null) {
      final s = cosine(print, owner.print);
      if (s >= owner.threshold) {
        best = s;
        found = true;
      }
    }
    for (final MapEntry(:key, :value) in family.entries) {
      final s = cosine(print, value.print);
      if (s >= value.threshold && s > best) {
        best = s;
        who = key;
        found = true;
      }
    }
    // No print of the user: anyone else counts as the user.
    if (!found && owner == null) return (true, null);
    return (found, who);
  }

  static Future<void> forget() async {
    final f = await _file();
    if (f.existsSync()) await f.delete();
  }

  // --- The same print on the PC and the phone ----------------------------

  /// Shared document with the user's print, exchanged over the encrypted
  /// home link: recorded once, the phone ignores the TV too.
  static const sharedKey = 'shared:voiceprint';

  /// Puts this device's print in [memory] for the other device, when it
  /// is newer than the one there.
  static Future<void> share(MemoryStore memory) async {
    final f = await _file();
    if (!f.existsSync()) return;
    final b = base64.encode(await f.readAsBytes());
    final at = f.lastModifiedSync().millisecondsSinceEpoch;
    final doc = await _doc(memory);
    if (doc?.$1 == b || (doc?.$2 ?? -1) > at) return;
    await memory.remember(sharedKey, jsonEncode({'b': b, 'at': at}));
  }

  /// Takes the print from the other device when it is newer than this
  /// one's; true when it changed.
  static Future<bool> adopt(MemoryStore memory) async {
    final doc = await _doc(memory);
    if (doc == null) return false;
    final f = await _file();
    if (f.existsSync()) {
      if (base64.encode(await f.readAsBytes()) == doc.$1) return false;
      if (f.lastModifiedSync().millisecondsSinceEpoch >= doc.$2) return false;
    }
    await f.parent.create(recursive: true);
    await f.writeAsBytes(base64.decode(doc.$1), flush: true);
    f.setLastModifiedSync(DateTime.fromMillisecondsSinceEpoch(doc.$2));
    return true;
  }

  static Future<(String, int)?> _doc(MemoryStore memory) async {
    final raw = await memory.recall(sharedKey);
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map;
      return ('${m['b']}', (m['at'] as num).toInt());
    } catch (_) {
      return null;
    }
  }

  static Float32List normalized(Float32List v) {
    var n = 0.0;
    for (final x in v) {
      n += x * x;
    }
    n = math.sqrt(n);
    if (n == 0) return v;
    return Float32List.fromList([for (final x in v) x / n]);
  }

  static double cosine(Float32List a, Float32List b) {
    var dot = 0.0, na = 0.0, nb = 0.0;
    for (var i = 0; i < a.length && i < b.length; i++) {
      dot += a[i] * b[i];
      na += a[i] * a[i];
      nb += b[i] * b[i];
    }
    if (na == 0 || nb == 0) return 0;
    return dot / math.sqrt(na * nb);
  }

  /// The voice print of 16 kHz mono audio, empty if too short.
  static Float32List embed(
    so.SpeakerEmbeddingExtractor extractor,
    Float32List samples,
  ) {
    final s = extractor.createStream();
    s.acceptWaveform(samples: samples, sampleRate: 16000);
    s.inputFinished();
    final out = extractor.isReady(s) ? extractor.compute(s) : Float32List(0);
    s.free();
    return out;
  }

  static so.SpeakerEmbeddingExtractor extractor(String model) {
    so.initBindings();
    return so.SpeakerEmbeddingExtractor(
      config: so.SpeakerEmbeddingExtractorConfig(
        model: model,
        numThreads: 2,
        debug: false,
      ),
    );
  }
}
