/// The user's calendar on the PC, from its private iCal address (Google
/// Calendar, Outlook.com, iCloud all offer one): today's agenda, alerts
/// before each event, and new events prepared in the user's calendar.
library;

import 'dart:async';
import 'dart:convert';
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
    this.notes,
    this.uid = '',
    this.local = false,
    this.ref,
  });

  /// The id this event had before Aura changed it.
  final String? ref;
  final String title;

  /// The description written in the calendar, if any.
  final String? notes;

  /// The calendar's id of the event (shared by every repeat).
  final String uid;

  /// Made or changed in Aura: the online calendar does not have it so.
  final bool local;

  /// Names this one occurrence, also of a repeating event.
  String get id => ref ?? '$uid@${start.toIso8601String()}';

  CalendarEvent copyWith({
    String? title,
    DateTime? start,
    DateTime? end,
    bool? allDay,
    String? location,
    String? notes,
    bool? local,
  }) => CalendarEvent(
    title ?? this.title,
    start ?? this.start,
    end ?? this.end,
    allDay: allDay ?? this.allDay,
    location: location ?? this.location,
    notes: notes ?? this.notes,
    uid: uid,
    local: local ?? this.local,
    ref: id,
  );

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

  // ---- Changes made in Aura ------------------------------------------
  //
  // The private iCal address can only be read, so what the user changes,
  // adds or removes here is kept in Aura's memory and laid over it.

  /// Where the changes are kept (set by the app).
  MemoryStore? memory;
  static const editsKey = 'calendar:edits';

  Future<Map<String, dynamic>> _readEdits() async {
    try {
      final raw = await memory?.recall(editsKey);
      if (raw != null) return (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {}
    return {'changed': {}, 'deleted': [], 'added': []};
  }

  Future<void> _writeEdits(Map<String, dynamic> e) async =>
      memory?.remember(editsKey, jsonEncode(e));

  static Map<String, Object?> _toJson(CalendarEvent e) => {
    'u': e.uid,
    't': e.title,
    's': e.start.toIso8601String(),
    'e': e.end.toIso8601String(),
    'a': e.allDay,
    'l': e.location,
    'n': e.notes,
  };

  static CalendarEvent _fromJson(Map<String, dynamic> j, {String? ref}) =>
      CalendarEvent(
        '${j['t']}',
        DateTime.parse('${j['s']}'),
        DateTime.parse('${j['e']}'),
        allDay: j['a'] == true,
        location: j['l'] as String?,
        notes: j['n'] as String?,
        uid: '${j['u']}',
        local: true,
        ref: ref,
      );

  static String _fold(String s) => s.toLowerCase().trim();

  /// [online] with the user's changes, removals and additions.
  static List<CalendarEvent> applyEdits(
    List<CalendarEvent> online,
    Map<String, dynamic> edits,
  ) {
    final changed = (edits['changed'] as Map? ?? {}).cast<String, dynamic>();
    final deleted = {...(edits['deleted'] as List? ?? []).cast<String>()};
    final out = <CalendarEvent>[];
    for (final e in online) {
      if (deleted.contains(e.id)) continue;
      final c = changed[e.id];
      out.add(c is Map ? _fromJson(c.cast(), ref: e.id) : e);
    }
    for (final a in (edits['added'] as List? ?? []).cast<Map>()) {
      final e = _fromJson(a.cast(), ref: '${a['u']}');
      // Already saved in the online calendar too: show it once.
      final twin = online.any(
        (o) =>
            _fold(o.title) == _fold(e.title) &&
            o.start.isAtSameMomentAs(e.start),
      );
      if (!twin) out.add(e);
    }
    return out;
  }

  /// Changes [original] into [changed] (kept in Aura).
  Future<void> change(CalendarEvent original, CalendarEvent changed) async {
    final e = await _readEdits();
    final added = (e['added'] as List).cast<Map>();
    final i = added.indexWhere((a) => '${a['u']}' == original.id);
    if (i >= 0) {
      added[i] = _toJson(changed);
    } else {
      (e['changed'] as Map)[original.id] = _toJson(changed);
    }
    await _writeEdits(e);
  }

  /// Removes [event] from what Aura shows (the online calendar keeps it).
  Future<void> delete(CalendarEvent event) async {
    final e = await _readEdits();
    final added = (e['added'] as List).cast<Map>();
    final before = added.length;
    added.removeWhere((a) => '${a['u']}' == event.id);
    if (added.length == before) {
      (e['changed'] as Map).remove(event.id);
      (e['deleted'] as List).add(event.id);
    }
    await _writeEdits(e);
  }

  /// A new event, shown at once in Aura.
  Future<CalendarEvent> create(
    String title,
    DateTime start,
    DateTime end, {
    bool allDay = false,
    String? location,
    String? notes,
  }) async {
    final ev = CalendarEvent(
      title,
      start,
      end,
      allDay: allDay,
      location: location,
      notes: notes,
      uid: 'aura-${DateTime.now().microsecondsSinceEpoch}',
      local: true,
    );
    final e = await _readEdits();
    (e['added'] as List).add(_toJson(ev));
    await _writeEdits(e);
    return _fromJson(_toJson(ev).cast(), ref: ev.uid);
  }

  /// Back to how the online calendar has it.
  Future<void> restore(CalendarEvent event) async {
    final e = await _readEdits();
    (e['changed'] as Map).remove(event.id);
    (e['deleted'] as List).remove(event.id);
    await _writeEdits(e);
  }

  /// The events whose title contains [text], on [day] if given, else from
  /// yesterday to two months ahead; the nearest first.
  Future<List<CalendarEvent>> find(String text, {DateTime? day}) async {
    final now = DateTime.now();
    final from = day ?? now.subtract(const Duration(days: 1));
    final to =
        day?.add(const Duration(days: 1)) ?? now.add(const Duration(days: 60));
    final q = _fold(text);
    final all = await events(from, to);
    return [
      for (final e in all)
        if (q.isEmpty || _fold(e.title).contains(q)) e,
    ]..sort(
      (a, b) => a.start
          .difference(now)
          .abs()
          .compareTo(b.start.difference(now).abs()),
    );
  }

  List<CalendarEvent>? _cache;
  DateTime? _cachedAt;

  /// Events overlapping [from]..[to], from a copy at most 10 minutes old.
  Future<List<CalendarEvent>> events(DateTime from, DateTime to) async {
    final list = applyEdits(await _online(from, to), await _readEdits());
    return [
      for (final e in list)
        if (e.start.isBefore(to) && e.end.isAfter(from)) e,
    ]..sort((a, b) => a.start.compareTo(b.start));
  }

  // Wider than asked, so an event moved into the range still shows.
  Future<List<CalendarEvent>> _online(DateTime from, DateTime to) async {
    from = from.subtract(const Duration(days: 62));
    to = to.add(const Duration(days: 62));
    final url = await _url();
    if (url == null) {
      if (memory != null) return const [];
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
    final desc = (ev['DESCRIPTION'] ?? '')
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\N', '\n')
        .replaceAll(r'\,', ',')
        .replaceAll(r'\;', ';')
        .trim();
    final notes = desc.isEmpty ? null : desc;
    final uid = ev['UID'] ?? '$title@${start.toIso8601String()}';
    final rule = ev['RRULE'];
    if (rule == null) {
      yield CalendarEvent(
        title,
        start,
        end,
        allDay: allDay,
        location: location,
        notes: notes,
        uid: uid,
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
            notes: notes,
            uid: uid,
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

  /// The one event a voice request means, or what to tell the user.
  Future<Object> _pick(Map<String, Object?> i) async {
    final d = DateTime.tryParse('${i['giorno'] ?? ''}');
    final List<CalendarEvent> found;
    try {
      found = await find(
        '${i['cerca'] ?? ''}',
        day: d == null ? null : DateTime(d.year, d.month, d.day),
      );
    } catch (e) {
      return 'calendario non disponibile: ${'$e'.split('\n').first}';
    }
    if (found.isEmpty) return 'non trovo un impegno "${i['cerca']}"';
    final sameName = found
        .where((e) => _fold(e.title) == _fold(found.first.title))
        .length;
    // Several different ones match: let the user say which.
    if (found.length > 1 && sameName < found.length && d == null) {
      return 'ne trovo più di uno: '
          '${found.take(4).map((e) => '${dayLabel(e.start)} ${e.spoken}').join('; ')}. '
          'Chiedi quale.';
    }
    return found.first;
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
        final title = '${i['titolo'] ?? 'Impegno'}';
        final length = Duration(
          minutes: int.tryParse('${i['durata_minuti']}') ?? 60,
        );
        if (memory != null) {
          await create(title, start, start.add(length));
          if (await _url() == null) return 'fatto: impegno salvato in Aura';
        }
        return add(title, start, length);
      },
    ),
    FunctionTool(
      name: 'modifica_evento',
      description:
          "Cambia un impegno del calendario: titolo, giorno e ora, durata, "
          "luogo o note. Usalo per \"sposta la riunione alle 16\", \"la cena "
          "di venerdì è in via Roma\", \"aggiungi una nota al dentista\".",
      inputSchema: const {
        'type': 'object',
        'properties': {
          'cerca': {
            'type': 'string',
            'description': "parole del titolo dell'impegno da cambiare",
          },
          'giorno': {
            'type': 'string',
            'description': 'giorno attuale dell\'impegno, 2026-12-24, se noto',
          },
          'titolo': {'type': 'string'},
          'inizio': {
            'type': 'string',
            'description': 'nuova data e ora locali, formato 2026-12-24T18:30',
          },
          'durata_minuti': {'type': 'integer'},
          'luogo': {'type': 'string'},
          'note': {'type': 'string'},
        },
        'required': ['cerca'],
      },
      run: (i) async {
        final e = await _pick(i);
        if (e is String) return e;
        final ev = e as CalendarEvent;
        final start = DateTime.tryParse('${i['inizio'] ?? ''}') ?? ev.start;
        final mins = int.tryParse('${i['durata_minuti'] ?? ''}');
        final end = mins != null
            ? start.add(Duration(minutes: mins))
            : start.add(ev.end.difference(ev.start));
        String? text(String k) => i[k] == null ? null : '${i[k]}'.trim();
        final changed = ev.copyWith(
          title: text('titolo'),
          start: start,
          end: end,
          location: text('luogo'),
          notes: text('note'),
          local: true,
        );
        await change(ev, changed);
        return 'fatto: ${dayLabel(changed.start)} ${changed.spoken}'
            '${changed.location == null ? '' : ', ${changed.location}'}. '
            'La modifica vale in Aura; il calendario online resta com\'era '
            'finché non la salvi anche lì dal pannello Impegni.';
      },
    ),
    FunctionTool(
      name: 'elimina_evento',
      description:
          "Toglie un impegno dal calendario di Aura. Chiedi prima conferma "
          "all'utente, nominando l'impegno.",
      inputSchema: const {
        'type': 'object',
        'properties': {
          'cerca': {'type': 'string'},
          'giorno': {'type': 'string', 'description': 'formato 2026-12-24'},
        },
        'required': ['cerca'],
      },
      run: (i) async {
        final e = await _pick(i);
        if (e is String) return e;
        final ev = e as CalendarEvent;
        await delete(ev);
        return 'tolto: ${dayLabel(ev.start)} ${ev.spoken}';
      },
    ),
  ];
}
