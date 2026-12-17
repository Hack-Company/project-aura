import 'dart:async';

import 'package:aura_core/aura_core.dart'
    show
        ClipboardHistory,
        Diary,
        DocIndex,
        LifeKit,
        Pomodoro,
        QuickNotes,
        Reminders;
import 'package:flutter/foundation.dart';

import '../adapters/connections.dart';
import '../adapters/dictation_key.dart';
import '../adapters/live_subtitles.dart';
import '../adapters/routines.dart';
import '../features/auto_backup.dart';
import '../features/wellbeing.dart';
import '../adapters/ics_calendar.dart';
import '../adapters/imap_mail.dart';
import '../adapters/local_llm.dart';
import '../adapters/media_bridge.dart';
import '../adapters/pc_tools.dart';
import '../adapters/spotify.dart';
import '../adapters/gpu_load_stub.dart'
    if (dart.library.ffi) '../adapters/gpu_load.dart';
import '../adapters/sys_load_stub.dart'
    if (dart.library.ffi) '../adapters/sys_load.dart';
import '../adapters/thermal.dart';
import '../adapters/weather.dart';

/// Live data for the home panels: weather, today's agenda, unread mail,
/// how busy the PC is, what is playing, and what Aura did while resting.
///
/// Each source refreshes on its own slow clock and only once configured,
/// so the panels cost next to nothing.
class Dashboard extends ChangeNotifier {
  Dashboard({this.calendar, this.mail, this.weather, this.pc});

  final IcsCalendar? calendar;
  final ImapMail? mail;
  final Weather? weather;
  final PcTools? pc;

  String? weatherText, town;

  /// Why the weather is missing though the town is known (no network...).
  String? weatherError;
  int _weatherFails = 0;
  List<CalendarEvent> agenda = const [];

  /// The shopping list (shared with the phone), when Aura keeps one.
  List<String> shopping = const [];
  Future<List<String>> Function()? readShopping;

  /// Where lists and alarms are written, for the panels that open on a
  /// tap (set by the app).
  LifeKit? life;

  /// Quick notes, for their panel (set by the app).
  QuickNotes? notes;

  /// Focus sessions: the Pomodoro, and the PC's own focus mode (set by
  /// the app on the PC).
  Pomodoro? pomodoro;

  /// What the user copied (PC), for its panel.
  ClipboardHistory? clipboard;

  /// Hold a key to dictate in any program (Windows).
  DictationService? dictation;

  /// News topics the user follows, and saving them (PC).
  Future<List<String>> Function()? interests;
  Future<void> Function(List<String> topics)? setInterests;

  /// Eyes, water, posture and screen time (PC).
  Wellbeing? wellbeing;

  /// Automatic encrypted backup of the memory.
  AutoBackup? backup;

  /// Named lists of actions run with one sentence (PC).
  Routines? routines;

  /// Live subtitles of what the PC plays (Windows).
  LiveSubtitles? subtitles;

  /// The index of the user's documents (PC), searched by content.
  DocIndex? Function()? docIndex;

  /// The diary, and a way to ask Aura as if typed (set by the app).
  Diary? diary;
  Future<void> Function(String text)? ask;
  Future<String> Function(int minutes)? setFocus;
  DateTime? Function()? focusUntil;
  Reminders? reminders;

  /// The first event after today, shown when today is free.
  CalendarEvent? nextEvent;
  List<MailHeader> unread = const [];
  SysSample? sys;

  /// Alarms, timers and reminders still to come (set by the app).
  Future<List<({String key, DateTime at, String text, bool timer})>> Function()?
  pendingReminders;
  List<({String key, DateTime at, String text, bool timer})> alarms = const [];

  /// Graphics cards, dedicated first (PC only).
  List<GpuReading> gpus = const [];
  String? playing;

  /// Every player on the PC through Windows (set on Windows), the player in
  /// front, and the user's Spotify for the player panel.
  MediaBridge? media;
  MediaSession? session;
  Spotify? spotify;

  /// Heat of the PC (zones, fans), read every 5 minutes on the PC.
  ThermalReading? thermal;
  DateTime _heatSaid = DateTime(2000);

  /// Too hot: Aura says so, at most every 30 minutes.
  Future<void> _heat() async {
    thermal = await ThermalReading.read();
    final t = thermal;
    final gpuHot = gpus.where((g) => (g.tempC ?? 0) >= 87).firstOrNull;
    final cpuHot = t != null && ((t.hottest ?? 0) >= 98 || t.throttling);
    if (!cpuHot && gpuHot == null) return;
    final now = DateTime.now();
    if (now.difference(_heatSaid).inMinutes < 30) return;
    _heatSaid = now;
    final what = gpuHot != null
        ? 'la scheda video è a ${gpuHot.tempC} gradi'
        : t!.throttling
        ? 'il processore scalda e Windows lo sta rallentando'
        : 'il processore è a ${t.hottest!.round()} gradi';
    await reminders?.add(
      now,
      "Occhio: $what. Libera le prese d'aria o chiudi qualcosa di pesante.",
    );
  }

  /// Lines of "Mentre riposavo" (label, value), from the self-improvement.
  List<(String, String)> rested = const [];

