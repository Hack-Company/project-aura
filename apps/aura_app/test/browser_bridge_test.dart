import 'dart:convert';
import 'dart:io';

import 'package:aura_app/src/adapters/browser_bridge.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  FlutterSecureStorage.setMockInitialValues({});

  test('the extension asks with the code, strangers are refused', () async {
    final llm = FakeLlm(
      reply: (r) => 'Parla di ${r.notes.contains('Gatti') ? 'gatti' : '?'}.',
    );
    final brain = AuraBrain(llm: llm, tts: RecordingTts());
    final bridge = BrowserBridge(brain, port: 47793);
    await bridge.start();
    final code = await BrowserBridge.token();
    final http = HttpClient();
    Future<(int, Map<String, Object?>)> call(
      String method,
      String path, {
      String? token,
      String origin = 'chrome-extension://abc',
      Object? body,
    }) async {
      final req = await http.openUrl(
        method,
        Uri.parse('http://127.0.0.1:47793$path'),
      );
      req.headers.set('origin', origin);
      if (token != null) req.headers.set('x-aura-token', token);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      final text = await utf8.decoder.bind(res).join();
      return (
        res.statusCode,
        text.isEmpty
            ? <String, Object?>{}
            : (jsonDecode(text) as Map).cast<String, Object?>(),
      );
    }

    expect((await call('GET', '/ping')).$1, 401);
    expect((await call('GET', '/ping', token: code)).$1, 200);
    expect(
      (await call('GET', '/ping', token: code, origin: 'https://evil.com')).$1,
      401,
    );
    final (status, j) = await call(
      'POST',
      '/ask',
      token: code,
      body: {'q': 'di cosa parla?', 'title': 'Gatti', 'text': 'I gatti...'},
    );
    expect(status, 200);
    expect(j['answer'], 'Parla di gatti.');
    http.close();
    await bridge.stop();
  });
}
