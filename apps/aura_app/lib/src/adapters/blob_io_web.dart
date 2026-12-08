/// Web: the encrypted memory lives in the browser's localStorage. It is
/// still AES-256-GCM ciphertext; the key is kept by flutter_secure_storage.
library;

import 'dart:convert';

import 'package:web/web.dart' as web;

import 'encrypted_memory.dart';

const _slot = 'aura_memory_v1';

BlobIO platformBlobIO() => _LocalStorageBlobIO();

class _LocalStorageBlobIO implements BlobIO {
  @override
  Future<List<int>?> read() async {
    final v = web.window.localStorage.getItem(_slot);
    return v == null ? null : base64Decode(v);
  }

  @override
  Future<void> write(List<int> bytes) async =>
      web.window.localStorage.setItem(_slot, base64Encode(bytes));

  @override
  Future<void> delete() async => web.window.localStorage.removeItem(_slot);
}
