/// Deeper PC actions for Aura on Windows: files, windows, media keys,
/// dictation, the state of the PC and web lookups. Every value the model
/// writes reaches PowerShell through an environment variable, never as
/// part of the script text, so it cannot become a command.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;

import 'screen_text.dart';

/// Runs a PowerShell [script]; [arg] is readable there as `$env:AURA_ARG`.
typedef PowerShell = Future<String> Function(String script, {String arg});

/// PowerShell for other Windows adapters (same safe argument passing).
Future<String> runPowerShell(String script, {String arg = ''}) =>
    _powerShell(script, arg: arg);

Future<String> _powerShell(String script, {String arg = ''}) async {
  final r = await Process.run(
    'powershell.exe',
    // Encoded: the script reaches PowerShell exactly as written, with no
    // command line quoting in between.
    [
      '-NoProfile',
      '-NonInteractive',
      '-EncodedCommand',
      base64.encode([
        for (final u in script.codeUnits) ...[u & 0xff, u >> 8],
      ]),
    ],
    environment: {'AURA_ARG': arg, 'AURA_PID': '$pid'},
    stdoutEncoding: utf8,
  );
  if (r.exitCode != 0) {
    throw ProcessException('powershell', const [], '${r.stderr}'.trim());
  }
  return '${r.stdout}'.trim();
}

class PcTools {
  PcTools({
    PowerShell? powerShell,
    http.Client? client,
    List<Directory>? folders,
    Future<bool> Function(String path)? open,
  }) : _ps = powerShell ?? _powerShell,
       _http = client ?? http.Client(),
       _folders = folders ?? _userFolders(),
       _open = open ?? _openWithShell;

  final PowerShell _ps;
  final http.Client _http;
  final List<Directory> _folders;
  final Future<bool> Function(String path) _open;

  static List<Directory> _userFolders() {
    final home =
        Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    if (home == null) return const [];
    return [
      for (final name in [
        'Desktop',
        'Documents',
        'Downloads',
        'Pictures',
        'Music',
        'Videos',
        'OneDrive',
      ])
        Directory('$home${Platform.pathSeparator}$name'),
    ];
  }

  static Future<bool> _openWithShell(String path) async {
    try {
      await Process.start(Platform.isWindows ? 'explorer.exe' : 'xdg-open', [
        path,
      ], mode: ProcessStartMode.detached);
      return true;
    } catch (_) {
      return false;
    }
  }

  // --- Files ---------------------------------------------------------------

  /// Kinds of file the search can keep to ("il PDF", "un foglio Excel").
  static const kinds = {
    'pdf': {'pdf'},
    'word': {'doc', 'docx', 'odt', 'rtf'},
    'excel': {'xls', 'xlsx', 'ods', 'csv'},
    'presentazione': {'ppt', 'pptx', 'odp'},
    'immagine': {'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'bmp'},
    'video': {'mp4', 'mkv', 'mov', 'avi', 'webm'},
    'audio': {'mp3', 'wav', 'flac', 'm4a', 'ogg'},
    'testo': {'txt', 'md'},
  };

  /// Files in the user's folders whose name contains every word of [query]
  /// (any name when empty but a kind or a date is given), of one [kind] of
  /// [kinds], changed after [since]; newest first when a date is asked.
  Future<List<File>> findFiles(
    String query, {
    int limit = 8,
    String? kind,
    DateTime? since,
  }) async {
    final exts = kinds[kind];
    final words = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty && exts == null && since == null) return const [];
    final found = <File>[];
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    for (final dir in _folders) {
      if (!await dir.exists()) continue;
      try {
        await for (final e in dir.list(recursive: true, followLinks: false)) {
          if (DateTime.now().isAfter(deadline) || found.length >= limit) break;
          if (e is! File) continue;
          final name = e.uri.pathSegments.last.toLowerCase();
          if (!words.every(name.contains)) continue;
          if (exts != null && !exts.contains(name.split('.').last)) continue;
          if (since != null) {
            try {
              if (e.lastModifiedSync().isBefore(since)) continue;
            } catch (_) {
              continue;
            }
          }
          found.add(e);
        }
      } catch (_) {
        // A folder Windows keeps locked: skip the rest of it.
      }
    }
    return found;
  }

