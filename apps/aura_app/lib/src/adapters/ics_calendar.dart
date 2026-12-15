/// The user's calendar on the PC, from its private iCal address (Google
/// Calendar, Outlook.com, iCloud all offer one): today's agenda, alerts
/// before each event, and new events prepared in the user's calendar.
library;

import 'dart:async';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:http/http.dart' as http;

import 'connections.dart';

class CalendarEvent {
  const CalendarEvent(
    this.title,
    this.start,
    this.end, {
    this.allDay = false,
    this.location,
  });
  final String title;

  /// Where it is ("Via Roma 1, Rimini"), when the calendar says.
  final String? location;
  final DateTime start;
  final DateTime end;
  final bool allDay;

  String get spoken {
    if (allDay) return '$title (tutto il giorno)';
    String hm(DateTime t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return '${hm(start)} $title';
  }
}

class IcsCalendar implements ContextSource {
  IcsCalendar({
    http.Client? client,
    Future<bool> Function(String target)? open,
    this.alertBefore = const Duration(minutes: 15),
    this.travel,
    this.weatherNote,
    this.about,
  }) : _http = client ?? http.Client(),
       _open = open ?? _openWithShell;

  /// Minutes to get to a place from home, or null when unknown (set by
  /// the app: OpenStreetMap). The alert then comes that much earlier.
  final Future<int?> Function(String place)? travel;

  /// A short weather warning when it matters ("piove: prendi l'ombrello"),
  /// else null. Set by the app.
  final Future<String?> Function()? weatherNote;

  /// What Aura remembers about the people or topic of an event, for a
  /// quick preparation; null when nothing. Set by the app.
  final Future<String?> Function(String title)? about;

  static Future<String?> _safeNote(Future<String?> Function()? f) async {
    if (f == null) return null;
    try {
      return await f().timeout(const Duration(seconds: 15));
    } catch (_) {
      return null;
    }
  }

  final _travelCache = <String, int?>{};

  final http.Client _http;
  final Future<bool> Function(String target) _open;
  final Duration alertBefore;

  static const name = 'calendario';

  static Future<bool> _openWithShell(String target) async {
    try {
      await Process.start(Platform.isWindows ? 'rundll32.exe' : 'xdg-open', [
        if (Platform.isWindows) 'url.dll,FileProtocolHandler',
        target,
      ], mode: ProcessStartMode.detached);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Uri?> _url() async {
    final raw = (await Connections.read(name))?['url']?.trim() ?? '';
    if (raw.isEmpty) return null;
    return Uri.tryParse(raw.replaceFirst(RegExp('^webcal://'), 'https://'));
  }

  List<CalendarEvent>? _cache;
  DateTime? _cachedAt;

  /// Events overlapping [from]..[to], from a copy at most 10 minutes old.
  Future<List<CalendarEvent>> events(DateTime from, DateTime to) async {
    final url = await _url();
    if (url == null) {
      throw StateError(
        'calendario non collegato (Impostazioni › Collegamenti)',
      );
    }
    final fresh =
        _cachedAt != null &&
        DateTime.now().difference(_cachedAt!) < const Duration(minutes: 10);
    if (!fresh) {
      try {
        final r = await _http.get(url).timeout(const Duration(seconds: 20));
        if (r.statusCode != 200) {
          throw StateError('calendario: errore ${r.statusCode}');
        }
        _cache = parse(
          r.body,
          until: DateTime.now().add(const Duration(days: 60)),
        );
        _cachedAt = DateTime.now();
      } catch (_) {
        // Offline for a moment: an older copy beats an empty agenda.
        if (_cache == null) rethrow;
      }
    }
    return [
      for (final e in _cache!)
        if (e.start.isBefore(to) && e.end.isAfter(from)) e,
    ]..sort((a, b) => a.start.compareTo(b.start));
  }

  /// Parses an iCalendar file; repeating events are expanded up to [until].
  static List<CalendarEvent> parse(String ics, {required DateTime until}) {
    final lines = ics
        .replaceAll(RegExp(r'\r?\n[ \t]'), '')
        .split(RegExp(r'\r?\n'));
    final out = <CalendarEvent>[];
    Map<String, String>? ev;
    final exdates = <DateTime>[];
    for (final line in lines) {
      if (line == 'BEGIN:VEVENT') {
        ev = {};
        exdates.clear();
        continue;
      }
      if (line == 'END:VEVENT' && ev != null) {
        out.addAll(_expand(ev, exdates, until));
        ev = null;
        continue;
      }
      if (ev == null) continue;
      final i = line.indexOf(':');
      if (i < 0) continue;
      final key = line.substring(0, i);
      final name = key.split(';').first;
      if (name == 'EXDATE') {
        for (final v in line.substring(i + 1).split(',')) {
          final d = _time(key, v);
          if (d != null) exdates.add(d);
        }
      } else {
        ev['$name#key'] = key;
        ev[name] = line.substring(i + 1);
      }
    }
    return out;
  }

  static DateTime? _time(String key, String v) {
    final m = RegExp(
      r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z)?)?',
    ).firstMatch(v);
    if (m == null) return null;
    final p = [for (var i = 1; i <= 6; i++) int.tryParse(m[i] ?? '') ?? 0];
    if (m[7] == 'Z') {
      return DateTime.utc(p[0], p[1], p[2], p[3], p[4], p[5]).toLocal();
    }
    // TZID times are read as local: Aura's users are in one time zone.
    return DateTime(p[0], p[1], p[2], p[3], p[4], p[5]);
  }

