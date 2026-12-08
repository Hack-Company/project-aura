import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:aura_app/src/adapters/model_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('downloads, unpacks only the wanted files, marks ready', () async {
    final tar = Archive()
      ..addFile(ArchiveFile.bytes('pkg/model.onnx', utf8.encode('weights')))
      ..addFile(ArchiveFile.bytes('pkg/tokens.txt', utf8.encode('a 1')))
      ..addFile(ArchiveFile.bytes('pkg/README.md', utf8.encode('skip me')));
    final packed = BZip2Encoder().encodeBytes(TarEncoder().encodeBytes(tar));
    final client = MockClient((req) async => req.url.path.endsWith('.onnx')
        ? http.Response('vad', 200)
        : http.Response.bytes(packed, 200));
    final root = await Directory.systemTemp.createTemp('aura-models');
    addTearDown(() => root.delete(recursive: true));
    final store = ModelStore(root: () async => root, client: client);
    const m = SpeechModel(
      id: 'test',
      title: 'Test',
      url: 'https://example.org/m.tar.bz2',
      files: ['model.onnx', 'tokens.txt'],
      extraUrls: {'vad.onnx': 'https://example.org/vad.onnx'},
      approxMb: 1,
    );
    expect(await store.isReady(m), isFalse);
    final stages = await store.install(m).map((p) => p.stage).toList();
    expect(stages.last, 'Pronto');
    expect(await store.isReady(m), isTrue);
    final dir = await store.dirOf(m);
    expect(File('${dir.path}/model.onnx').readAsStringSync(), 'weights');
    expect(File('${dir.path}/vad.onnx').readAsStringSync(), 'vad');
    expect(File('${dir.path}/README.md').existsSync(), isFalse);
    expect(File('${dir.path}/download.tar.bz2').existsSync(), isFalse);
    await store.delete(m);
    expect(await store.isReady(m), isFalse);
  });

  test('a single-file model is saved as is', () async {
    final client = MockClient((req) async => http.Response('gguf', 200));
    final root = await Directory.systemTemp.createTemp('aura-models');
    addTearDown(() => root.delete(recursive: true));
    final store = ModelStore(root: () async => root, client: client);
    const m = SpeechModel(
      id: 'brain',
      title: 'Brain',
      url: 'https://example.org/m.gguf',
      files: ['model.gguf'],
      approxMb: 1,
    );
    await store.install(m).drain<void>();
    expect(await store.isReady(m), isTrue);
    expect(File(await store.path(m, 'model.gguf')).readAsStringSync(), 'gguf');
  });
}