  /// Only files inside the user's folders may be opened or read.
  bool allowed(String path) => _allowed(path);

  /// Opens a file in its usual program (a file Aura itself wrote).
  Future<String> openPath(String path) => _openFile(path);

  bool _allowed(String path) {
    final p = File(path).absolute.path.toLowerCase();
    return _folders.any(
      (d) => p.startsWith(
        '${d.absolute.path.toLowerCase()}${Platform.pathSeparator}',
      ),
    );
  }

  Future<String> _findText(String query, {String? kind, int? days}) async {
    final files = await findFiles(
      query,
      kind: kinds.containsKey(kind) ? kind : null,
      since: days == null
          ? null
          : DateTime.now().subtract(Duration(days: days.clamp(1, 3650))),
    );
    if (files.isEmpty) return 'nessun file trovato per "$query"';
    return files.map((f) => f.path).join('\n');
  }

  Future<String> _openFile(String path) async {
    final f = File(path.trim());
    if (!_allowed(f.path)) return 'posso aprire solo file nelle tue cartelle';
    if (!await f.exists()) return 'il file non esiste';
    return await _open(f.path)
        ? 'apro ${f.uri.pathSegments.last}'
        : 'non riesco ad aprirlo';
  }

  static const _textTypes = {
    'txt', 'md', 'csv', 'json', 'log', 'ini', 'xml', 'html', 'htm', 'rtf', //
  };

  Future<String> _readFile(String path) async {
    final f = File(path.trim());
    if (!_allowed(f.path)) return 'posso leggere solo file nelle tue cartelle';
    if (!await f.exists()) return 'il file non esiste';
    final ext = f.path.split('.').last.toLowerCase();
    if (!_textTypes.contains(ext)) {
      return 'so leggere solo file di testo (txt, md, csv...)';
    }
    final text = await f.readAsString().catchError(
      (Object _) async => latin1.decode(await f.readAsBytes()),
    );
    return text.length > 4000 ? '${text.substring(0, 4000)}…' : text;
  }

  // --- Windows -------------------------------------------------------------

  Future<String> listWindows() async {
    final out = await _ps(
      r"Get-Process | Where-Object { $_.MainWindowTitle } | "
      r"ForEach-Object { $_.ProcessName + ' | ' + $_.MainWindowTitle }",
    );
    return out.isEmpty ? 'nessuna finestra aperta' : out;
  }

  Future<String> focusWindow(String title) async {
    if (title.trim().isEmpty) return 'manca il nome della finestra';
    final out = await _ps(
      r"$q = $env:AURA_ARG.ToLower(); "
      r"$p = Get-Process | Where-Object { $_.MainWindowTitle -and "
      r"($_.MainWindowTitle.ToLower().Contains($q) -or "
      r"$_.ProcessName.ToLower().Contains($q)) } | Select-Object -First 1; "
      r"if ($p) { $s = New-Object -ComObject WScript.Shell; "
      r"[void]$s.AppActivate($p.Id); $p.MainWindowTitle } else { '' }",
      arg: title.trim(),
    );
    return out.isEmpty
        ? 'non trovo una finestra "$title"'
        : 'porto avanti $out';
  }

  // --- Media ---------------------------------------------------------------

  /// Windows virtual keys for the media actions.
  static const _mediaKeys = {
    'play_pausa': 179,
    'avanti': 176,
    'indietro': 177,
    'stop': 178,
    'muto': 173,
    'volume_su': 175,
    'volume_giu': 174,
  };