  static String _unescape(String s) => s
      .replaceAll(r'\n', ' ')
      .replaceAll(r'\N', ' ')
      .replaceAll(r'\,', ',')
      .replaceAll(r'\;', ';')
      .replaceAll(r'\\', r'\');

  static Iterable<CalendarEvent> _expand(
    Map<String, String> ev,
    List<DateTime> exdates,
    DateTime until,
  ) sync* {
    final start = _time(ev['DTSTART#key'] ?? '', ev['DTSTART'] ?? '');
    if (start == null || ev['STATUS'] == 'CANCELLED') return;
    final allDay = !(ev['DTSTART'] ?? '').contains('T');
    final end =
        _time(ev['DTEND#key'] ?? '', ev['DTEND'] ?? '') ??
        start.add(allDay ? const Duration(days: 1) : const Duration(hours: 1));
    final length = end.difference(start);
    final title = _unescape(ev['SUMMARY'] ?? 'Impegno');
    final place = _unescape(ev['LOCATION'] ?? '').trim();
    final location = place.isEmpty ? null : place;
    final rule = ev['RRULE'];
    if (rule == null) {
      yield CalendarEvent(
        title,
        start,
        end,
        allDay: allDay,
        location: location,
      );
      return;
    }
    final r = {
      for (final part in rule.split(';'))
        if (part.contains('=')) part.split('=')[0]: part.split('=')[1],
    };
    final interval = int.tryParse(r['INTERVAL'] ?? '') ?? 1;
    final count = int.tryParse(r['COUNT'] ?? '');
    final last = r['UNTIL'] == null ? null : _time('', r['UNTIL']!);
    const days = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
    final byDay = r['BYDAY']
        ?.split(',')
        .map((d) => days.indexOf(d.replaceAll(RegExp(r'^[+-]?\d+'), '')) + 1)
        .where((d) => d > 0)
        .toSet();
    var n = 0;
    var t = start;
    for (var step = 0; step < 2000; step++) {
      if (t.isAfter(until) || (last != null && t.isAfter(last))) return;
      final candidates =
          r['FREQ'] == 'WEEKLY' && byDay != null && byDay.isNotEmpty
          ? [
              for (var d = 0; d < 7; d++)
                if (byDay.contains(t.add(Duration(days: d)).weekday))
                  DateTime(t.year, t.month, t.day + d, t.hour, t.minute),
            ]
          : [t];
      for (final c in candidates) {
        if (c.isBefore(start)) continue;
        if (last != null && c.isAfter(last)) return;
        if (count != null && n >= count) return;
        n++;
        if (!exdates.any((x) => x.isAtSameMomentAs(c))) {
          yield CalendarEvent(
            title,
            c,
            c.add(length),
            allDay: allDay,
            location: location,
          );
        }
      }
      t = switch (r['FREQ']) {
        'DAILY' => DateTime(
          t.year,
          t.month,
          t.day + interval,
          t.hour,
          t.minute,
        ),
        'WEEKLY' => DateTime(
          t.year,
          t.month,
          t.day + 7 * interval,
          t.hour,
          t.minute,
        ),
        'MONTHLY' => DateTime(
          t.year,
          t.month + interval,
          t.day,
          t.hour,
          t.minute,
        ),
        'YEARLY' => DateTime(
          t.year + interval,
          t.month,
          t.day,
          t.hour,
          t.minute,
        ),
        _ => until.add(const Duration(days: 1)),
      };
    }
  }

  Future<String> agenda(String when) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final (from, to, label) = switch (when) {
      'domani' => (
        today.add(const Duration(days: 1)),
        today.add(const Duration(days: 2)),
        'domani',
      ),
      'settimana' => (
        now,
        today.add(const Duration(days: 7)),
        'nei prossimi 7 giorni',
      ),
      _ => (today, today.add(const Duration(days: 1)), 'oggi'),
    };
    final list = await events(from, to);
    if (list.isEmpty) return 'nessun impegno $label';
    return '$label: ${list.map((e) => when == 'settimana' ? '${dayLabel(e.start)} ${e.spoken}' : e.spoken).join('; ')}';
  }

