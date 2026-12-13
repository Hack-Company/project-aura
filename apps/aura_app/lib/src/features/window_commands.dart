/// Windows by voice: "affianca Word e Chrome", "chiudi tutto tranne
/// Chrome", "riporta su Word", "riduci tutto". Windows are closed the
/// polite way (as with the X), so programs still ask to save.
library;

import 'dart:convert';

import 'package:aura_core/aura_core.dart';

import '../adapters/pc_tools.dart';

class WindowCommands {
  WindowCommands({PowerShell? powerShell}) : _ps = powerShell ?? runPowerShell;
  final PowerShell _ps;

  static const _native = r'''
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class AuraWin {
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int ht, bool r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
}
"@
Add-Type -AssemblyName System.Windows.Forms
$a = $env:AURA_ARG | ConvertFrom-Json
function Find($q) {
  if (-not $q) { return $null }
  $q = $q.ToLower()
  Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -and
    ($_.MainWindowTitle.ToLower().Contains($q) -or $_.ProcessName.ToLower().Contains($q)) } |
    Select-Object -First 1
}
''';

  static const _script = r'''
$area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
switch ($a.azione) {
  'affianca' {
    $p1 = Find $a.app; $p2 = Find $a.app2
    if (-not $p1) { "non trovo $($a.app)"; break }
    $half = [int]($area.Width / 2)
    [void][AuraWin]::ShowWindow($p1.MainWindowHandle, 9)
    [void][AuraWin]::MoveWindow($p1.MainWindowHandle, $area.X, $area.Y, $half, $area.Height, $true)
    if ($p2) {
      [void][AuraWin]::ShowWindow($p2.MainWindowHandle, 9)
      [void][AuraWin]::MoveWindow($p2.MainWindowHandle, $area.X + $half, $area.Y, $area.Width - $half, $area.Height, $true)
      "affiancate: $($p1.MainWindowTitle) | $($p2.MainWindowTitle)"
    } else { "messa a sinistra: $($p1.MainWindowTitle)" }
  }
  'riporta' {
    $p = Find $a.app
    if (-not $p) { "non trovo $($a.app)"; break }
    [void][AuraWin]::ShowWindow($p.MainWindowHandle, 9)
    [void][AuraWin]::SetForegroundWindow($p.MainWindowHandle)
    "in primo piano: $($p.MainWindowTitle)"
  }
  'massimizza' {
    $p = Find $a.app
    if (-not $p) { "non trovo $($a.app)"; break }
    [void][AuraWin]::ShowWindow($p.MainWindowHandle, 3)
    [void][AuraWin]::SetForegroundWindow($p.MainWindowHandle)
    "a tutto schermo: $($p.MainWindowTitle)"
  }
  'riduci_tutto' {
    (New-Object -ComObject Shell.Application).MinimizeAll()
    'tutte le finestre ridotte'
  }
  'chiudi' {
    $p = Find $a.app
    if (-not $p) { "non trovo $($a.app)"; break }
    [void]$p.CloseMainWindow()
    "chiusa: $($p.MainWindowTitle)"
  }
  'chiudi_tranne' {
    $keep = @($a.app, $a.app2) | Where-Object { $_ } | ForEach-Object { $_.ToLower() }
    $closed = @()
    Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -and
      $_.Id -ne [int]$env:AURA_PID -and
      @('explorer','aura_app','auraos','textinputhost','applicationframehost','shellexperiencehost','searchhost','startmenuexperiencehost','windowsterminal','cmd','powershell','pwsh','conhost','openconsole','runner.listener','runner.worker') -notcontains $_.ProcessName.ToLower() } |
      ForEach-Object {
        $t = $_.MainWindowTitle.ToLower(); $n = $_.ProcessName.ToLower()
        $kept = $false
        foreach ($k in $keep) { if ($t.Contains($k) -or $n.Contains($k)) { $kept = $true } }
        if (-not $kept) { [void]$_.CloseMainWindow(); $closed += $_.MainWindowTitle }
      }
    if ($closed.Count -eq 0) { 'niente da chiudere' } else { 'chiuse (se c''era da salvare, lo chiedono): ' + ($closed -join '; ') }
  }
  default { 'azione sconosciuta' }
}
''';

  Future<String> run(String action, {String app = '', String app2 = ''}) => _ps(
    '$_native$_script',
    arg: jsonEncode({'azione': action, 'app': app, 'app2': app2}),
  );

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'gestisci_finestre',
      description:
          'Sistema le finestre aperte: "affianca" mette app a sinistra e '
          'app2 a destra; "riporta" porta su una finestra (anche ridotta); '
          '"massimizza"; "chiudi" una; "chiudi_tranne" chiude tutte tranne '
          'app (e app2), lasciando aperti i terminali (chiudendoli si '
          'perderebbe il lavoro in corso senza avviso); "riduci_tutto" '
          'mostra il desktop.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'azione': {
            'type': 'string',
            'enum': [
              'affianca',
              'riporta',
              'massimizza',
              'chiudi',
              'chiudi_tranne',
              'riduci_tutto',
            ],
          },
          'app': {'type': 'string', 'description': 'es. Word, Chrome'},
          'app2': {'type': 'string'},
        },
        'required': ['azione'],
      },
      run: (i) async {
        try {
          final out = await run(
            '${i['azione']}',
            app: '${i['app'] ?? ''}',
            app2: '${i['app2'] ?? ''}',
          );
          return out.isEmpty ? 'fatto' : out;
        } catch (e) {
          return 'non riuscito: ${'$e'.split('\n').first}';
        }
      },
    ),
  ];
}