  static const _keyScript =
      r"Add-Type -Namespace Aura -Name Keys -MemberDefinition "
      r''''[DllImport("user32.dll")] public static extern void keybd_event('''
      r"byte k, byte s, uint f, System.UIntPtr e);'; "
      r"foreach ($k in $env:AURA_ARG.Split(',')) { "
      r"[Aura.Keys]::keybd_event([byte]$k, 0, 1, [UIntPtr]::Zero); "
      r"[Aura.Keys]::keybd_event([byte]$k, 0, 3, [UIntPtr]::Zero) }";

  Future<String> media(String action) async {
    final key = _mediaKeys[action];
    if (key == null) return 'azione sconosciuta: $action';
    final times = action.startsWith('volume') ? 5 : 1; // ~10% per command
    await _ps(_keyScript, arg: List.filled(times, key).join(','));
    return 'fatto';
  }

  /// Sets the master volume to [percent] (each key press is 2%).
  Future<String> setVolume(int percent) async {
    final p = percent.clamp(0, 100);
    await _ps(
      _keyScript,
      arg: [...List.filled(50, 174), ...List.filled(p ~/ 2, 175)].join(','),
    );
    return 'volume al $p%';
  }

  /// Screen brightness of a laptop's own screen (external monitors do not
  /// take it through Windows).
  Future<String> setBrightness(int percent) async {
    final p = percent.clamp(5, 100);
    final out = await _ps(
      r"try { (Get-WmiObject -Namespace root/WMI -Class "
      r"WmiMonitorBrightnessMethods -ErrorAction Stop).WmiSetBrightness(1, "
      r"[int]$env:AURA_ARG) | Out-Null; 'ok' } catch { 'no' }",
      arg: '$p',
    );
    return out.trim() == 'ok'
        ? 'luminosità al $p%'
        : 'questo schermo non si regola da Windows (monitor esterno?)';
  }

  /// Locks the PC (Win+L).
  Future<String> lockScreen() async {
    await Process.run('rundll32.exe', ['user32.dll,LockWorkStation']);
    return 'PC bloccato';
  }

  /// What is playing, from the titles of the media players' windows.
  Future<String> nowPlaying() async {
    final out = await _ps(
      r"Get-Process | Where-Object { $_.MainWindowTitle -and "
      r"($_.ProcessName -match 'spotify|vlc|music|wmplayer|foobar|aimp' -or "
      r"$_.MainWindowTitle -match 'YouTube|Spotify|SoundCloud|Deezer') } | "
      r"ForEach-Object { $_.ProcessName + ': ' + $_.MainWindowTitle }",
    );
    return out.isEmpty ? 'non sta suonando niente che io veda' : out;
  }

  // --- Dictation -----------------------------------------------------------

  /// Types [text] in the window in front, through the clipboard (accents
  /// and symbols arrive intact), then puts the old clipboard back.
  Future<String> typeText(String text) async {
    if (text.isEmpty) return 'niente da scrivere';
    await _ps(
      r"$old = Get-Clipboard -Raw; Set-Clipboard -Value $env:AURA_ARG; "
      r"Add-Type -Namespace Aura -Name Win -MemberDefinition "
      r''''[DllImport("user32.dll")] public static extern System.IntPtr '''
      r'''GetForegroundWindow(); [DllImport("user32.dll")] public static '''
      r"extern uint GetWindowThreadProcessId(System.IntPtr h, out uint p);'; "
      r"$fp = 0; [void][Aura.Win]::GetWindowThreadProcessId("
      r"[Aura.Win]::GetForegroundWindow(), [ref]$fp); "
      r"$s = New-Object -ComObject WScript.Shell; "
      // Aura's own window in front: go back to the program in use.
      r"if ($fp -eq [uint32]$env:AURA_PID) { $s.SendKeys('%{TAB}'); "
      r"Start-Sleep -Milliseconds 350 }; $s.SendKeys('^v'); "
      r"Start-Sleep -Milliseconds 300; "
      r"if ($old) { Set-Clipboard -Value $old }",
      arg: text,
    );
    return 'scritto';
  }

