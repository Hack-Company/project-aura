/// What Aura can do on a PC (Windows, macOS, Linux), offered to the cloud
/// model as tools. Programs are started directly, never through a shell
/// command line built from the model's text.
library;

import 'dart:io';

import 'package:aura_core/aura_core.dart';

/// Starts [exe] with [args]; replaced in tests.
typedef Launch = Future<bool> Function(String exe, List<String> args);

Future<bool> _launch(String exe, List<String> args) async {
  try {
    await Process.start(exe, args, mode: ProcessStartMode.detached);
    return true;
  } catch (_) {
    return false;
  }
}

class DesktopActions {
  DesktopActions({Launch? launch, List<Directory>? startMenus, String? os})
    : _launch_ = launch ?? _launch,
      _os = os ?? Platform.operatingSystem,
      _startMenus = startMenus ?? _defaultStartMenus();

  final Launch _launch_;
  final String _os;
  final List<Directory> _startMenus;

  static List<Directory> _defaultStartMenus() {
    if (!Platform.isWindows) return const [];
    final env = Platform.environment;
    const tail = r'Microsoft\Windows\Start Menu\Programs';
    return [
      if (env['APPDATA'] != null) Directory('${env['APPDATA']}\\$tail'),
      if (env['ProgramData'] != null) Directory('${env['ProgramData']}\\$tail'),
    ];
  }

  /// Built-in Windows programs that have no Start menu shortcut.
  static const _windowsBuiltIns = {
    'calcolatrice': 'calc.exe',
    'calculator': 'calc.exe',
    'blocco note': 'notepad.exe',
    'notepad': 'notepad.exe',
    'paint': 'mspaint.exe',
    'esplora risorse': 'explorer.exe',
    'explorer': 'explorer.exe',
    'impostazioni': 'ms-settings:',
    'settings': 'ms-settings:',
    'task manager': 'taskmgr.exe',
    'gestione attività': 'taskmgr.exe',
  };

  /// The Start menu shortcut whose name best matches [name], if any.
  Future<File?> findShortcut(String name) async {
    final want = name.toLowerCase().trim();
    if (want.isEmpty) return null;
    File? best;
    var bestScore = 0;
    for (final dir in _startMenus) {
      if (!await dir.exists()) continue;
      try {
        await for (final e in dir.list(recursive: true, followLinks: false)) {
          if (e is! File || !e.path.toLowerCase().endsWith('.lnk')) continue;
          final base = e.uri.pathSegments.last;
          final label = Uri.decodeComponent(
            base.substring(0, base.length - 4),
          ).toLowerCase();
          // Exact name beats "starts with" beats "contains"; shorter wins
          // ties ("Spotify" over "Spotify Uninstall").
          final score = label == want
              ? 3000
              : label.startsWith(want)
              ? 2000 - label.length
              : label.contains(want)
              ? 1000 - label.length
              : 0;
          if (score > bestScore) {
            bestScore = score;
            best = e;
          }
        }
      } catch (_) {
        // Unreadable folder: skip it.
      }
    }
    return best;
  }

  Future<String> openApp(String name) async {
    final n = name.trim();
    if (n.isEmpty) return 'manca il nome dell\'app';
    switch (_os) {
      case 'windows':
        final link = await findShortcut(n);
        if (link != null) {
          return await _launch_('explorer.exe', [link.path])
              ? 'apro ${_label(link)}'
              : 'non riesco ad aprire $n';
        }
        final builtIn = _windowsBuiltIns[n.toLowerCase()];
        if (builtIn != null) {
          // System programs start directly (found on PATH); URIs such as
          // ms-settings: go through the shell.
          return await (builtIn.endsWith('.exe')
                  ? _launch_(builtIn, const [])
                  : _launch_('explorer.exe', [builtIn]))
              ? 'apro $n'
              : 'non riesco ad aprire $n';
        }
        return 'non trovo un\'app chiamata "$n" nel menu Start';
      case 'macos':
        return await _launch_('open', ['-a', n])
            ? 'apro $n'
            : 'non trovo un\'app chiamata "$n"';
      default:
        return await _launch_('gtk-launch', [n.toLowerCase()])
            ? 'apro $n'
            : 'non trovo un\'app chiamata "$n"';
    }
  }

  static String _label(File f) {
    final base = f.uri.pathSegments.last;
    return Uri.decodeComponent(base.substring(0, base.length - 4));
  }

  Future<String> openUrl(String raw) async {
    var url = raw.trim();
    if (url.isEmpty) return 'manca l\'indirizzo';
    if (!url.contains('://')) url = 'https://$url';
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
      return 'indirizzo non valido';
    }
    final ok = switch (_os) {
      'windows' => await _launch_('rundll32.exe', [
        'url.dll,FileProtocolHandler',
        uri.toString(),
      ]),
      'macos' => await _launch_('open', [uri.toString()]),
      _ => await _launch_('xdg-open', [uri.toString()]),
    };
    return ok ? 'apro ${uri.host}' : 'non riesco ad aprire il browser';
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'apri_app',
      description:
          'Apre un programma installato sul computer, dal nome '
          '(es. "Spotify", "Word", "Calcolatrice").',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string'},
        },
        'required': ['nome'],
      },
      run: (i) => openApp('${i['nome'] ?? ''}'),
    ),
    FunctionTool(
      name: 'apri_sito',
      description: 'Apre una pagina web nel browser del computer.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'indirizzo': {'type': 'string', 'description': 'URL completo'},
        },
        'required': ['indirizzo'],
      },
      run: (i) => openUrl('${i['indirizzo'] ?? ''}'),
    ),
    FunctionTool(
      name: 'naviga',
      description:
          'Mostra il percorso verso un luogo su Google Maps, in '
          'auto, a piedi o in bici.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'destinazione': {'type': 'string'},
          'mezzo': {
            'type': 'string',
            'enum': ['auto', 'piedi', 'bici'],
          },
        },
        'required': ['destinazione'],
      },
      run: (i) => openUrl(
        Uri.https('www.google.com', '/maps/dir/', {
          'api': '1',
          'destination': '${i['destinazione'] ?? ''}',
          'travelmode': switch ('${i['mezzo'] ?? ''}') {
            'piedi' => 'walking',
            'bici' => 'bicycling',
            _ => 'driving',
          },
        }).toString(),
      ),
    ),
  ];
}