  final _timers = <Timer>[];
  StreamSubscription<void>? _townSub;
  Timer? _weatherRetry;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    _every(const Duration(seconds: 3), _sys);
    _every(const Duration(seconds: 10), _alarms);
    _every(const Duration(seconds: 10), _shopping);
    if (weather != null) {
      _every(const Duration(minutes: 30), _weather);
      _townSub = Weather.townChanged.stream.listen((_) => _safe(_weather));
    }
    if (calendar != null) _every(const Duration(minutes: 10), _agenda);
    if (mail != null) _every(const Duration(minutes: 5), _mail);
    if (pc != null) _every(const Duration(seconds: 5), _playing);
    if (pc != null) _every(const Duration(minutes: 5), _heat);
  }

  /// Right click › Aggiorna: reads that panel's data again now.
  Future<void> refresh(String id) async {
    final f = switch (id) {
      'meteo' when weather != null => _weather,
      'oggi' when calendar != null => _agenda,
      'email' when mail != null => _mail,
      'musica' when pc != null => _playing,
      'sveglie' => _alarms,
      'spesa' => _shopping,
      'computer' => _sys,
      _ => null,
    };
    if (f != null) await _safe(f);
    notifyListeners();
  }

  void _every(Duration d, Future<void> Function() f) {
    unawaited(_safe(f));
    _timers.add(Timer.periodic(d, (_) => _safe(f)));
  }

  Future<void> _safe(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      debugPrint('Pannello: $e');
    }
  }

  Future<void> _alarms() async {
    final f = pendingReminders;
    if (f == null) return;
    alarms = await f();
    notifyListeners();
  }

  Future<void> _sys() async {
    sys = SysLoad.instance.sample();
    if (pc != null) gpus = GpuLoad.instance.sample();
    notifyListeners();
  }

  Future<void> _weather() async {
    final c = await Connections.read(Weather.name);
    if (c == null) return;
    town = c['citta'];
    _weatherRetry?.cancel();
    String text;
    try {
      text = await weather!.forecast().timeout(const Duration(seconds: 20));
    } catch (e) {
      debugPrint('Meteo: $e');
      text = 'meteo non disponibile ora ($e)';
    }
    if (text.startsWith('meteo non disponibile') ||
        text.contains('previsioni non disponibili')) {
      // Keep the last good forecast and try again soon, sooner at first
      // (the PC often starts before its connection is up). Technical
      // details go to the log only.
      debugPrint('Meteo: $text');
      final offline = RegExp(
        r'host lookup|Host sconosciuto|SocketException|Connection',
        caseSensitive: false,
      ).hasMatch(text);
      weatherError = offline
          ? 'Niente connessione al servizio meteo, riprovo tra poco.'
          : 'Meteo non disponibile ora, riprovo tra poco.';
      final wait = const [30, 60, 120, 300][_weatherFails.clamp(0, 3)];
      _weatherFails++;
      _weatherRetry = Timer(Duration(seconds: wait), () => _safe(_weather));
    } else {
      weatherText = text;
      weatherError = null;
      _weatherFails = 0;
    }
    notifyListeners();
  }

  /// Sets the user's town from the widget; null when done, else the reason.
  Future<String?> setTown(String name) async {
    final out = await (weather ?? Weather()).setTown(name);
    if (out.startsWith('Non trovo')) return out;
    if (weather != null) await _safe(_weather);
    return null;
  }

  /// Why the agenda is not shown: null when fine, else a friendly reason.
  String? agendaError;
  bool calendarLinked = true;
  int _agendaFails = 0;
  Timer? _agendaRetry;

  Future<void> _agenda() async {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    _agendaRetry?.cancel();
    try {
      agenda = await calendar!.events(day, day.add(const Duration(days: 1)));
      calendarLinked = true;
      agendaError = null;
      _agendaFails = 0;
    } catch (e) {
      debugPrint('Calendario: $e');
      calendarLinked = !'$e'.contains('non collegato');
      if (calendarLinked) {
        // Usually the connection is not up yet: try again soon.
        agendaError = 'Calendario non raggiungibile ora, riprovo tra poco.';
        final wait = const [30, 60, 120, 300][_agendaFails.clamp(0, 3)];
        _agendaFails++;
        _agendaRetry = Timer(Duration(seconds: wait), () => _safe(_agenda));
      }
      notifyListeners();
      return;
    }
    nextEvent = null;
    if (agenda.isEmpty) {
      // A free day still shows what comes next.
      final later = await calendar!.events(
        day.add(const Duration(days: 1)),
        day.add(const Duration(days: 60)),
      );
      if (later.isNotEmpty) {
        nextEvent = later.reduce((a, b) => a.start.isBefore(b.start) ? a : b);
      }
    }
    notifyListeners();
  }

  Future<void> _shopping() async {
    final read = readShopping;
    if (read == null) return;
    final now = await read();
    if (now.join('|') == shopping.join('|')) return;
    shopping = now;
    notifyListeners();
  }

  Future<void> _mail() async {
    final c = await Connections.read(ImapMail.name);
    if (c == null) return;
    unread = await mail!.unread(days: 2, limit: 4);
    notifyListeners();
  }

  int _slow = 0;

  Future<void> _playing() async {
    // Windows media sessions: title, artist and player, every few seconds
    // at no cost. The window titles are the fallback.
    if (media case final m?) {
      final all = await m.sessions();
      final s = all.firstOrNull;
      if (s != null || MediaBridge.supported) {
        final text = s == null
            ? null
            : [s.title, if (s.artist.isNotEmpty) s.artist].join(' · ');
        if (text == playing && s?.status == session?.status) return;
        session = s;
        playing = text;
        notifyListeners();
        return;
      }
    }
    if (_slow++ % 9 != 0) return;
    final out = await pc!.nowPlaying();
    final next = out.startsWith('non sta suonando') ? null : out;
    if (next == playing) return;
    playing = next;
    notifyListeners();
  }

  void setRested(List<(String, String)> lines) {
    rested = lines;
    notifyListeners();
  }

  String get brainLine => LocalLlmClient.status;

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _weatherRetry?.cancel();
    _agendaRetry?.cancel();
    _townSub?.cancel();
    super.dispose();
  }
}