  /// Prepares the event in the user's calendar, where the user saves it.
  Future<String> add(String title, DateTime start, Duration length) async {
    final url = await _url();
    String stamp(DateTime t) {
      final u = t.toUtc();
      String two(int v) => v.toString().padLeft(2, '0');
      return '${u.year}${two(u.month)}${two(u.day)}T${two(u.hour)}${two(u.minute)}00Z';
    }

    final end = start.add(length);
    final String target;
    if (url == null || url.host.contains('google')) {
      target = Uri.https('calendar.google.com', '/calendar/render', {
        'action': 'TEMPLATE',
        'text': title,
        'dates': '${stamp(start)}/${stamp(end)}',
      }).toString();
    } else {
      // Outlook, iCloud, others: a one-event file the calendar app opens.
      final f = File('${Directory.systemTemp.path}/aura_evento.ics');
      await f.writeAsString(
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//AuraOS//IT\r\n'
        'BEGIN:VEVENT\r\nUID:${DateTime.now().microsecondsSinceEpoch}@aura\r\n'
        'DTSTAMP:${stamp(DateTime.now())}\r\nDTSTART:${stamp(start)}\r\n'
        'DTEND:${stamp(end)}\r\nSUMMARY:${title.replaceAll(RegExp(r'[,;\\]'), ' ')}\r\n'
        'END:VEVENT\r\nEND:VCALENDAR\r\n',
      );
      target = f.path;
    }
    return await _open(target)
        ? 'evento pronto nel calendario: controlla e salva'
        : 'non riesco ad aprire il calendario';
  }

  Future<String> test() async {
    try {
      final now = DateTime.now();
      final n = (await events(now, now.add(const Duration(days: 7)))).length;
      return 'Collegato: $n impegni nei prossimi 7 giorni.';
    } catch (e) {
      return 'Non funziona: ${'$e'.split('\n').first}';
    }
  }

  // --- Initiative: an alert before each event ------------------------------

  @override
  SignalKind get kind => SignalKind.calendar;

  @override
  Future<bool> isAvailable() async => await _url() != null;

  @override
  Stream<ContextSignal> get signals {
    late StreamController<ContextSignal> c;
    Timer? timer;
    final told = <String>{};
    Future<void> check() async {
      final now = DateTime.now();
      try {
        // Up to 3 hours ahead: a far place means leaving early.
        for (final e in await events(now, now.add(const Duration(hours: 3)))) {
          if (e.allDay || e.start.isBefore(now)) continue;
          final id = '${e.title}@${e.start}';
          if (told.contains(id)) continue;
          final place = e.location;
          int? trip;
          if (place != null && travel != null) {
            trip = _travelCache.containsKey(place)
                ? _travelCache[place]
                : _travelCache[place] = await travel!(
                    place,
                  ).catchError((Object _) => null);
          }
          final lead = alertBefore + Duration(minutes: trip ?? 0);
          if (e.start.difference(now) > lead) continue;
          told.add(id);
          final mins = e.start.difference(now).inMinutes + 1;
          c.add(
            ContextSignal(
              kind: SignalKind.calendar,
              at: now,
              summary: [
                trip != null && trip >= 5
                    ? 'Tra $mins minuti: ${e.title}, a $place. Ci vogliono '
                          'circa $trip minuti di strada: conviene partire.'
                    : 'Tra $mins minuti: ${e.title}.',
                // Only weather that changes the plan: going out in rain.
                if (place != null) ?await _safeNote(weatherNote),
                // Meeting prep: what Aura knows about who the user sees.
                ?await _safeNote(() async => await about?.call(e.title)),
              ].join(' '),
              urgency: 0.75,
              sensitivity: Sensitivity.medium,
              source: 'pc',
              data: {'ongoing': false},
            ),
          );
        }
      } catch (_) {
        // No network now: the next check tries again.
      }
    }

    c = StreamController<ContextSignal>(
      onListen: () {
        unawaited(check());
        timer = Timer.periodic(
          const Duration(minutes: 1),
          (_) => unawaited(check()),
        );
      },
      onCancel: () => timer?.cancel(),
    );
    return c.stream;
  }

  List<AuraTool> get tools => [
    FunctionTool(
      name: 'agenda',
      description: 'Legge gli impegni del calendario dell\'utente.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'quando': {
            'type': 'string',
            'enum': ['oggi', 'domani', 'settimana'],
          },
        },
        'required': ['quando'],
      },
      run: (i) async {
        try {
          return await agenda('${i['quando'] ?? 'oggi'}');
        } catch (e) {
          return 'calendario non disponibile: ${'$e'.split('\n').first}';
        }
      },
    ),
    FunctionTool(
      name: 'nuovo_evento',
      description:
          'Prepara un nuovo impegno nel calendario dell\'utente, che lo '
          'controlla e lo salva.',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'titolo': {'type': 'string'},
          'inizio': {
            'type': 'string',
            'description': 'data e ora locali, formato 2026-12-24T18:30',
          },
          'durata_minuti': {'type': 'integer'},
        },
        'required': ['titolo', 'inizio'],
      },
      run: (i) async {
        final start = DateTime.tryParse('${i['inizio']}');
        if (start == null) return 'data non valida';
        return add(
          '${i['titolo'] ?? 'Impegno'}',
          start,
          Duration(minutes: int.tryParse('${i['durata_minuti']}') ?? 60),
        );
      },
    ),
  ];
}
