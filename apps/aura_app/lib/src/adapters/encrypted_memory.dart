/// Aura's memory: one AES-256-GCM encrypted file on the device. The key
/// lives in the Keychain / Android Keystore and never leaves the phone.
/// Pure-Dart crypto, so the same store works on desktop and web later.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:aura_core/aura_core.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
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
  const storage = FlutterSecureStorage();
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
  final _algo = AesGcm.with256bits();
  Map<String, String>? _cache;
  SecretKey? _key;

  Future<SecretKey> _secret() async => _key ??= SecretKey(await _keyProvider());

  Future<Map<String, String>> _load() async {
    if (_cache != null) return _cache!;
    final bytes = await _io.read();
    if (bytes == null || bytes.isEmpty) return _cache = {};
    try {
      final box = SecretBox.fromConcatenation(bytes,
          nonceLength: _algo.nonceLength, macLength: _algo.macAlgorithm.macLength);
      final clear = await _algo.decrypt(box, secretKey: await _secret());
      return _cache = (jsonDecode(utf8.decode(clear)) as Map).cast<String, String>();
    } catch (_) {
      // Wrong key (e.g. app reinstalled) or corrupted file: start clean
      // rather than crash. The old data is unreadable by design.
      return _cache = {};
    }
  }

  Future<void> _save() async {
    final clear = utf8.encode(jsonEncode(_cache ?? {}));
    final box = await _algo.encrypt(clear, secretKey: await _secret());
    await _io.write(box.concatenation());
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
    await _io.delete();
  }
}
