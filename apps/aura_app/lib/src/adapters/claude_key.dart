/// The user's own online brain: which provider, its address and models, and
/// the API key, all typed in settings and kept in the platform keystore
/// (never in the repo, never in plain files).
library;

import 'dart:convert';

import 'package:aura_cloud/aura_cloud.dart';
import 'package:aura_core/aura_core.dart';

import 'secure_store.dart';

class CloudConfig {
  const CloudConfig({
    this.provider = 'groq',
    this.baseUrl = '',
    this.modelFast = '',
    this.modelSmart = '',
  });

  final String provider;

  /// Empty means the provider's default.
  final String baseUrl;
  final String modelFast;
  final String modelSmart;

  CloudProvider get info => CloudProvider.byId(provider);
  String get url => baseUrl.isNotEmpty ? baseUrl : info.baseUrl;
  String get fast => modelFast.isNotEmpty ? modelFast : info.modelFast;
  String get smart => modelSmart.isNotEmpty ? modelSmart : info.modelSmart;
  bool get isClaude => provider == 'claude';

  Map<String, Object?> toJson() => {
    'provider': provider,
    'baseUrl': baseUrl,
    'modelFast': modelFast,
    'modelSmart': modelSmart,
  };

  static CloudConfig fromJson(Map<String, Object?> j) => CloudConfig(
    provider: j['provider'] as String? ?? 'groq',
    baseUrl: j['baseUrl'] as String? ?? '',
    modelFast: j['modelFast'] as String? ?? '',
    modelSmart: j['modelSmart'] as String? ?? '',
  );
}

class ClaudeKey {
  static const _storage = secureStorage;
  static const _configName = 'aura_cloud_brain';
  static CloudConfig? _config;
  static final _keys = <String, String?>{};

  /// Claude keeps its old slot so existing keys keep working.
  static String _keyName(String provider) =>
      provider == 'claude' ? 'aura_claude_key' : 'aura_cloud_key_$provider';

  static Future<CloudConfig> config() async {
    final c = _config;
    if (c != null) return c;
    CloudConfig out = const CloudConfig();
    try {
      final raw = await _storage.read(key: _configName);
      if (raw != null && raw.isNotEmpty) {
        out = CloudConfig.fromJson(
          (jsonDecode(raw) as Map).cast<String, Object?>(),
        );
      }
    } catch (_) {}
    return _config = out;
  }

  static Future<void> saveConfig(CloudConfig c) async {
    _config = c;
    await _storage.write(key: _configName, value: jsonEncode(c.toJson()));
  }

  /// The key of the chosen provider.
  static Future<String?> read() async => keyFor((await config()).provider);

  static Future<String?> keyFor(String provider) async {
    if (_keys.containsKey(provider)) return _keys[provider];
    String? v;
    try {
      v = await _storage.read(key: _keyName(provider));
    } catch (_) {}
    return _keys[provider] = (v == null || v.isEmpty) ? null : v;
  }

  static Future<void> write(String? key) async {
    final p = (await config()).provider;
    final k = key?.trim() ?? '';
    _keys[p] = k.isEmpty ? null : k;
    if (k.isEmpty) {
      await _storage.delete(key: _keyName(p));
    } else {
      await _storage.write(key: _keyName(p), value: k);
    }
  }

  /// Ready to think online: a key where one is needed, an address where the
  /// provider has none.
  static Future<bool> ready() async {
    final c = await config();
    if (c.url.isEmpty || c.fast.isEmpty && !c.isClaude) return false;
    if (c.info.needsKey) return await read() != null;
    return true;
  }

  /// A client for the chosen provider, or null when not set up.
  static Future<LlmClient?> client({bool webSearch = true}) async {
    if (!await ready()) return null;
    final c = await config();
    if (c.isClaude) {
      return ClaudeLlmClient(
        apiKey: read,
        modelFast: c.fast,
        modelSmart: c.smart,
        webSearch: webSearch,
      );
    }
    return OpenAiCompatLlmClient(
      apiKey: read,
      baseUrl: c.url,
      modelFast: c.fast,
      modelSmart: c.smart,
      name: c.info.id == 'custom' ? 'il servizio online' : c.info.name,
    );
  }

  /// The free services, in the order they stand in for each other.
  static const freeOrder = ['groq', 'cerebras', 'gemini'];

  /// The chosen service, then any other free service with a saved key:
  /// when one hits its daily limit the next answers (the PC's own brain
  /// stays the last resort).
  static Future<LlmClient?> chain({bool webSearch = true}) async {
    final main = await client(webSearch: webSearch);
    if (main == null) return null;
    final chosen = (await config()).provider;
    LlmClient? tail;
    for (final id in freeOrder.reversed) {
      if (id == chosen) continue;
      final key = await keyFor(id);
      if (key == null) continue;
      final p = CloudProvider.byId(id);
      final c = OpenAiCompatLlmClient(
        apiKey: () async => key,
        baseUrl: p.baseUrl,
        modelFast: p.modelFast,
        modelSmart: p.modelSmart,
        name: p.name,
      );
      tail = tail == null ? c : FallbackLlmClient(c, tail);
    }
    return tail == null ? main : FallbackLlmClient(main, tail);
  }

  /// Settings changed: forget cached values (tests, provider switch).
  static void reset() {
    _config = null;
    _keys.clear();
  }
}
