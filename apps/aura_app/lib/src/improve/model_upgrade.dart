import 'dart:async';
import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;

import '../adapters/local_llm.dart';
import '../adapters/model_store.dart';
import '../adapters/pc_hardware.dart';
import '../adapters/sys_load_stub.dart'
    if (dart.library.ffi) '../adapters/sys_load.dart';

/// A brain in the online catalog (models/catalog.json in the repository):
/// when a better one comes out it is added there, no new app needed.
class CatalogBrain {
  const CatalogBrain({
    required this.model,
    required this.score,
    this.minVramGb = 0,
    this.minRamGb = 0,
  });

  final SpeechModel model;

  /// Quality on Aura's own bench (higher is better).
  final int score;

  /// Graphics card memory it needs to run there (0: any), and PC memory.
  final double minVramGb;
  final double minRamGb;

  static CatalogBrain? fromJson(Map<String, Object?> j) {
    final id = j['id'], url = j['url'];
    if (id is! String || url is! String || !url.startsWith('https://')) {
      return null;
    }
    return CatalogBrain(
      model: SpeechModel(
        id: id,
        title: '${j['title'] ?? id}',
        url: url,
        files: const ['model.gguf'],
        approxMb: (j['approxMb'] as num?)?.toInt() ?? 0,
      ),
      score: (j['score'] as num?)?.toInt() ?? 0,
      minVramGb: (j['minVramGb'] as num?)?.toDouble() ?? 0,
      minRamGb: (j['minRamGb'] as num?)?.toDouble() ?? 0,
    );
  }

  bool fits(PcHardware hw) =>
      hw.ramGb >= minRamGb && (minVramGb == 0 || hw.vramGb >= minVramGb);
}

/// Looks for a better brain while the PC rests: downloads it, tries it on
/// the user's real past requests next to the current one, and switches
/// only if it does at least as well.
class ModelUpgradeJob implements ImprovementJob {
  ModelUpgradeJob({
    required this.models,
    required this.store,
    required this.log,
    required this.current,
    required this.currentClient,
    required this.tools,
    required this.onUpgrade,
    http.Client? client,
    this.catalogUrl =
        'https://raw.githubusercontent.com/Hack-Company/project-aura/main/models/catalog.json',
  }) : _http = client ?? http.Client();

  final ModelStore models;
  final MemoryStore store;
  final ExperienceLog log;
  final Future<SpeechModel?> Function() current;
  final LocalLlmClient? Function() currentClient;
  final List<AuraTool> Function() tools;

  /// The chosen brain changed: reload it.
  final Future<void> Function() onUpgrade;
  final String catalogUrl;
  final http.Client _http;

  static const key = 'improve:brain';
  static const triedKey = 'improve:brain-tried';

  @override
  String get id => 'brain-upgrade';
  @override
  Duration get every => const Duration(hours: 24);

  /// Built-in scores, for brains the catalog does not list.
  static const known = {
    'qwen3.5-0.8b': 20,
    'qwen3.5-2b-q4km': 35,
    'qwen3.5-4b-q4km': 60,
    'qwen3.5-9b-iq3xxs': 68,
    'qwen3.5-9b-q4km': 75,
  };

  /// The upgraded brain, if one was chosen and is on disk.
  static Future<SpeechModel?> chosen(MemoryStore store, ModelStore m) async {
    final raw = await store.recall(key);
    if (raw == null) return null;
    try {
      final c = CatalogBrain.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
      );
      // One that no longer fits this PC (or was picked from a wrong memory
      // reading) is ignored: the brain the hardware can hold comes first.
      if (c != null &&
          c.fits(await PcHardware.detect()) &&
          await m.isReady(c.model)) {
        return c.model;
      }
    } catch (_) {}
    return null;
  }

  Future<List<CatalogBrain>> _catalog() async {
    final r = await _http
        .get(Uri.parse(catalogUrl))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) return const [];
    return [
      for (final e in (jsonDecode(r.body) as Map)['brains'] as List? ?? [])
        ?CatalogBrain.fromJson((e as Map).cast<String, Object?>()),
    ];
  }

  @override
  Future<Map<String, int>> run(WorkToken token) async {
    final now = await current();
    if (now == null) return const {};
    final cat = await _catalog();
    final nowScore =
        cat.where((c) => c.model.id == now.id).firstOrNull?.score ??
        known[now.id] ??
        0;
    final hw = await PcHardware.detect();
    final tried = (await store.recall(triedKey) ?? '').split('|').toSet();
    final better =
        cat
            .where((c) => c.score >= nowScore + 5 && c.fits(hw))
            .where((c) => !tried.contains(c.model.id))
            .toList()
          ..sort((a, b) => b.score.compareTo(a.score));
    if (better.isEmpty) return const {};
    final cand = better.first;
    if (!await models.isReady(cand.model)) {
      // The download goes on by itself (network only, no CPU to speak of).
      if (models.running(cand.model) == null) {
        models.install(cand.model).listen((_) {}, onError: (_) {});
        return {'Download di un cervello migliore': 1};
      }
      return const {};
    }
    // Room to load it next to the current one, on the processor.
    final s = SysLoad.instance.sample();
    final freeGb = s.ramTotalGb - s.ramUsedGb;
    if (s.ramTotalGb > 0 && freeGb < cand.model.approxMb / 1024 * 1.3 + 1.5) {
      return const {};
    }
    final bench = [
      for (final e in (await log.all()).reversed)
        if (e.verdict == 'good' && e.tools.isNotEmpty) e,
    ].take(6).toList();
    final cur = currentClient();
    if (bench.length < 4 || cur == null) return const {};
    final trial = LocalLlmClient(models, model: cand.model);
    var newRight = 0, oldRight = 0;
    try {
      for (final c in bench) {
        if (token.stopped) return const {};
        final (a, _) = await trial.probeTool(c.question, tools());
        if (a == c.tools.first) newRight++;
        final (b, _) = await cur.probeTool(c.question, tools());
        if (b == c.tools.first) oldRight++;
      }
    } finally {
      await trial.dispose();
    }
    tried.add(cand.model.id);
    await store.remember(triedKey, tried.join('|'));
    if (newRight < oldRight) {
      // Not better here: the file goes, the current brain stays.
      await models.delete(cand.model);
      return {'Cervelli nuovi provati': 1};
    }
    await store.remember(
      key,
      jsonEncode({
        'id': cand.model.id,
        'title': cand.model.title,
        'url': cand.model.url,
        'approxMb': cand.model.approxMb,
        'score': cand.score,
        'minVramGb': cand.minVramGb,
        'minRamGb': cand.minRamGb,
      }),
    );
    await onUpgrade();
    return {'Cervelli nuovi provati': 1, 'Cervello aggiornato': 1};
  }
}
