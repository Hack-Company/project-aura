/// Downloads and unpacks on-device speech models once, then keeps them in
/// the app's private storage. Models come from public releases, so there is
/// no server of ours to pay for.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// A model packed as .tar.bz2, of which only [files] are kept.
class SpeechModel {
  const SpeechModel({
    required this.id,
    required this.title,
    required this.url,
    required this.files,
    required this.approxMb,
    this.extraUrls = const {},
  });

  final String id;
  final String title;
  final String url;

  /// File names inside the archive (any folder) to keep.
  final List<String> files;

  /// Plain files fetched next to the archive: file name -> URL.
  final Map<String, String> extraUrls;
  final int approxMb;

  /// A plain file (e.g. a .gguf) is saved as is, as `files.first`.
  bool get isArchive => url.endsWith('.tar.bz2');

  static const _base =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download';

  /// Kokoro v1.0 (Apache 2.0): Aura's voice.
  static const auraVoice = SpeechModel(
    id: 'kokoro-v1_0',
    title: 'Voce di Aura',
    url: '$_base/tts-models/kokoro-multi-lang-v1_0.tar.bz2',
    files: ['model.onnx', 'voices.bin', 'tokens.txt'],
    approxMb: 330,
  );

  /// Supertonic 3 int8 (code MIT, weights OpenRAIL-M, commercial use
  /// allowed): neural voice, 31 languages with Italian, fast on a CPU.
  static const neuralVoice = SpeechModel(
    id: 'supertonic-3-int8',
    title: 'Voce neurale di Aura',
    url: '$_base/tts-models/sherpa-onnx-supertonic-3-tts-int8-2026-05-11.tar.bz2',
    files: [
      'duration_predictor.int8.onnx',
      'text_encoder.int8.onnx',
      'vector_estimator.int8.onnx',
      'vocoder.int8.onnx',
      'tts.json',
      'unicode_indexer.bin',
      'voice.bin',
    ],
    approxMb: 125,
  );

  /// NVIDIA Parakeet TDT 0.6B v3 int8 (CC-BY-4.0), 25 European languages,
  /// plus Silero VAD (MIT) to find where a sentence ends.
  static const offlineListening = SpeechModel(
    id: 'parakeet-tdt-0.6b-v3-int8',
    title: 'Ascolto offline',
    url: '$_base/asr-models/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8.tar.bz2',
    files: [
      'encoder.int8.onnx',
      'decoder.int8.onnx',
      'joiner.int8.onnx',
      'tokens.txt',
    ],
    extraUrls: {'silero_vad.onnx': '$_base/asr-models/silero_vad.onnx'},
    approxMb: 650,
  );

  /// 3D-Speaker CAM++ trained on VoxCeleb (Apache 2.0): a voice print, to
  /// tell the user's voice from the TV and other people.
  static const speakerId = SpeechModel(
    id: 'campplus-voxceleb',
    title: 'Riconoscimento della tua voce',
    url:
        '$_base/speaker-recongition-models/'
        '3dspeaker_speech_campplus_sv_en_voxceleb_16k.onnx',
    files: ['speaker.onnx'],
    approxMb: 28,
  );

  /// Qwen3.5 2B instruct, Q4_K_M (Apache 2.0): the free on-device brain,
  /// run by llama.cpp. Good Italian, about 1.3 GB, fine on mid-range phones.
  static const offlineBrain = SpeechModel(
    id: 'qwen3.5-2b-q4km',
    title: 'Cervello offline completo',
    url:
        'https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/main/'
        'Qwen3.5-2B-Q4_K_M.gguf',
    files: ['model.gguf'],
    approxMb: 1280,
  );

  /// The same 2B for phones in Q4_0: llama.cpp repacks Q4_0 for the int8
  /// matrix instructions of recent ARM cores, so it reads the question and
  /// answers much faster, and cooler, than Q4_K_M on a phone.
  static const offlineBrainPhone = SpeechModel(
    id: 'qwen3.5-2b-q40',
    title: 'Cervello offline completo',
    url:
        'https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/main/'
        'Qwen3.5-2B-Q4_0.gguf',
    files: ['model.gguf'],
    approxMb: 1150,
  );

