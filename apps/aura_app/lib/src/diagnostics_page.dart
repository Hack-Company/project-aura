import 'dart:async';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

import 'adapters/local_llm.dart';
import 'adapters/sys_load_stub.dart'
    if (dart.library.ffi) 'adapters/sys_load.dart';

import 'services.dart' show thermalStatus;

/// CPU time of this process and of its busiest threads, read from /proc
/// (Linux and Android); on Windows the process total from the system.
class CpuSampler {
  ({int total, Map<String, int> threads})? _last;
  DateTime? _at;
  double? _lastWin;

  static int _ticks(String stat) {
    // Fields after "(name)": utime and stime are the 12th and 13th.
    final f = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
    return int.parse(f[11]) + int.parse(f[12]);
  }

  static ({int total, Map<String, int> threads}) _read() {
    final total = _ticks(File('/proc/self/stat').readAsStringSync());
    final threads = <String, int>{};
    for (final t in Directory('/proc/self/task').listSync()) {
      try {
        final s = File('${t.path}/stat').readAsStringSync();
        final name = s.substring(s.indexOf('(') + 1, s.lastIndexOf(')'));
        final key = '$name #${t.path.split('/').last}';
        threads[key] = _ticks(s);
      } catch (_) {}
    }
    return (total: total, threads: threads);
  }

  /// Percent of one core used since the previous call (100 = one full
  /// core), and the five busiest threads. Null the first time.
  ({double total, List<(String, double)> top})? sample() {
    final now = DateTime.now();
    if (Platform.isWindows) {
      final cur = SysLoad.instance.processCpuSeconds();
      final last = _lastWin, at = _at;
      _lastWin = cur;
      _at = now;
      if (cur == null || last == null || at == null) return null;
      final secs = now.difference(at).inMilliseconds / 1000;
      if (secs <= 0) return null;
      return (total: (cur - last) / secs * 100, top: const []);
    }
    if (!Platform.isAndroid && !Platform.isLinux) return null;
    final cur = _read();
    final last = _last;
    final at = _at;
    _last = cur;
    _at = now;
    if (last == null || at == null) return null;
    final secs = now.difference(at).inMilliseconds / 1000;
    if (secs <= 0) return null;
    double pct(int ticks) => ticks / 100 / secs * 100; // 100 ticks/s
    final top = [
      for (final e in cur.threads.entries)
        if (last.threads[e.key] case final before?)
          (e.key, pct(e.value - before)),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    return (total: pct(cur.total - last.total), top: top.take(5).toList());
  }
}

/// "Tempi e consumi": how long each step of the last voice turn took, and
/// how much the app is using now. For finding what is slow on a phone.
class DiagnosticsPage extends StatefulWidget {
  const DiagnosticsPage({super.key});

  @override
  State<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends State<DiagnosticsPage> {
  final _cpu = CpuSampler();
  Timer? _timer;
  ({double total, List<(String, double)> top})? _usage;
  int? _heat;
  SysSample? _sys;

  @override
  void initState() {
    super.initState();
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _tick());
  }

  Future<void> _tick() async {
    final u = _cpu.sample();
    final h = Platform.isAndroid ? await thermalStatus() : null;
    final sys = Platform.isWindows ? SysLoad.instance.sample() : null;
    if (mounted) {
      setState(() {
        _usage = u ?? _usage;
        _heat = h;
        _sys = sys ?? _sys;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final marks = voiceTrace.marks;
    final title = Theme.of(context).textTheme.titleMedium;
    final u = _usage;
    String secs(Duration d) =>
        '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
    return Scaffold(
      appBar: AppBar(title: const Text('Tempi e consumi')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Ultima domanda', style: title),
          const SizedBox(height: 8),
          if (marks.isEmpty)
            const Text('Ancora nessuna: chiamami o scrivimi una domanda.'),
          for (var i = 0; i < marks.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 64,
                    child: Text(
                      secs(marks[i].$2),
                      style: const TextStyle(fontFeatures: []),
                    ),
                  ),
                  SizedBox(
                    width: 64,
                    child: Text(
                      i == 0 ? '' : '+${secs(marks[i].$2 - marks[i - 1].$2)}',
                      style: const TextStyle(color: Colors.white60),
                    ),
                  ),
                  Expanded(child: Text(marks[i].$1)),
                ],
              ),
            ),
          const SizedBox(height: 24),
          Text('Adesso', style: title),
          const SizedBox(height: 8),
          Text(
            'Processore usato dall\'app: '
            '${u == null ? '…' : '${u.total.toStringAsFixed(0)}% di un core'}',
            key: const Key('diag-cpu'),
          ),
          Text('Memoria: ${(ProcessInfo.currentRss / 1048576).round()} MB'),
          Text(
            'Cervello: ${LocalLlmClient.status}',
            key: const Key('diag-brain'),
          ),
          if (Platform.isWindows && _sys != null)
            Text(
              'Processore del PC (tutte le app): '
              '${_sys!.cpu.toStringAsFixed(0)}%, memoria '
              '${_sys!.ramUsedGb.toStringAsFixed(1)} / '
              '${_sys!.ramTotalGb.toStringAsFixed(0)} GB',
              key: const Key('diag-pc'),
            ),
          if (Platform.isAndroid)
            Text(
              'Temperatura secondo Android: ${switch (_heat) {
                null => '…',
                0 => 'normale',
                1 => 'tiepido',
                2 => 'caldo',
                3 => 'molto caldo',
                _ => 'critico',
              }}${_heat == null ? '' : ' ($_heat)'}',
            ),
          if (u != null && u.top.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Parti più impegnate:'),
            for (final (name, pct) in u.top)
              Text(
                '  ${pct.toStringAsFixed(0)}%  $name',
                style: const TextStyle(color: Colors.white70),
              ),
          ],
          const SizedBox(height: 24),
          const Text(
            'Se qualcosa è lento, mandami uno screenshot di questa pagina '
            'subito dopo la domanda.',
            style: TextStyle(color: Colors.white60),
          ),
        ],
      ),
    );
  }
}