  /// The text selected in the program in use (copied with Ctrl+C, then
  /// the old clipboard is put back). Empty when nothing is selected.
  Future<String> selectedText() async {
    final out = await _ps(
      r"$old = Get-Clipboard -Raw; Set-Clipboard -Value ' '; "
      r"Add-Type -Namespace Aura -Name Win -MemberDefinition "
      r''''[DllImport("user32.dll")] public static extern System.IntPtr '''
      r'''GetForegroundWindow(); [DllImport("user32.dll")] public static '''
      r"extern uint GetWindowThreadProcessId(System.IntPtr h, out uint p);'; "
      r"$fp = 0; [void][Aura.Win]::GetWindowThreadProcessId("
      r"[Aura.Win]::GetForegroundWindow(), [ref]$fp); "
      r"$s = New-Object -ComObject WScript.Shell; "
      r"if ($fp -eq [uint32]$env:AURA_PID) { $s.SendKeys('%{TAB}'); "
      r"Start-Sleep -Milliseconds 350 }; $s.SendKeys('^c'); "
      r"Start-Sleep -Milliseconds 300; $t = Get-Clipboard -Raw; "
      r"if ($old) { Set-Clipboard -Value $old }; $t",
    );
    return out.trim();
  }

  // --- Screen --------------------------------------------------------------

  static const _screenScript =
      r'''Add-Type -Namespace Aura -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'; '''
      r"[void][Aura.Dpi]::SetProcessDPIAware(); "
      r"Add-Type -AssemblyName System.Windows.Forms, System.Drawing; "
      r"$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; "
      r"$bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height; "
      r"$g = [System.Drawing.Graphics]::FromImage($bmp); "
      r"$g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size); "
      r"$w = [math]::Min(1280, $b.Width); "
      r"$h = [int]($b.Height * $w / $b.Width); "
      r"$small = New-Object System.Drawing.Bitmap $bmp, $w, $h; "
      r"$small.Save($env:AURA_ARG, [System.Drawing.Imaging.ImageFormat]::Jpeg); "
      r"$w.ToString() + 'x' + $h";

  static const _screenFullScript =
      r'''Add-Type -Namespace Aura -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'; '''
      r"[void][Aura.Dpi]::SetProcessDPIAware(); "
      r"Add-Type -AssemblyName System.Windows.Forms, System.Drawing; "
      r"$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; "
      r"$bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height; "
      r"$g = [System.Drawing.Graphics]::FromImage($bmp); "
      r"$g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size); "
      r"$bmp.Save($env:AURA_ARG, [System.Drawing.Imaging.ImageFormat]::Png); "
      r"$b.Width.ToString() + 'x' + $b.Height";