  /// Qwen3.5 4B instruct, Q4_K_M (Apache 2.0): the PC brain for a graphics
  /// card with 4 GB or more, or a PC with 16 GB of memory.
  static const offlineBrainPc4b = SpeechModel(
    id: 'qwen3.5-4b-q4km',
    title: 'Cervello PC (4B)',
    url:
        'https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/main/'
        'Qwen3.5-4B-Q4_K_M.gguf',
    files: ['model.gguf'],
    approxMb: 2740,
  );

  /// Qwen3.5 9B instruct, Q4_K_M (Apache 2.0): the PC brain for a dedicated
  /// graphics card with 8 GB or more. Much better reasoning and Italian.
  static const offlineBrainPc9b = SpeechModel(
    id: 'qwen3.5-9b-q4km',
    title: 'Cervello PC (9B)',
    url:
        'https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/main/'
        'Qwen3.5-9B-Q4_K_M.gguf',
    files: ['model.gguf'],
    approxMb: 6200,
  );

  /// The 9B in a lighter build (3-bit, about 3,8 GB instead of 6): between
  /// the 4B and the 9B, for 4 GB cards with 16 GB of RAM. More of it fits
  /// on the card, it takes about 2 GB less RAM and answers faster than the
  /// full 9B, reasoning better than the 4B.
  static const offlineBrainPc9bLite = SpeechModel(
    id: 'qwen3.5-9b-iq3xxs',
    title: 'Cervello PC (9B leggero)',
    url:
        'https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/main/'
        'Qwen3.5-9B-UD-IQ3_XXS.gguf',
    files: ['model.gguf'],
    approxMb: 3850,
  );

  /// The eyes of a Qwen3.5 PC brain (its vision projector, Apache 2.0): with
  /// it the on-device model reads screenshots. One per brain size.
  static SpeechModel? visionFor(SpeechModel brain) => switch (brain.id) {
    'qwen3.5-4b-q4km' => visionPc4b,
    'qwen3.5-9b-q4km' || 'qwen3.5-9b-iq3xxs' => visionPc9b,
    _ => null,
  };

  static const visionPc4b = SpeechModel(
    id: 'qwen3.5-4b-vision',
    title: 'Vista dello schermo (4B)',
    url:
        'https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/main/'
        'mmproj-F16.gguf',
    files: ['mmproj.gguf'],
    approxMb: 680,
  );

  static const visionPc9b = SpeechModel(
    id: 'qwen3.5-9b-vision',
    title: 'Vista dello schermo (9B)',
    url:
        'https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/main/'
        'mmproj-F16.gguf',
    files: ['mmproj.gguf'],
    approxMb: 920,
  );

  /// Qwen3.5 0.8B instruct, Q4_K_M (Apache 2.0): the phone brain. About 2.5
  /// times less work per word than the 2B, so phones stay cool and fluid.
  static const offlineBrainLite = SpeechModel(
    id: 'qwen3.5-0.8b-q4km',
    title: 'Cervello offline leggero',
    url:
        'https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF/resolve/main/'
        'Qwen3.5-0.8B-Q4_K_M.gguf',
    files: ['model.gguf'],
    approxMb: 530,
  );
}

/// Progress of a download: 0..1 while downloading, then unpacking.
class ModelProgress {
  const ModelProgress(this.stage, this.fraction);
  final String stage;
  final double fraction;
}

class ModelStore {
  ModelStore({Future<Directory> Function()? root, http.Client? client})
    : _root = root ?? getApplicationSupportDirectory,
      _client = client ?? http.Client();

  final Future<Directory> Function() _root;
  final http.Client _client;

  Future<Directory> dirOf(SpeechModel m) async =>
      Directory('${(await _root()).path}/models/${m.id}');

  Future<bool> isReady(SpeechModel m) async {
    final dir = await dirOf(m);
    return File('${dir.path}/.ready').existsSync();
  }

  Future<String> path(SpeechModel m, String file) async =>
      '${(await dirOf(m)).path}/$file';

  Future<void> delete(SpeechModel m) async {
    final dir = await dirOf(m);
    if (dir.existsSync()) await dir.delete(recursive: true);
  }

