import 'dart:async';

import 'package:flutter/foundation.dart';

import '../adapters/connections.dart';
import '../adapters/ics_calendar.dart';
import '../adapters/imap_mail.dart';
import '../adapters/local_llm.dart';
import '../adapters/pc_tools.dart';
import '../adapters/sys_load_stub.dart'
    if (dart.library.ffi) '../adapters/sys_load.dart';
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
  List<CalendarEvent> agenda = const [];
  List<MailHeader> unread = const [];
  SysSample? sys;
  String? playing;

  /// Lines of "Mentre riposavo" (label, value), from the self-improvement.
  List<(String, String)> rested = const [];

  final _timers = <Timer>[];
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    _every(const Duration(seconds: 3), _sys);
    if (weather != null) _every(const Duration(minutes: 30), _weather);
    if (calendar != null) _every(const Duration(minutes: 10), _agenda);
    if (mail != null) _every(const Duration(minutes: 5), _mail);
    if (pc != null) _every(const Duration(seconds: 45), _playing);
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

  Future<void> _sys() async {
    sys = SysLoad.instance.sample();
    notifyListeners();
  }

  Future<void> _weather() async {
    final c = await Connections.read(Weather.name);
    if (c == null) return;
    town = c['citta'];
    weatherText = await weather!.forecast();
    notifyListeners();
  }

  Future<void> _agenda() async {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    agenda = await calendar!.events(day, day.add(const Duration(days: 1)));
    notifyListeners();
  }

  Future<void> _mail() async {
    final c = await Connections.read(ImapMail.name);
    if (c == null) return;
    unread = await mail!.unread(days: 2, limit: 4);
    notifyListeners();
  }

  Future<void> _playing() async {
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
    super.dispose();
  }
}