  /// A picture of the main screen: at most 1280 pixels wide as JPEG, or
  /// [full] size as PNG (to read its text).
  Future<List<int>> screenshot({bool full = false}) async {
    final file = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}aura_schermo.${full ? 'png' : 'jpg'}',
    );
    await _ps(full ? _screenFullScript : _screenScript, arg: file.path);
    final bytes = await file.readAsBytes();
    await file.delete().catchError((Object _) => file);
    return bytes;
  }

  // --- State of the PC -----------------------------------------------------

  static const _statusScript =
      r"$b = Get-CimInstance Win32_Battery | Select-Object -First 1; "
      r"if ($b) { 'batteria ' + $b.EstimatedChargeRemaining + '% ' + "
      r"$(if ($b.BatteryStatus -eq 2) {'in carica'} else {'a batteria'}) }; "
      r"Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | "
      r"ForEach-Object { 'disco ' + $_.DeviceID + ' libero ' + "
      r"[math]::Round($_.FreeSpace/1GB) + ' GB su ' + "
      r"[math]::Round($_.Size/1GB) + ' GB' }; "
      r"$os = Get-CimInstance Win32_OperatingSystem; "
      r"'memoria libera ' + [math]::Round($os.FreePhysicalMemory/1MB,1) + "
      r"' GB su ' + [math]::Round($os.TotalVisibleMemorySize/1MB,1) + ' GB'; "
      // Suspended Store apps (Settings, vendor panels) report "not
      // responding" while they only sleep: a program counts as frozen
      // when some of its threads are awake and its window still hangs.
      r"Get-Process | Where-Object { $_.MainWindowTitle -and -not "
      r"$_.Responding -and ($_.Threads | Where-Object { "
      r"$_.WaitReason -ne 'Suspended' }) } | "
      r"ForEach-Object { 'bloccato: ' + $_.ProcessName }";

  Future<PcStatus> status() async => PcStatus.parse(await _ps(_statusScript));

  // --- Web -----------------------------------------------------------------

  static const _agent = {'User-Agent': 'AuraOS/0.8 (assistente vocale)'};

  /// The opening paragraphs of the Italian Wikipedia pages that best match
  /// [query]: free, no key, and the text stays short for a spoken answer.
  Future<String> searchWeb(String query) async {
    if (query.trim().isEmpty) return 'manca cosa cercare';
    final search = await _http.get(
      Uri.https('it.wikipedia.org', '/w/api.php', {
        'action': 'query',
        'list': 'search',
        'srsearch': query,
        'srlimit': '3',
        'format': 'json',
      }),
      headers: _agent,
    );
    final hits = ((jsonDecode(search.body) as Map)['query']?['search'] as List?)
        ?.map((h) => '${(h as Map)['title']}')
        .toList();
    if (hits == null || hits.isEmpty) return 'nessun risultato per "$query"';
    final pages = await _http.get(
      Uri.https('it.wikipedia.org', '/w/api.php', {
        'action': 'query',
        'prop': 'extracts',
        'exintro': '1',
        'explaintext': '1',
        'exchars': '1200',
        'titles': hits.join('|'),
        'format': 'json',
      }),
      headers: _agent,
    );
    final found = ((jsonDecode(pages.body) as Map)['query']?['pages'] as Map?)
        ?.values
        .map((p) => '${(p as Map)['title']}: ${p['extract'] ?? ''}')
        .join('\n\n');
    return found == null || found.isEmpty ? 'nessun risultato' : found;
  }

  /// The latest headlines (Google News, Italian edition) on [topic], or
  /// the main ones when it is empty: real news, never made up.
  Future<String> news(String topic) async {
    final t = topic.trim();
    final general =
        t.isEmpty ||
        RegExp(
          r'^(generali|principali|oggi|ultime|tutte|del giorno|italia)$',
          caseSensitive: false,
        ).hasMatch(t);
    final uri = general
        ? Uri.https('news.google.com', '/rss', _newsEdition)
        : Uri.https('news.google.com', '/rss/search', {
            'q': '${newsTopic(t)} when:3d',
            ..._newsEdition,
          });
    final res = await _http
        .get(uri, headers: _agent)
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return 'notizie non raggiungibili ora';
    final items = parseNews(utf8.decode(res.bodyBytes));
    if (items.isEmpty) return 'nessuna notizia recente su "$t"';
    return 'Ultime notizie${general ? '' : ' su $t'} '
        '(titolo, fonte, quando):\n${items.join('\n')}';
  }

  static const _newsEdition = {'hl': 'it', 'gl': 'IT', 'ceid': 'IT:it'};

  /// Short English words people use for topics, as Italian searches.
  static String newsTopic(String t) => switch (t.toLowerCase()) {
    'tech' || 'technology' || 'tecnologiche' || 'tecnologico' => 'tecnologia',
    'ai' || 'ia' => 'intelligenza artificiale',
    'sportive' => 'sport',
    'economiche' || 'finanza' => 'economia',
    _ => t,
  };

  /// The latest news on [topic] (main ones when empty) with their links,
  /// for the news panel.
  Future<List<NewsItem>> newsItems(String topic, {int max = 20}) async {
    final t = topic.trim();
    final uri = t.isEmpty
        ? Uri.https('news.google.com', '/rss', _newsEdition)
        : Uri.https('news.google.com', '/rss/search', {
            'q': '${newsTopic(t)} when:3d',
            ..._newsEdition,
          });
    final res = await _http
        .get(uri, headers: _agent)
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) throw StateError('notizie non raggiungibili');
    return parseNewsItems(utf8.decode(res.bodyBytes), max: max);
  }

  static List<NewsItem> parseNewsItems(String xml, {int max = 20}) {
    String clean(String s) => s
        .replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .trim();
    final out = <NewsItem>[];
    for (final m in RegExp(r'<item>([\s\S]*?)</item>').allMatches(xml)) {
      final item = m[1]!;
      String? tag(String name) =>
          RegExp('<$name[^>]*>([\\s\\S]*?)</$name>').firstMatch(item)?[1];
      var title = clean(tag('title') ?? '');
      final source = clean(tag('source') ?? '');
      if (title.isEmpty) continue;
      if (source.isNotEmpty && title.endsWith(' - $source')) {
        title = title.substring(0, title.length - source.length - 3);
      }
      DateTime? at;
      try {
        at = HttpDate.parse((tag('pubDate') ?? '').trim()).toLocal();
      } catch (_) {}
      out.add(NewsItem(title, source, clean(tag('link') ?? ''), at));
      if (out.length >= max) break;
    }
    return out;
  }

  /// RSS items as "- title (source, when)" lines.
  static List<String> parseNews(String xml, {int max = 6}) {
    String clean(String s) => s
        .replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .trim();
    final out = <String>[];
    for (final m in RegExp(r'<item>([\s\S]*?)</item>').allMatches(xml)) {
      final item = m[1]!;
      String? tag(String name) =>
          RegExp('<$name[^>]*>([\\s\\S]*?)</$name>').firstMatch(item)?[1];
      var title = clean(tag('title') ?? '');
      final source = clean(tag('source') ?? '');
      if (title.isEmpty) continue;
      if (source.isNotEmpty && title.endsWith(' - $source')) {
        title = title.substring(0, title.length - source.length - 3);
      }
      final when = newsAge(tag('pubDate'), DateTime.now());
      final meta = [if (source.isNotEmpty) source, ?when].join(', ');
      out.add(meta.isEmpty ? '- $title' : '- $title ($meta)');
      if (out.length >= max) break;
    }
    return out;
  }

  /// "3 ore fa", or the day for older news.
  static String? newsAge(String? rfc, DateTime now) {
    if (rfc == null) return null;
    try {
      final d = HttpDate.parse(rfc.trim()).toLocal();
      final ago = now.difference(d);
      if (ago.inHours < 1) return 'meno di un\'ora fa';
      if (ago.inHours < 24) return '${ago.inHours} ore fa';
      return 'il ${d.day}/${d.month}';
    } catch (_) {
      return null;
    }
  }

  /// The readable text of a web page, for a summary.
  Future<String> readPage(String raw) async {
    var url = raw.trim();
    if (!url.contains('://')) url = 'https://$url';
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
      return 'indirizzo non valido';
    }
    final res = await _http
        .get(uri, headers: _agent)
        .timeout(const Duration(seconds: 15));
    final text = htmlToText(res.body);
    return text.length > 4000 ? '${text.substring(0, 4000)}…' : text;
  }

  static String htmlToText(String html) => html
      .replaceAll(
        RegExp(
          r'<(script|style|nav|footer|header|noscript)[^>]*>.*?</\1>',
          caseSensitive: false,
          dotAll: true,
        ),
        ' ',
      )
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  // --- Tools for the model -------------------------------------------------

  static Map<String, Object?> _schema(Map<String, String> props) => {
    'type': 'object',
    'properties': {
      for (final MapEntry(:key, :value) in props.entries)
        key: {'type': 'string', 'description': value},
    },
    'required': props.keys.toList(),
  };

  Future<String> _safe(Future<String> Function() f) async {
    try {
      return await f();
    } catch (e) {
      return 'non ci riesco: ${'$e'.split('\n').first}';
    }
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'cerca_file',
      description:
          'Cerca file per nome nelle cartelle dell\'utente (Desktop, '
          'Documenti, Download, Immagini, Musica, Video, OneDrive). '
          'Restituisce i percorsi.',
      inputSchema: {
        'type': 'object',
        'properties': {
          'nome': {
            'type': 'string',
            'description': 'parole del nome del file (anche vuoto)',
          },
          'tipo': {'type': 'string', 'enum': kinds.keys.toList()},
          'giorni': {
            'type': 'integer',
            'description': 'modificato negli ultimi N giorni (ieri = 2)',
          },
        },
      },
      run: (i) => _safe(
        () => _findText(
          '${i['nome'] ?? ''}',
          kind: i['tipo'] as String?,
          days: (i['giorni'] as num?)?.toInt(),
        ),
      ),
    ),
    FunctionTool(
      name: 'apri_file',
      description: 'Apre un file con il suo programma. Percorso completo.',
      inputSchema: _schema({'percorso': 'percorso completo del file'}),
      run: (i) => _safe(() => _openFile('${i['percorso'] ?? ''}')),
    ),
    FunctionTool(
      name: 'leggi_file',
      description:
          'Legge il testo di un file (txt, md, csv...) per riassumerlo '
          'o rispondere su di esso.',
      inputSchema: _schema({'percorso': 'percorso completo del file'}),
      run: (i) => _safe(() => _readFile('${i['percorso'] ?? ''}')),
    ),
    FunctionTool(
      name: 'elenca_finestre',
      description: 'Elenca le finestre aperte sul computer.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) => _safe(listWindows),
    ),
    FunctionTool(
      name: 'mostra_finestra',
      description: 'Porta in primo piano una finestra aperta, dal nome.',
      inputSchema: _schema({'nome': 'titolo o programma della finestra'}),
      run: (i) => _safe(() => focusWindow('${i['nome'] ?? ''}')),
    ),
    FunctionTool(
      name: 'media',
      description:
          'Controlla musica e video in riproduzione e il volume del PC.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'azione': {
            'type': 'string',
            'enum': [
              'play_pausa',
              'avanti',
              'indietro',
              'stop',
              'muto',
              'volume_su',
              'volume_giu',
            ],
          },
        },
        'required': ['azione'],
      },
      run: (i) => _safe(() => media('${i['azione'] ?? ''}')),
    ),
    FunctionTool(
      name: 'imposta_volume',
      description: 'Imposta il volume del PC a una percentuale (0-100).',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'percentuale': {'type': 'integer'},
        },
        'required': ['percentuale'],
      },
      run: (i) =>
          _safe(() => setVolume(int.tryParse('${i['percentuale']}') ?? 50)),
    ),
    FunctionTool(
      name: 'luminosita',
      description: 'Imposta la luminosità dello schermo del portatile (5-100).',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'percentuale': {'type': 'integer'},
        },
        'required': ['percentuale'],
      },
      run: (i) =>
          _safe(() => setBrightness(int.tryParse('${i['percentuale']}') ?? 60)),
    ),
    FunctionTool(
      name: 'blocca_pc',
      description: 'Blocca il computer (schermata di blocco, come Win+L).',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) => _safe(lockScreen),
    ),
    FunctionTool(
      name: 'cosa_suona',
      description: 'Dice cosa sta suonando ora sul PC (brano, video).',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) => _safe(nowPlaying),
    ),
    FunctionTool(
      name: 'scrivi_testo',
      description:
          'Dettatura: scrive il testo dettato dall\'utente nel programma '
          'che stava usando (documento, email, chat), come se lo digitasse.',
      inputSchema: _schema({'testo': 'il testo esatto da scrivere'}),
      run: (i) => _safe(() => typeText('${i['testo'] ?? ''}')),
    ),
    FunctionTool(
      name: 'guarda_schermo',
      description:
          'Guarda cosa c\'è ora sullo schermo del computer (una schermata) '
          'per descriverlo, leggere un testo o un errore, aiutare con '
          'quello che l\'utente sta facendo.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) => _safe(
        () async => '$toolImagePrefix${base64.encode(await screenshot())}',
      ),
    ),
    FunctionTool(
      name: 'leggi_schermo',
      description:
          "Legge il testo che c'è ora sullo schermo (riconoscimento del "
          "testo, senza internet): \"cosa c'è scritto qui?\", un errore, un "
          'codice, un indirizzo. Aura stessa non compare nella lettura.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) => _safe(() async {
        final t = await readScreen(screenshot);
        if (t == null) return 'lettura dello schermo non disponibile';
        if (t.text.isEmpty) return 'non vedo testo sullo schermo';
        final s = t.text.length > 4000
            ? '${t.text.substring(0, 4000)}…'
            : t.text;
        return 'testo sullo schermo:\n$s';
      }),
    ),
    FunctionTool(
      name: 'stato_pc',
      description:
          'Stato del computer: batteria, spazio sui dischi, memoria, '
          'programmi bloccati.',
      inputSchema: const {'type': 'object', 'properties': {}},
      run: (_) => _safe(() async => (await status()).text),
    ),
    FunctionTool(
      name: 'cerca_web',
      description:
          'Cerca informazioni su un argomento (enciclopedia). Usalo per '
          'fatti, persone, luoghi, definizioni; poi riassumi a voce.',
      inputSchema: _schema({'domanda': 'cosa cercare'}),
      run: (i) => _safe(() => searchWeb('${i['domanda'] ?? ''}')),
    ),
    FunctionTool(
      name: 'notizie',
      description:
          'Le ultime notizie vere di oggi, da Google News. Usalo sempre per '
          'news, notizie, novità o attualità, poi riassumi i titoli a voce '
          'citando la fonte. Mai inventare notizie.',
      inputSchema: {
        'type': 'object',
        'properties': {
          'argomento': {
            'type': 'string',
            'description':
                'di cosa (es. tecnologia, sport, Milano); "principali" '
                'per le notizie del giorno',
          },
        },
        'required': ['argomento'],
      },
      run: (i) => _safe(() => news('${i['argomento'] ?? ''}')),
    ),
    FunctionTool(
      name: 'leggi_pagina',
      description: 'Legge il testo di una pagina web per riassumerla.',
      inputSchema: _schema({'indirizzo': 'URL della pagina'}),
      run: (i) => _safe(() => readPage('${i['indirizzo'] ?? ''}')),
    ),
  ];
}

