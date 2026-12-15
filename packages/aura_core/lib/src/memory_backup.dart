/// Encrypted backup of Aura's memory: everything she knows, sealed with a
/// password the user chooses (AES-256-GCM, key from PBKDF2 with a random
/// salt). Without the password the file is unreadable.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import 'ports.dart';

class MemoryBackup {
  MemoryBackup._();

  static const _magic = 'AURA-BACKUP-1';
  static final _aes = AesGcm.with256bits();

  static Future<SecretKey> _key(String password, List<int> salt) =>
      Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 120000,
        bits: 256,
      ).deriveKeyFromPassword(password: password, nonce: salt);

  /// The whole memory, sealed: a text file's content.
  static Future<String> export(MemoryStore store, String password) async {
    final rnd = Random.secure();
    final salt = List<int>.generate(16, (_) => rnd.nextInt(256));
    final box = await _aes.encrypt(
      utf8.encode(jsonEncode(await store.all())),
      secretKey: await _key(password, salt),
    );
    return '$_magic\n${base64.encode(salt)}\n'
        '${base64.encode(box.concatenation())}\n';
  }

  /// Puts back what [export] sealed. Entries already there with the same
  /// name are replaced; the others stay. Returns how many were restored;
  /// throws [FormatException] on a wrong password or a damaged file.
  static Future<int> restore(
    MemoryStore store,
    String file,
    String password,
  ) async {
    final lines = file.trim().split(RegExp(r'\r?\n'));
    if (lines.length < 3 || lines[0].trim() != _magic) {
      throw const FormatException('non è un backup di Aura');
    }
    final Map<String, Object?> data;
    try {
      final salt = base64.decode(lines[1].trim());
      final box = SecretBox.fromConcatenation(
        base64.decode(lines[2].trim()),
        nonceLength: _aes.nonceLength,
        macLength: _aes.macAlgorithm.macLength,
      );
      final clear = await _aes.decrypt(
        box,
        secretKey: await _key(password, salt),
      );
      data = (jsonDecode(utf8.decode(clear)) as Map).cast<String, Object?>();
    } catch (_) {
      throw const FormatException('password sbagliata o file rovinato');
    }
    for (final e in data.entries) {
      await store.remember(e.key, '${e.value}');
    }
    return data.length;
  }
}