  /// Installs running now, shared so that settings and the automatic
  /// setup never download the same model twice at once.
  static final _running = <String, Stream<ModelProgress>>{};
  static final _last = <String, ModelProgress>{};

  /// The download of [m] running now, if any: a page opened again (or
  /// another page) follows it from where it is instead of losing it.
  Stream<ModelProgress>? running(SpeechModel m) => _running[m.id];

  /// Where the running download of [m] is now.
  ModelProgress? progressOf(SpeechModel m) =>
      _running.containsKey(m.id) ? _last[m.id] : null;

  /// Downloads and unpacks [m]; safe to call again after a failure.
  Stream<ModelProgress> install(SpeechModel m) {
    final running = _running[m.id];
    if (running != null) return running;
    late final Stream<ModelProgress> shared;
    shared = _install(m)
        .transform(
          StreamTransformer<ModelProgress, ModelProgress>.fromHandlers(
            handleData: (p, sink) {
              _last[m.id] = p;
              sink.add(p);
            },
            handleDone: (sink) {
              if (identical(_running[m.id], shared)) _running.remove(m.id);
              sink.close();
            },
            handleError: (e, st, sink) {
              if (identical(_running[m.id], shared)) _running.remove(m.id);
              sink.addError(e, st);
            },
          ),
        )
        // Keeps downloading with nobody watching (the settings closed).
        .asBroadcastStream();
    _last[m.id] = const ModelProgress('Avvio', -1);
    _running[m.id] = shared;
    // Started now even if the page that asked is closed straight away.
    shared.listen(null, onError: (_) {});
    return shared;
  }

  Stream<ModelProgress> _install(SpeechModel m) async* {
    final dir = await dirOf(m);
    await dir.create(recursive: true);
    final archive = File(
      m.isArchive
          ? '${dir.path}/download.tar.bz2'
          : '${dir.path}/download.part',
    );
    yield* _download(m.url, archive, 'Scarico ${m.title}');
    for (final MapEntry(key: name, value: url) in m.extraUrls.entries) {
      yield* _download(url, File('${dir.path}/$name'), 'Scarico $name');
    }
    if (m.isArchive) {
      yield const ModelProgress('Preparo i file', -1);
      await Isolate.run(() => _unpack(archive.path, dir.path, m.files));
    } else {
      await archive.rename('${dir.path}/${m.files.first}');
    }
    await File(
      '${dir.path}/.ready',
    ).writeAsString(DateTime.now().toIso8601String());
    yield const ModelProgress('Pronto', 1);
  }

  Stream<ModelProgress> _download(String url, File to, String stage) async* {
    final res = await _client.send(http.Request('GET', Uri.parse(url)));
    if (res.statusCode != 200) {
      throw HttpException(
        'Download fallito (${res.statusCode})',
        uri: Uri.parse(url),
      );
    }
    final total = res.contentLength ?? 0;
    final sink = to.openWrite();
    var got = 0;
    var lastShown = -1;
    try {
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        final pct = total > 0 ? (got * 100 ~/ total) : -1;
        if (pct != lastShown) {
          lastShown = pct;
          yield ModelProgress(stage, total > 0 ? got / total : -1);
        }
      }
    } finally {
      await sink.close();
    }
  }
}

/// Runs in a background isolate: bz2 -> tar -> wanted files only.
void _unpack(String archivePath, String outDir, List<String> wanted) {
  final tarPath = '$outDir/download.tar';
  final input = InputFileStream(archivePath);
  final tarOut = OutputFileStream(tarPath);
  BZip2Decoder().decodeStream(input, tarOut);
  tarOut.closeSync();
  input.closeSync();
  File(archivePath).deleteSync();

  final tarIn = InputFileStream(tarPath);
  final tar = TarDecoder().decodeStream(tarIn);
  for (final entry in tar.files) {
    if (!entry.isFile) continue;
    final name = entry.name.split('/').last;
    if (!wanted.contains(name)) continue;
    final out = OutputFileStream('$outDir/$name');
    entry.writeContent(out);
    out.closeSync();
  }
  tarIn.closeSync();
  File(tarPath).deleteSync();
  for (final f in wanted) {
    if (!File('$outDir/$f').existsSync()) {
      throw StateError('File mancante nel modello: $f');
    }
  }
}