/// The state of the PC, from [PcTools.status].
class PcStatus {
  const PcStatus({
    required this.text,
    this.battery,
    this.charging = false,
    this.lowDisks = const [],
    this.frozen = const [],
  });

  final String text;
  final int? battery;
  final bool charging;

  /// Drives with less than 5% (or 5 GB) free.
  final List<String> lowDisks;

  /// Programs whose window stopped responding.
  final List<String> frozen;

  static PcStatus parse(String out) {
    int? battery;
    var charging = false;
    final low = <String>[];
    final frozen = <String>[];
    for (final line in out.split(RegExp(r'\r?\n'))) {
      final b = RegExp(r'batteria (\d+)% (.+)').firstMatch(line);
      if (b != null) {
        battery = int.parse(b[1]!);
        charging = b[2]!.contains('carica');
      }
      final d = RegExp(
        r'disco (\S+) libero (\d+) GB su (\d+) GB',
      ).firstMatch(line);
      if (d != null) {
        final free = int.parse(d[2]!), size = int.parse(d[3]!);
        if (size > 0 && (free < 5 || free / size < 0.05)) low.add(d[1]!);
      }
      final f = RegExp(r'bloccato: (.+)').firstMatch(line);
      if (f != null) frozen.add(f[1]!.trim());
    }
    return PcStatus(
      text: out.isEmpty ? 'nessun dato' : out,
      battery: battery,
      charging: charging,
      lowDisks: low,
      frozen: frozen,
    );
  }
}

/// One headline with where to read it.
class NewsItem {
  const NewsItem(this.title, this.source, this.link, this.at);
  final String title, source, link;
  final DateTime? at;
}
