/// Aura's memory: one AES-256-GCM encrypted file on the device. The key
/// lives in the Keychain / Android Keystore and never leaves the phone.
/// Pure-Dart crypto, so the same store works on desktop and web later.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:aura_core/aura_core.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show compute;
import 'secure_store.dart';
import 'package:path_provider/path_provider.dart';

import 'blob_io_io.dart' if (dart.library.js_interop) 'blob_io_web.dart';

/// Where the encrypted bytes live (a file in production, RAM in tests).
abstract interface class BlobIO {
  Future<List<int>?> read();
  Future<void> write(List<int> bytes);
  Future<void> delete();
}

class FileBlobIO implements BlobIO {
  Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/aura_memory.bin');
  @override
  Future<List<int>?> read() async {
    final f = await _file();
    return f.existsSync() ? f.readAsBytes() : null;
  }

  @override
  Future<void> write(List<int> bytes) async =>
      (await _file()).writeAsBytes(bytes, flush: true);
  @override
  Future<void> delete() async {
    final f = await _file();
    if (f.existsSync()) await f.delete();
  }
}

/// Generates and keeps the 32-byte key in the OS secure enclave/keystore.
Future<List<int>> secureStorageKey() async {
  const storage = secureStorage;
  const name = 'aura_memory_key_v1';
  try {
    final existing = await storage.read(key: name);
    if (existing != null) return base64Decode(existing);
  } catch (_) {
    // App reinstalled keeping its data: the OS key is gone, so the old
    // entry can't be read. Start over with a new key.
    await storage.deleteAll();
  }
  final rnd = Random.secure();
  final key = List<int>.generate(32, (_) => rnd.nextInt(256));
  await storage.write(key: name, value: base64Encode(key));
  return key;
}

class EncryptedMemoryStore implements MemoryStore {
  EncryptedMemoryStore({BlobIO? io, Future<List<int>> Function()? keyProvider})
    : _io = io ?? platformBlobIO(),
      _keyProvider = keyProvider ?? secureStorageKey;

  final BlobIO _io;
  final Future<List<int>> Function() _keyProvider;
  Map<String, String>? _cache;
  SecretKey? _key;

  Future<SecretKey> _secret() async => _key ??= SecretKey(await _keyProvider());

  Future<Map<String, String>> _load() async {
    if (_cache != null) return _cache!;
    final loading = _loading ??= _read();
    return _cache ??= await loading;
  }

  Future<Map<String, String>>? _loading;

  Future<Map<String, String>> _read() async {
    final bytes = await _io.read();
    if (bytes == null || bytes.isEmpty) return {};
    try {
      final key = await (await _secret()).extractBytes();
      // Pure Dart AES: off the UI thread, or a large memory stalls frames.
      final clear = await compute(_open, (bytes, key));
      return (jsonDecode(clear) as Map).cast<String, String>();
    } catch (_) {
      // Wrong key (e.g. app reinstalled) or corrupted file: start clean
      // rather than crash. The old data is unreadable by design.
      return {};
    }
  }

  static Future<String> _open((List<int>, List<int>) a) async {
    final algo = AesGcm.with256bits();
    final box = SecretBox.fromConcatenation(
      a.$1,
      nonceLength: algo.nonceLength,
      macLength: algo.macAlgorithm.macLength,
    );
    return utf8.decode(await algo.decrypt(box, secretKey: SecretKey(a.$2)));
  }

  static Future<List<int>> _seal((String, List<int>) a) async {
    final box = await AesGcm.with256bits().encrypt(
      utf8.encode(a.$1),
      secretKey: SecretKey(a.$2),
    );
    return box.concatenation();
  }

  /// Writes coalesced: many changes in a row (one answer can note several
  /// things) cost one encryption, done off the UI thread.
  Future<void>? _writing;
  bool _dirty = false;

  Future<void> _save() {
    _dirty = true;
    return _writing ??= () async {
      try {
        await Future<void>.delayed(Duration.zero);
        while (_dirty) {
          _dirty = false;
          final clear = jsonEncode(_cache ?? {});
          final key = await (await _secret()).extractBytes();
          await _io.write(await compute(_seal, (clear, key)));
        }
      } finally {
        _writing = null;
      }
    }();
  }

  @override
  Future<void> remember(String key, String value) async {
    (await _load())[key] = value;
    await _save();
  }

  @override
  Future<String?> recall(String key) async => (await _load())[key];

  @override
  Future<Map<String, String>> all() async => Map.of(await _load());

  @override
  Future<void> forget(String key) async {
    (await _load()).remove(key);
    await _save();
  }

  @override
  Future<String> exportJson() async =>
      const JsonEncoder.withIndent('  ').convert(await _load());

  @override
  Future<void> eraseAll() async {
    _cache = {};
    await _writing;
    await _io.delete();
  }
}
