/// Keeps an eye on the PC: new programs that start with Windows, disk
/// space, Windows updates (pending restart, last install), antivirus and
/// whether the documents are backed up by OneDrive. A quick check every
/// few hours; Aura speaks up only about what changed or needs the user.
library;

import 'dart:convert';

import 'package:aura_core/aura_core.dart';

import '../adapters/pc_tools.dart';

class GuardReport {
  const GuardReport({
    required this.startup,
    required this.text,
    required this.alerts,
  });
  final List<String> startup;
  final String text;
  final List<String> alerts;
}

class PcGuard {
  PcGuard(this.store, {PowerShell? powerShell})
    : _ps = powerShell ?? runPowerShell;
  final MemoryStore store;
  final PowerShell _ps;
  static const startupKey = 'guard:startup';
  static const toldKey = 'guard:told';

  static const _script = r'''
$o = @{}
$o.startup = @(Get-CimInstance Win32_StartupCommand -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) +
  @(Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue |
    ForEach-Object { $_.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { $_.Name } }) | Sort-Object -Unique
$o.disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object { @{ n = $_.DeviceID; free = [math]::Round($_.FreeSpace/1GB,1); size = [math]::Round($_.Size/1GB,1) } })
$o.reboot = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
try { $h = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher(); $c = $h.GetTotalHistoryCount(); if ($c -gt 0) { $o.lastUpdate = ($h.QueryHistory(0,1) | Select-Object -First 1).Date.ToString('yyyy-MM-dd') } } catch {}
try { $m = Get-MpComputerStatus -ErrorAction Stop; $o.av = $m.AntivirusEnabled; $o.rt = $m.RealTimeProtectionEnabled; $o.sigAge = $m.AntivirusSignatureAge } catch {}
$o.docs = [Environment]::GetFolderPath('MyDocuments')
$o | ConvertTo-Json -Depth 4 -Compress
''';

  Future<GuardReport> check({DateTime? now}) async {
    final j = (jsonDecode(await _ps(_script)) as Map).cast<String, Object?>();
    return evaluate(j, now: now ?? DateTime.now());
  }

  /// Pure part: what the readings mean (tested without Windows).
  static GuardReport evaluate(Map<String, Object?> j, {required DateTime now}) {
    final startup = [for (final s in (j['startup'] as List? ?? const [])) '$s'];
    final parts = <String>[];
    final alerts = <String>[];
    parts.add('${startup.length} programmi all\'avvio');
    for (final d in (j['disks'] as List? ?? const [])) {
      final m = (d as Map).cast<String, Object?>();
      final free = (m['free'] as num?)?.toDouble() ?? 0;
      final size = (m['size'] as num?)?.toDouble() ?? 0;
      parts.add(
        'disco ${m['n']} ${free.toStringAsFixed(0)} GB liberi su '
        '${size.toStringAsFixed(0)}',
      );
      if (size > 0 && (free / size < .08 || free < 8)) {
        alerts.add('il disco ${m['n']} è quasi pieno');
      }
    }
    if (j['reboot'] == true) {
      alerts.add(
        'Windows ha aggiornamenti installati che aspettano un '
        'riavvio',
      );
    }
    final last = DateTime.tryParse('${j['lastUpdate'] ?? ''}');
    if (last != null) {
      final days = now.difference(last).inDays;
      parts.add('ultimo aggiornamento di Windows $days giorni fa');
      if (days > 45) {
        alerts.add('Windows non si aggiorna da più di un mese e mezzo');
      }
    }
    if (j.containsKey('av')) {
      final ok = j['av'] == true && j['rt'] == true;
      parts.add(ok ? 'antivirus attivo' : 'antivirus NON attivo');
      if (!ok) alerts.add('la protezione antivirus di Windows è spenta');
      final age = (j['sigAge'] as num?)?.toInt() ?? 0;
      if (ok && age > 7) {
        alerts.add(
          'le definizioni dell\'antivirus sono vecchie di oltre '
          'una settimana',
        );
      }
    }
    final docs = '${j['docs'] ?? ''}';
    final backed = docs.toLowerCase().contains('onedrive');
    parts.add(
      backed
          ? 'i Documenti sono salvati anche su OneDrive'
          : 'i Documenti NON hanno un backup su OneDrive',
    );
    return GuardReport(
      startup: startup,
      text:
          '${parts.join('; ')}.'
          '${alerts.isEmpty ? '' : ' Da sistemare: ${alerts.join('; ')}.'}',
      alerts: alerts,
    );
  }

  /// The periodic check: what to tell the user now (new startup programs,
  /// new problems), each said once.
  Future<List<String>> news() async {
    final r = await check();
    final out = <String>[];
    final before = await store.recall(startupKey);
    await store.remember(startupKey, jsonEncode(r.startup));
    if (before != null) {
      final old = (jsonDecode(before) as List).map((e) => '$e').toSet();
      final added = r.startup.where((s) => !old.contains(s)).toList();
      if (added.isNotEmpty) {
        out.add(
          'Un nuovo programma parte con Windows: ${added.join(', ')}. '
          'Se non l\'hai installato tu, dimmelo e controlliamo.',
        );
      }
    }
    final told = (await store.recall(toldKey))?.split('\n').toSet() ?? {};
    for (final a in r.alerts) {
      if (told.add(a)) out.add('Avviso PC: $a.');
    }
    // Problems solved can be told again if they come back.
    told.retainAll(r.alerts);
    await store.remember(toldKey, told.join('\n'));
    return out;
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'controllo_pc',
      description:
          'Controllo di salute del PC: programmi all\'avvio, spazio sui '
          'dischi, aggiornamenti di Windows, antivirus, backup dei documenti.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) async {
        try {
          final r = await check();
          return '${r.text} Programmi all\'avvio: ${r.startup.join(', ')}.';
        } catch (e) {
          return 'controllo non riuscito: ${'$e'.split('\n').first}';
        }
      },
    ),
  ];
}
