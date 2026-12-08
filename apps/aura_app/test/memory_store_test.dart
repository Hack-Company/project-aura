import 'package:aura_app/src/adapters/encrypted_memory.dart';
import 'package:flutter_test/flutter_test.dart';

class RamIO implements BlobIO {
  List<int>? bytes;
  @override
  Future<void> delete() async => bytes = null;
  @override
  Future<List<int>?> read() async => bytes;
  @override
  Future<void> write(List<int> b) async => bytes = List.of(b);
}

void main() {
  final key = List<int>.generate(32, (i) => i);

  test('data is encrypted at rest and survives a restart', () async {
    final io = RamIO();
    final a = EncryptedMemoryStore(io: io, keyProvider: () async => key);
    await a.remember('fact:1', 'allergico alle noci');
    expect(String.fromCharCodes(io.bytes!), isNot(contains('noci')));

    final b = EncryptedMemoryStore(io: io, keyProvider: () async => key);
    expect(await b.recall('fact:1'), 'allergico alle noci');
  });

  test('wrong key cannot read, erase removes the file', () async {
    final io = RamIO();
    final a = EncryptedMemoryStore(io: io, keyProvider: () async => key);
    await a.remember('k', 'v');
    final other = EncryptedMemoryStore(
        io: io, keyProvider: () async => List<int>.filled(32, 7));
    expect(await other.all(), isEmpty);
    await a.eraseAll();
    expect(io.bytes, isNull);
  });
}
