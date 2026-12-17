/// The big glass panels a home panel opens when touched: the calendar
/// (month, week, day), the weather forecast, the shopping list written by
/// hand, alarms and timers with a clock to set them.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../adapters/ics_calendar.dart';
import '../adapters/weather.dart';
import 'dashboard.dart';
import 'event_sheet.dart';
import 'glass.dart';
import 'home_widgets.dart' show askTown;
import 'look_palette.dart';
import 'weather_scene.dart';

const _muted = TextStyle(color: Colors.white60);
const _months = [
  'gennaio',
  'febbraio',
  'marzo',
  'aprile',
  'maggio',
  'giugno',
  'luglio',
  'agosto',
  'settembre',
  'ottobre',
  'novembre',
  'dicembre',
];
const _days = ['lun', 'mar', 'mer', 'gio', 'ven', 'sab', 'dom'];
const _daysLong = [
  'Lunedì',
  'Martedì',
  'Mercoledì',
  'Giovedì',
  'Venerdì',
  'Sabato',
  'Domenica',
];
String _two(int n) => n.toString().padLeft(2, '0');
String _hm(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';
DateTime _date(DateTime t) => DateTime(t.year, t.month, t.day);

/// Opens [child] in a glass panel over everything, like the chat. The
/// scene stays visible behind: only a light veil, the glass does the rest.
Future<void> openGlassPanel(
  BuildContext context, {
  required LookPalette palette,
  required String title,
  required IconData icon,
  required Widget Function(BuildContext context) child,
  Widget Function(BuildContext context)? action,
  double maxWidth = 900,
  double? maxHeight,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Chiudi',
    barrierColor: const Color(0x2A000000),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, _, _) {
      final size = MediaQuery.sizeOf(context);
      final h = size.height * 0.86;
      return BackdropGroup(
        child: SafeArea(
          child: Center(
            child: Material(
              type: MaterialType.transparency,
              child: Glass(
                palette: palette,
                width: size.width < maxWidth + 40 ? size.width - 24 : maxWidth,
                height: maxHeight == null ? h : math.min(h, maxHeight),
                radius: 26,
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(icon, size: 20, color: palette.a),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            title.toUpperCase(),
                            style: const TextStyle(
                              fontSize: 12,
                              letterSpacing: 3,
                              color: Colors.white70,
                            ),
                          ),
                        ),
                        ?action?.call(context),
                        IconButton(
                          tooltip: 'Chiudi',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(child: child(context)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, a, _, child) => FadeTransition(
      opacity: a,
      child: ScaleTransition(
        scale: Tween(begin: 0.97, end: 1.0).animate(a),
        child: child,
      ),
    ),
  );
}

/// A clear plate inside the glass (a day, a row of the list): a lighter
/// pane with a lit top edge.
BoxDecoration glassPlate(LookPalette p, {bool on = false}) => BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: on
        ? [p.a.withValues(alpha: 0.24), p.a.withValues(alpha: 0.10)]
        : [
            Colors.white.withValues(alpha: 0.09),
            Colors.white.withValues(alpha: 0.03),
          ],
  ),
  border: Border.all(
    color: on
        ? p.a.withValues(alpha: 0.6)
        : Colors.white.withValues(alpha: 0.13),
  ),
  borderRadius: BorderRadius.circular(12),
);

/// A row plate that a [ListTile] can ripple on ([Ink], not a box that
/// would hide the splash).
class _Plate extends StatelessWidget {
  const _Plate({super.key, required this.palette, required this.child});
  final LookPalette palette;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: Ink(decoration: glassPlate(palette), child: child),
  );
}

// ---- Calendar ------------------------------------------------------------

enum CalendarView { month, week, day }

Future<void> openCalendarPanel(
  BuildContext context,
  Dashboard d,
  LookPalette p,
) => openGlassPanel(
  context,
  palette: p,
  title: 'Impegni',
  icon: Icons.calendar_month_outlined,
  maxWidth: 1000,
  child: (_) => CalendarPanel(calendar: d.calendar, palette: p),
);

class CalendarPanel extends StatefulWidget {
  const CalendarPanel({
    super.key,
    required this.calendar,
    required this.palette,
    this.today,
  });
  final IcsCalendar? calendar;
  final LookPalette palette;

  /// For tests: the day taken as today.
  final DateTime? today;

  @override
  State<CalendarPanel> createState() => _CalendarPanelState();
}

class _CalendarPanelState extends State<CalendarPanel> {
  late final DateTime _today = _date(widget.today ?? DateTime.now());
  late DateTime _focus = _today;
  CalendarView _view = CalendarView.month;
  List<CalendarEvent> _events = const [];
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  (DateTime, DateTime) get _range => switch (_view) {
    CalendarView.month => (
      _monthStart(_focus),
      _monthStart(_focus).add(const Duration(days: 42)),
    ),
    CalendarView.week => (
      _weekStart(_focus),
      _weekStart(_focus).add(const Duration(days: 7)),
    ),
    CalendarView.day => (_focus, _focus.add(const Duration(days: 1))),
  };

  /// The Monday on or before the 1st: the grid's first cell.
  static DateTime _monthStart(DateTime f) {
    final first = DateTime(f.year, f.month);
    return first.subtract(Duration(days: first.weekday - 1));
  }

  static DateTime _weekStart(DateTime f) =>
      _date(f).subtract(Duration(days: f.weekday - 1));

  Future<void> _load() async {
    final cal = widget.calendar;
    if (cal == null) {
      setState(() => _error = 'Calendario non disponibile qui.');
      return;
    }
    setState(() => _loading = true);
    final (from, to) = _range;
    try {
      final e = await cal.events(from, to);
      if (!mounted) return;
      setState(() {
        _events = e..sort((a, b) => a.start.compareTo(b.start));
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error =
            'Non riesco a leggere il calendario: collegalo in '
            'Impostazioni › Collegamenti.';
        _loading = false;
      });
    }
  }

  void _move(int step) {
    setState(() {
      _focus = switch (_view) {
        CalendarView.month => DateTime(_focus.year, _focus.month + step),
        CalendarView.week => _focus.add(Duration(days: 7 * step)),
        CalendarView.day => _focus.add(Duration(days: step)),
      };
    });
    _load();
  }

  List<CalendarEvent> _on(DateTime day) => eventsOn(_events, day);

  Future<void> _open(CalendarEvent? e, {DateTime? day}) async {
    final cal = widget.calendar;
    if (cal == null) return;
    final changed = await openEventSheet(
      context,
      palette: widget.palette,
      calendar: cal,
      event: e,
      day: day,
    );
    if (changed && mounted) _load();
  }

  String get _heading {
    final f = _focus;
    return switch (_view) {
      CalendarView.month => '${_months[f.month - 1]} ${f.year}',
      CalendarView.week => () {
        final s = _weekStart(f), e = s.add(const Duration(days: 6));
        return '${s.day} ${_months[s.month - 1]} – ${e.day} '
            '${_months[e.month - 1]} ${e.year}';
      }(),
      CalendarView.day =>
        '${_days[f.weekday - 1]} ${f.day} ${_months[f.month - 1]} ${f.year}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Indietro',
              onPressed: () => _move(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: 'Avanti',
              onPressed: () => _move(1),
              icon: const Icon(Icons.chevron_right),
            ),
            TextButton(
              onPressed: () {
                setState(() => _focus = _today);
                _load();
              },
              child: const Text('Oggi'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _heading,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(right: 12),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            IconButton(
              key: const Key('calendar-new'),
              tooltip: 'Nuovo impegno',
              onPressed: widget.calendar == null
                  ? null
                  : () => _open(null, day: _focus),
              icon: const Icon(Icons.add),
            ),
            const SizedBox(width: 4),
            SegmentedButton<CalendarView>(
              key: const Key('calendar-view'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: CalendarView.month, label: Text('Mese')),
                ButtonSegment(
                  value: CalendarView.week,
                  label: Text('Settimana'),
                ),
                ButtonSegment(value: CalendarView.day, label: Text('Giorno')),
              ],
              selected: {_view},
              onSelectionChanged: (v) {
                setState(() => _view = v.first);
                _load();
              },
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(_error!, style: _muted),
          )
        else
          Expanded(
            child: switch (_view) {
              CalendarView.month => _month(p),
              CalendarView.week => TimeGrid(
                days: [
                  for (var i = 0; i < 7; i++)
                    _weekStart(_focus).add(Duration(days: i)),
                ],
                events: _events,
                today: _today,
                palette: p,
                onEvent: _open,
                onDay: (d) {
                  setState(() {
                    _focus = d;
                    _view = CalendarView.day;
                  });
                  _load();
                },
              ),
              CalendarView.day => TimeGrid(
                days: [_focus],
                events: _events,
                today: _today,
                palette: p,
                onEvent: _open,
              ),
            },
          ),
      ],
    );
  }

  Widget _month(LookPalette p) {
    final start = _monthStart(_focus);
    return Column(
      children: [
        Row(
          children: [
            for (final d in _days)
              Expanded(
                child: Center(
                  child: Text(
                    d.toUpperCase(),
                    style: _muted.copyWith(fontSize: 11),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Expanded(
          child: Column(
            children: [
              for (var w = 0; w < 6; w++)
                Expanded(
                  child: Row(
                    children: [
                      for (var i = 0; i < 7; i++)
                        Expanded(
                          child: _monthCell(
                            p,
                            start.add(Duration(days: w * 7 + i)),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _monthCell(LookPalette p, DateTime day) {
    final events = _on(day);
    final inMonth = day.month == _focus.month;
    final today = day == _today;
    return Padding(
      padding: const EdgeInsets.all(2),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          setState(() {
            _focus = day;
            _view = CalendarView.day;
          });
          _load();
        },
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
          decoration: glassPlate(p, on: today),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${day.day}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: today ? FontWeight.w700 : FontWeight.w400,
                  color: inMonth ? Colors.white : Colors.white30,
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final fit = (box.maxHeight / 15).floor().clamp(0, 4);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final e in events.take(
                          events.length > fit ? (fit - 1).clamp(0, 4) : fit,
                        ))
                          GestureDetector(
                            onTap: () => _open(e),
                            child: Text(
                              e.allDay ? e.title : '${_hm(e.start)} ${e.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 10.5, color: p.a),
                            ),
                          ),
                        if (events.length > fit && fit > 0)
                          Text(
                            '+${events.length - (fit - 1)}',
                            style: _muted.copyWith(fontSize: 10),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The events that touch [day] (all-day ones over several days too).
List<CalendarEvent> eventsOn(List<CalendarEvent> all, DateTime day) => [
  for (final e in all)
    if (!_date(e.start).isAfter(day) &&
        (e.allDay
            ? _date(e.end).isAfter(day) || _date(e.start) == day
            : !_date(e.end).isBefore(day)))
      e,
];

/// The hours of the day the grid shows: from 8 to 20, widened to the
/// earliest start and the latest end among [events].
(int, int) gridHours(Iterable<CalendarEvent> events) {
  var from = 8, to = 20;
  for (final e in events) {
    if (e.allDay) continue;
    from = math.min(from, e.start.hour);
    final endH = e.end.hour + (e.end.minute > 0 ? 1 : 0);
    if (_date(e.end) == _date(e.start)) to = math.max(to, endH);
  }
  return (from.clamp(0, 23), to.clamp(from + 1, 24));
}

/// Week or day: a column per day, the hours down the side and each event
/// where and as long as it happens. Sized to the panel: no empty strips.
class TimeGrid extends StatefulWidget {
  const TimeGrid({
    super.key,
    required this.days,
    required this.events,
    required this.today,
    required this.palette,
    this.onDay,
    this.onEvent,
  });
  final List<DateTime> days;

  /// Touching an event opens it.
  final ValueChanged<CalendarEvent>? onEvent;
  final List<CalendarEvent> events;
  final DateTime today;
  final LookPalette palette;
  final ValueChanged<DateTime>? onDay;

  @override
  State<TimeGrid> createState() => _TimeGridState();
}

class _TimeGridState extends State<TimeGrid> {
  Timer? _minute;

  @override
  void initState() {
    super.initState();
    // The "now" line moves.
    _minute = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _minute?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final days = widget.days;
    final single = days.length == 1;
    final perDay = [for (final d in days) eventsOn(widget.events, d)];
    final timed = [
      for (final l in perDay)
        for (final e in l)
          if (!e.allDay) e,
    ];
    final allDay = [
      for (final l in perDay)
        [
          for (final e in l)
            if (e.allDay) e,
        ],
    ];
    final (from, to) = gridHours(timed);
    const gutter = 48.0;
    final hasAllDay = allDay.any((l) => l.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!single)
          Padding(
            padding: const EdgeInsets.only(left: gutter, bottom: 4),
            child: Row(
              children: [
                for (final d in days)
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: widget.onDay == null
                          ? null
                          : () => widget.onDay!(d),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        decoration: glassPlate(p, on: d == widget.today),
                        child: Text(
                          '${_days[d.weekday - 1]} ${d.day}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (hasAllDay)
          Padding(
            padding: const EdgeInsets.only(left: gutter, bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final l in allDay)
                  Expanded(
                    child: Column(
                      children: [
                        for (final e in l)
                          _Block(
                            event: e,
                            palette: p,
                            onTap: widget.onEvent,
                            compact: true,
                            wide: single,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final hours = to - from;
              final hourH = math.max(34.0, box.maxHeight / hours);
              final height = hourH * hours;
              double y(DateTime t) =>
                  ((t.hour - from) + t.minute / 60).clamp(0, hours) * hourH;
              final now = DateTime.now();
              final grid = SizedBox(
                height: height,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: gutter,
                      child: Stack(
                        children: [
                          for (var h = from; h < to; h++)
                            Positioned(
                              top: (h - from) * hourH + 2,
                              right: 8,
                              child: Text(
                                '${_two(h)}:00',
                                style: _muted.copyWith(fontSize: 11),
                              ),
                            ),
                        ],
                      ),
                    ),
                    for (var i = 0; i < days.length; i++)
                      Expanded(
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: days[i] == widget.today
                                ? p.a.withValues(alpha: 0.06)
                                : Colors.white.withValues(alpha: 0.025),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: LayoutBuilder(
                            builder: (context, col) {
                              final list = [
                                for (final e in perDay[i])
                                  if (!e.allDay) e,
                              ];
                              final lanes = _lanes(list);
                              final n = lanes.values.fold(
                                1,
                                (a, b) => math.max(a, b + 1),
                              );
                              final w = col.maxWidth / n;
                              double top(CalendarEvent e) =>
                                  _date(e.start) == days[i] ? y(e.start) : 0;
                              double bottom(CalendarEvent e) =>
                                  _date(e.end) == days[i] ? y(e.end) : height;
                              return Stack(
                                clipBehavior: Clip.hardEdge,
                                children: [
                                  for (var h = 1; h < hours; h++)
                                    Positioned(
                                      top: h * hourH,
                                      left: 0,
                                      right: 0,
                                      child: Container(
                                        height: 1,
                                        color: Colors.white.withValues(
                                          alpha: 0.07,
                                        ),
                                      ),
                                    ),
                                  for (final e in list)
                                    Positioned(
                                      top: top(e),
                                      height: math.max(24, bottom(e) - top(e)),
                                      left: lanes[e]! * w,
                                      width: w,
                                      child: _Block(
                                        event: e,
                                        palette: p,
                                        onTap: widget.onEvent,
                                        wide: single,
                                      ),
                                    ),
                                  if (days[i] == _date(now) &&
                                      now.hour >= from &&
                                      now.hour < to)
                                    Positioned(
                                      top: y(now) - 1,
                                      left: 0,
                                      right: 0,
                                      child: Container(
                                        key: const Key('calendar-now'),
                                        height: 2,
                                        decoration: BoxDecoration(
                                          color: p.a,
                                          boxShadow: [
                                            BoxShadow(
                                              color: p.a,
                                              blurRadius: 6,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                  ],
                ),
              );
              return SingleChildScrollView(child: grid);
            },
          ),
        ),
      ],
    );
  }

  /// Side-by-side lanes for events that overlap.
  static Map<CalendarEvent, int> _lanes(List<CalendarEvent> list) {
    final ends = <DateTime>[];
    final out = <CalendarEvent, int>{};
    for (final e in [...list]..sort((a, b) => a.start.compareTo(b.start))) {
      var lane = ends.indexWhere((end) => !end.isAfter(e.start));
      if (lane < 0) {
        lane = ends.length;
        ends.add(e.end);
      } else {
        ends[lane] = e.end;
      }
      out[e] = lane;
    }
    return out;
  }
}

class _Block extends StatelessWidget {
  const _Block({
    required this.event,
    required this.palette,
    this.onTap,
    this.compact = false,
    this.wide = false,
  });
  final CalendarEvent event;
  final LookPalette palette;
  final bool compact, wide;
  final ValueChanged<CalendarEvent>? onTap;

  @override
  Widget build(BuildContext context) {
    final e = event;
    final p = palette;
    return MouseRegion(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap == null ? null : () => onTap!(e),
        child: Container(
          margin: const EdgeInsets.all(2),
          padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                p.a.withValues(alpha: 0.30),
                p.b.withValues(alpha: 0.16),
              ],
            ),
            borderRadius: BorderRadius.circular(8),
            border: Border(left: BorderSide(color: p.a, width: 3)),
          ),
          // A short event shows what fits, cut at the bottom.
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minHeight: 0,
              maxHeight: double.infinity,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.allDay || compact
                        ? e.title
                        : '${_hm(e.start)} – ${_hm(e.end)}  ${e.title}',
                    maxLines: wide ? 2 : 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, height: 1.25),
                  ),
                  if (wide && !compact)
                    if (e.location case final l? when l.isNotEmpty)
                      Text(
                        l,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _muted.copyWith(fontSize: 11.5),
                      ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---- Weather ---------------------------------------------------------------

Future<void> openWeatherPanel(
  BuildContext context,
  Dashboard d,
  LookPalette p,
) {
  if (d.town == null) return askTown(context, d);
  return openGlassPanel(
    context,
    palette: p,
    title: 'Meteo · ${d.town}',
    icon: Icons.wb_sunny_outlined,
    maxWidth: 820,
    maxHeight: 720,
    action: (c) => TextButton.icon(
      key: const Key('weather-change-town'),
      onPressed: () async {
        Navigator.of(c).pop();
        await askTown(context, d);
      },
      icon: const Icon(Icons.edit_location_alt_outlined, size: 18),
      label: const Text('Cambia città'),
    ),
    child: (_) =>
        WeatherPanel(load: (d.weather ?? Weather()).outlook, palette: p),
  );
}

Sky _skyOf(int code) => WeatherReading.skyOf(Weather.wmo(code));

IconData _skyIcon(Sky s, {bool night = false}) => switch (s) {
  Sky.clear => night ? Icons.nightlight_round : Icons.wb_sunny,
  Sky.partly => night ? Icons.nights_stay : Icons.wb_cloudy_outlined,
  Sky.cloudy => Icons.cloud,
  Sky.fog => Icons.foggy,
  Sky.drizzle => Icons.grain,
  Sky.rain => Icons.umbrella,
  Sky.snow => Icons.ac_unit,
  Sky.storm => Icons.thunderstorm,
};

class WeatherPanel extends StatefulWidget {
  const WeatherPanel({super.key, required this.load, required this.palette});
  final Future<WeatherOutlook?> Function() load;
  final LookPalette palette;

  @override
  State<WeatherPanel> createState() => _WeatherPanelState();
}

class _WeatherPanelState extends State<WeatherPanel> {
  WeatherOutlook? _o;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.load().then(
      (o) {
        if (!mounted) return;
        setState(() {
          if (o == null) {
            _error = 'Scegli prima la città.';
          } else {
            _o = o;
          }
        });
      },
      onError: (Object e) {
        if (mounted) {
          setState(() => _error = 'Previsioni non disponibili ora ($e).');
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final o = _o;
    if (o == null) {
      return Center(
        child: _error == null
            ? const CircularProgressIndicator(strokeWidth: 2)
            : Text(_error!, style: _muted, textAlign: TextAlign.center),
      );
    }
    final p = widget.palette;
    final sky = _skyOf(o.code);
    final lo = o.days.map((d) => d.min).fold(99.0, math.min);
    final hi = o.days.map((d) => d.max).fold(-99.0, math.max);
    return ListView(
      padding: const EdgeInsets.only(right: 8),
      children: [
        Row(
          children: [
            WeatherScene(sky: sky, night: !o.day, size: 120),
            const SizedBox(width: 20),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${o.temp.round()}°',
                  key: const Key('forecast-now'),
                  style: TextStyle(
                    fontSize: 56,
                    height: 1,
                    fontWeight: FontWeight.w200,
                    color: tempColor(o.temp.round()),
                    shadows: [
                      Shadow(
                        color: tempColor(o.temp.round()).withAlpha(90),
                        blurRadius: 18,
                      ),
                    ],
                  ),
                ),
                Text(
                  o.condition[0].toUpperCase() + o.condition.substring(1),
                  style: TextStyle(
                    color: skyColor(sky),
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const Spacer(),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _fact(Icons.thermostat, 'percepita ${o.feels.round()}°'),
                _fact(Icons.water_drop_outlined, 'umidità ${o.humidity}%'),
                _fact(Icons.air, 'vento ${o.wind.round()} km/h'),
                if (o.days.firstOrNull case final t?
                    when t.sunrise != null && t.sunset != null)
                  _fact(
                    Icons.wb_twilight,
                    '${_hm(t.sunrise!)} – ${_hm(t.sunset!)}',
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 18),
        _title('Prossime 24 ore'),
        SizedBox(
          height: 112,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final h in o.hours)
                Container(
                  width: 62,
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: glassPlate(p),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${_two(h.at.hour)}:00',
                        style: _muted.copyWith(fontSize: 11.5),
                      ),
                      Icon(
                        _skyIcon(
                          _skyOf(h.code),
                          night: h.at.hour >= 20 || h.at.hour < 7,
                        ),
                        size: 22,
                        color: skyColor(_skyOf(h.code)),
                      ),
                      Text(
                        '${h.temp.round()}°',
                        style: TextStyle(
                          fontSize: 15,
                          color: tempColor(h.temp.round()),
                        ),
                      ),
                      Text(
                        h.rain >= 10 ? '${h.rain}%' : ' ',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: Color(0xFF7DB8FF),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _title('Prossimi 7 giorni'),
        for (final (i, d) in o.days.indexed)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: glassPlate(p),
            child: Row(
              children: [
                SizedBox(
                  width: 96,
                  child: Text(
                    i == 0
                        ? 'Oggi'
                        : (i == 1 ? 'Domani' : _daysLong[d.day.weekday - 1]),
                  ),
                ),
                Icon(
                  _skyIcon(_skyOf(d.code)),
                  size: 22,
                  color: skyColor(_skyOf(d.code)),
                ),
                SizedBox(
                  width: 52,
                  child: Text(
                    d.rain >= 10 ? '${d.rain}%' : '',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF7DB8FF),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                SizedBox(
                  width: 34,
                  child: Text(
                    '${d.min.round()}°',
                    textAlign: TextAlign.right,
                    style: TextStyle(color: tempColor(d.min.round())),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _RangeBar(lo: lo, hi: hi, min: d.min, max: d.max),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 34,
                  child: Text(
                    '${d.max.round()}°',
                    style: TextStyle(color: tempColor(d.max.round())),
                  ),
                ),
              ],
            ),
          ),
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text(
            'Dati Open-Meteo',
            style: TextStyle(fontSize: 10.5, color: Colors.white38),
          ),
        ),
      ],
    );
  }

  Widget _fact(IconData i, String t) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(t, style: _muted.copyWith(fontSize: 13)),
        const SizedBox(width: 6),
        Icon(i, size: 16, color: Colors.white54),
      ],
    ),
  );

  Widget _title(String t) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      t.toUpperCase(),
      style: const TextStyle(
        fontSize: 11,
        letterSpacing: 2.5,
        color: Colors.white54,
      ),
    ),
  );
}

/// The day's span on the week's scale, cold to warm.
class _RangeBar extends StatelessWidget {
  const _RangeBar({
    required this.lo,
    required this.hi,
    required this.min,
    required this.max,
  });
  final double lo, hi, min, max;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final span = math.max(1.0, hi - lo);
      final w = math.max(8.0, (max - min) / span * box.maxWidth);
      final left = math.min((min - lo) / span * box.maxWidth, box.maxWidth - w);
      return Container(
        height: 6,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Stack(
          children: [
            Positioned(
              left: math.max(0, left),
              width: w,
              top: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  gradient: LinearGradient(
                    colors: [tempColor(min.round()), tempColor(max.round())],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

// ---- Shopping list ---------------------------------------------------------

/// The list in the home panel: in columns, so a long list does not make
/// the panel tall.
class ShoppingColumns extends StatelessWidget {
  const ShoppingColumns({
    super.key,
    required this.items,
    required this.palette,
    this.max = 12,
  });
  final List<String> items;
  final LookPalette palette;
  final int max;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final cols = (box.maxWidth / 110).floor().clamp(1, 3);
      final shown = items.take(max).toList();
      final rows = (shown.length / cols).ceil();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < cols; c++)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var r = 0; r < rows; r++)
                        if (c * rows + r < shown.length)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              children: [
                                Container(
                                  width: 5,
                                  height: 5,
                                  margin: const EdgeInsets.only(right: 7),
                                  decoration: BoxDecoration(
                                    color: palette.a,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    shown[c * rows + r],
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                    ],
                  ),
                ),
            ],
          ),
          if (items.length > max)
            Text('e altre ${items.length - max}', style: _muted),
        ],
      );
    },
  );
}

Future<void> openShoppingPanel(
  BuildContext context,
  Dashboard d,
  LookPalette p,
) => openGlassPanel(
  context,
  palette: p,
  title: 'Lista della spesa',
  icon: Icons.shopping_cart_outlined,
  maxWidth: 760,
  maxHeight: 680,
  child: (_) => ShoppingPanel(dashboard: d, palette: p),
);

class ShoppingPanel extends StatefulWidget {
  const ShoppingPanel({
    super.key,
    required this.dashboard,
    required this.palette,
  });
  final Dashboard dashboard;
  final LookPalette palette;

  @override
  State<ShoppingPanel> createState() => _ShoppingPanelState();
}

class _ShoppingPanelState extends State<ShoppingPanel> {
  final _field = TextEditingController();
  final _focus = FocusNode();
  List<String> _items = const [];

  @override
  void initState() {
    super.initState();
    _items = widget.dashboard.shopping;
    _reload();
  }

  @override
  void dispose() {
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final life = widget.dashboard.life;
    if (life == null) return;
    final now = await life.listItems('spesa');
    if (mounted) setState(() => _items = now);
    await widget.dashboard.refresh('spesa');
  }

  Future<void> _add() async {
    final life = widget.dashboard.life;
    final text = _field.text.trim();
    if (life == null || text.isEmpty) return;
    // "latte, pane e uova": one line each.
    final items = text
        .split(RegExp(r',|\s+e\s+|\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    await life.addToList('spesa', items);
    _field.clear();
    _focus.requestFocus();
    await _reload();
  }

  Future<void> _remove(String item) async {
    await widget.dashboard.life?.setList('spesa', [
      for (final e in _items)
        if (e != item) e,
    ]);
    await _reload();
  }

  Future<void> _edit(String item) async {
    final c = TextEditingController(text: item);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Modifica'),
        content: TextField(
          controller: c,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('Salva'),
          ),
        ],
      ),
    );
    // Not disposed here: the dialog is still fading out with it.
    final life = widget.dashboard.life;
    if (life == null || next == null || next.trim().isEmpty || next == item) {
      return;
    }
    // Kept in place: the list is rewritten in the same order.
    final all = [for (final e in _items) e == item ? next.trim() : e];
    await life.setList('spesa', all);
    await _reload();
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Svuotare la lista?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Svuota'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.dashboard.life?.setList('spesa', const []);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    if (widget.dashboard.life == null) {
      return const Text('Lista non disponibile qui.', style: _muted);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('shopping-field'),
                controller: _field,
                focusNode: _focus,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: 'Aggiungi (anche più cose: latte, pane e uova)',
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.07),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
                onSubmitted: (_) => _add(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              key: const Key('shopping-add'),
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: const Text('Aggiungi'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: _items.isEmpty
              ? const Center(
                  child: Text(
                    'La lista è vuota. Scrivi qui sopra o di\' "aggiungi il '
                    'latte alla spesa".',
                    style: _muted,
                    textAlign: TextAlign.center,
                  ),
                )
              : LayoutBuilder(
                  builder: (context, box) => GridView(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: box.maxWidth >= 520 ? 2 : 1,
                      mainAxisExtent: 46,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 6,
                    ),
                    children: [
                      for (final i in _items)
                        _Plate(
                          key: Key('shopping-$i'),
                          palette: p,
                          child: ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.only(right: 4),
                            leading: IconButton(
                              tooltip: 'Preso',
                              onPressed: () => _remove(i),
                              icon: Icon(
                                Icons.radio_button_unchecked,
                                color: p.a,
                              ),
                            ),
                            title: Text(
                              i,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15),
                            ),
                            onTap: () => _edit(i),
                            trailing: IconButton(
                              tooltip: 'Elimina',
                              onPressed: () => _remove(i),
                              icon: const Icon(Icons.close, size: 18),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        if (_items.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _clear,
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
              label: const Text('Svuota lista'),
            ),
          ),
      ],
    );
  }
}

// ---- Alarms and timers -----------------------------------------------------

Future<void> openAlarmsPanel(
  BuildContext context,
  Dashboard d,
  LookPalette p, {
  bool timers = false,
}) => openGlassPanel(
  context,
  palette: p,
  title: 'Sveglie e timer',
  icon: Icons.alarm,
  maxWidth: 820,
  maxHeight: 600,
  child: (_) => AlarmsPanel(dashboard: d, palette: p, startOnTimers: timers),
);

class AlarmsPanel extends StatefulWidget {
  const AlarmsPanel({
    super.key,
    required this.dashboard,
    required this.palette,
    this.startOnTimers = false,
  });
  final Dashboard dashboard;
  final LookPalette palette;
  final bool startOnTimers;

  @override
  State<AlarmsPanel> createState() => _AlarmsPanelState();
}

class _AlarmsPanelState extends State<AlarmsPanel> {
  late bool _timers = widget.startOnTimers;
  List<({String key, DateTime at, String text, bool timer})> _all = const [];
  final _label = TextEditingController();
  late TimeOfDay _time = () {
    // The next round half hour: a sensible start for the clock.
    final n = DateTime.now().add(const Duration(minutes: 30));
    return TimeOfDay(hour: n.hour, minute: n.minute < 30 ? 0 : 30);
  }();
  int _minutes = 10;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _reload();
    // Timers count down live.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _timers && _all.any((a) => a.timer)) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _label.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final r = widget.dashboard.reminders;
    if (r == null) return;
    final now = await r.pending();
    if (mounted) setState(() => _all = now);
    await widget.dashboard.refresh('sveglie');
  }

  Future<void> _addAlarm() async {
    final r = widget.dashboard.reminders;
    if (r == null) return;
    final now = DateTime.now();
    var at = DateTime(now.year, now.month, now.day, _time.hour, _time.minute);
    if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
    final text = _label.text.trim().isEmpty ? 'Sveglia' : _label.text.trim();
    await r.add(at, text);
    _label.clear();
    await _reload();
  }

  Future<void> _addTimer() async {
    final r = widget.dashboard.reminders;
    if (r == null || _minutes <= 0) return;
    final text = _label.text.trim().isEmpty
        ? 'timer di ${duration(_minutes)}'
        : _label.text.trim();
    await r.add(
      DateTime.now().add(Duration(minutes: _minutes)),
      text,
      timer: true,
    );
    _label.clear();
    await _reload();
  }

  /// "1 ora e 5 minuti".
  static String duration(int m) {
    final h = m ~/ 60, r = m % 60;
    final hs = h == 0 ? '' : (h == 1 ? '1 ora' : '$h ore');
    final ms = r == 0 ? '' : (r == 1 ? '1 minuto' : '$r minuti');
    return [hs, ms].where((s) => s.isNotEmpty).join(' e ');
  }

  Future<void> _cancel(String key) async {
    await widget.dashboard.reminders?.cancel(key);
    await _reload();
  }

  String _left(DateTime at) {
    final left = at.difference(DateTime.now());
    if (left.isNegative) return 'ora';
    final h = left.inHours, m = left.inMinutes % 60, s = left.inSeconds % 60;
    return h > 0 ? '$h:${_two(m)}:${_two(s)}' : '${_two(m)}:${_two(s)}';
  }

  String _dayOf(DateTime at) {
    final days = _date(at).difference(_date(DateTime.now())).inDays;
    return switch (days) {
      0 => 'oggi',
      1 => 'domani',
      _ => '${_days[at.weekday - 1]} ${at.day}/${_two(at.month)}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    if (widget.dashboard.reminders == null) {
      return const Text('Sveglie non disponibili qui.', style: _muted);
    }
    final list = [
      for (final a in _all)
        if (a.timer == _timers) a,
    ];
    final setter = _timers ? _timerSetter(p) : _alarmSetter(p);
    final rows = _list(p, list);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          key: const Key('alarms-tabs'),
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: false,
              icon: Icon(Icons.alarm),
              label: Text('Sveglie'),
            ),
            ButtonSegment(
              value: true,
              icon: Icon(Icons.timer_outlined),
              label: Text('Timer'),
            ),
          ],
          selected: {_timers},
          onSelectionChanged: (v) => setState(() => _timers = v.first),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => box.maxWidth >= 600
                // The list on one half, the clock on the other.
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: rows),
                      const SizedBox(width: 16),
                      SizedBox(width: 330, child: setter),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 3, child: setter),
                      const SizedBox(height: 12),
                      Expanded(flex: 2, child: rows),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _list(
    LookPalette p,
    List<({String key, DateTime at, String text, bool timer})> list,
  ) {
    if (list.isEmpty) {
      return Center(
        child: Text(
          _timers
              ? 'Nessun timer attivo.\nAnche a voce: "timer di 10 minuti".'
              : 'Nessuna sveglia.\nAnche a voce: "svegliami alle 7".',
          style: _muted,
          textAlign: TextAlign.center,
        ),
      );
    }
    return ListView(
      children: [
        for (final a in list)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
            decoration: glassPlate(p),
            child: Row(
              children: [
                Text(
                  a.timer ? _left(a.at) : _hm(a.at),
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w300,
                    color: p.a,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        a.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (!a.timer)
                        Text(
                          _dayOf(a.at),
                          style: _muted.copyWith(fontSize: 12),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Annulla',
                  onPressed: () => _cancel(a.key),
                  icon: const Icon(Icons.delete_outline, size: 20),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _nameField(String hint) => TextField(
    controller: _label,
    textAlign: TextAlign.center,
    decoration: InputDecoration(
      hintText: hint,
      isDense: true,
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.07),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
    onSubmitted: (_) => _timers ? _addTimer() : _addAlarm(),
  );

  Widget _alarmSetter(LookPalette p) => Column(
    children: [
      Expanded(
        child: ClockPicker(
          key: const Key('alarm-clock'),
          time: _time,
          palette: p,
          onChanged: (t) => setState(() => _time = t),
        ),
      ),
      const SizedBox(height: 10),
      _nameField('Nome (facoltativo)'),
      const SizedBox(height: 10),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          key: const Key('alarm-add'),
          onPressed: _addAlarm,
          icon: const Icon(Icons.alarm_add),
          label: Text(
            'Imposta sveglia alle ${_two(_time.hour)}:${_two(_time.minute)}',
          ),
        ),
      ),
    ],
  );

  Widget _timerSetter(LookPalette p) => Column(
    children: [
      Expanded(
        child: TimerDial(
          minutes: _minutes,
          palette: p,
          onChanged: (m) => setState(() => _minutes = m),
        ),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        alignment: WrapAlignment.center,
        children: [
          for (final m in const [1, 3, 5, 10, 15, 30, 60])
            ChoiceChip(
              label: Text(m == 60 ? '1 ora' : '$m min'),
              selected: _minutes == m,
              onSelected: (_) => setState(() => _minutes = m),
            ),
        ],
      ),
      const SizedBox(height: 10),
      _nameField('Per cosa? (pasta, forno…)'),
      const SizedBox(height: 10),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          key: const Key('alarm-add'),
          onPressed: _addTimer,
          icon: const Icon(Icons.play_arrow),
          label: const Text('Avvia'),
        ),
      ),
    ],
  );
}

/// An alarm clock face to set the time: drag or tap the hours (outer ring
/// 0-11, inner 12-23), then the minutes. The digits on top switch between
/// the two.
class ClockPicker extends StatefulWidget {
  const ClockPicker({
    super.key,
    required this.time,
    required this.palette,
    required this.onChanged,
  });
  final TimeOfDay time;
  final LookPalette palette;
  final ValueChanged<TimeOfDay> onChanged;

  @override
  State<ClockPicker> createState() => _ClockPickerState();
}

class _ClockPickerState extends State<ClockPicker> {
  bool _hours = true;

  void _pick(Offset local, Size size) {
    final v = local - size.center(Offset.zero);
    final r = math.min(size.width, size.height) / 2;
    // 0 at the top, clockwise.
    final turn = (math.atan2(v.dx, -v.dy) / (2 * math.pi) + 1) % 1;
    final t = widget.time;
    if (_hours) {
      var h = (turn * 12).round() % 12;
      if (v.distance < r * 0.65) h += 12;
      widget.onChanged(TimeOfDay(hour: h, minute: t.minute));
    } else {
      widget.onChanged(
        TimeOfDay(hour: t.hour, minute: (turn * 60).round() % 60),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final t = widget.time;
    Widget digits(String s, bool on, Key key, VoidCallback tap) => InkWell(
      key: key,
      borderRadius: BorderRadius.circular(10),
      onTap: tap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: on ? p.a.withValues(alpha: 0.18) : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          s,
          style: TextStyle(
            fontSize: 40,
            fontWeight: FontWeight.w200,
            color: on ? p.a : Colors.white,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            digits(
              _two(t.hour),
              _hours,
              const Key('clock-hours'),
              () => setState(() => _hours = true),
            ),
            const Text(
              ':',
              style: TextStyle(fontSize: 36, color: Colors.white54),
            ),
            digits(
              _two(t.minute),
              !_hours,
              const Key('clock-minutes'),
              () => setState(() => _hours = false),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: 1,
              child: LayoutBuilder(
                builder: (context, box) {
                  final size = box.biggest;
                  return GestureDetector(
                    key: const Key('clock-face'),
                    onPanDown: (d) => _pick(d.localPosition, size),
                    onPanUpdate: (d) => _pick(d.localPosition, size),
                    // After the hour, on to the minutes.
                    onPanEnd: (_) {
                      if (_hours) setState(() => _hours = false);
                    },
                    onTapUp: (_) {
                      if (_hours) setState(() => _hours = false);
                    },
                    child: CustomPaint(
                      size: size,
                      painter: _ClockFace(hours: _hours, time: t, palette: p),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ClockFace extends CustomPainter {
  _ClockFace({required this.hours, required this.time, required this.palette});
  final bool hours;
  final TimeOfDay time;
  final LookPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = math.min(size.width, size.height) / 2;
    final face = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.03),
          ],
        ).createShader(face),
    );
    canvas.drawCircle(
      c,
      r - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.white.withValues(alpha: 0.16),
    );
    Offset at(double turn, double radius) => Offset(
      c.dx + math.sin(turn * 2 * math.pi) * radius,
      c.dy - math.cos(turn * 2 * math.pi) * radius,
    );
    final (turn, len) = hours
        ? ((time.hour % 12) / 12, time.hour >= 12 ? r * 0.5 : r * 0.8)
        : (time.minute / 60, r * 0.8);
    final tip = at(turn, len);
    canvas.drawLine(
      c,
      tip,
      Paint()
        ..color = palette.a
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(c, 4, Paint()..color = palette.a);
    canvas.drawCircle(
      tip,
      r * 0.12,
      Paint()
        ..color = palette.a.withValues(alpha: 0.85)
        ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 4),
    );
    void label(String s, Offset o, double size, bool on, {bool dim = false}) {
      final tp = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            fontSize: size,
            color: on
                ? Colors.black
                : (dim ? Colors.white54 : Colors.white.withValues(alpha: 0.9)),
            fontWeight: on ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, o - Offset(tp.width / 2, tp.height / 2));
    }

    final big = r * 0.12;
    if (hours) {
      for (var h = 0; h < 12; h++) {
        label(_two(h), at(h / 12, r * 0.8), big, time.hour == h);
        label(
          '${h + 12}',
          at(h / 12, r * 0.5),
          big * 0.8,
          time.hour == h + 12,
          dim: true,
        );
      }
    } else {
      for (var m = 0; m < 60; m += 5) {
        label(_two(m), at(m / 60, r * 0.8), big, time.minute == m);
      }
      for (var m = 0; m < 60; m++) {
        if (m % 5 == 0) continue;
        canvas.drawCircle(
          at(m / 60, r * 0.93),
          1.2,
          Paint()..color = Colors.white30,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ClockFace old) =>
      old.hours != hours || old.time != time || old.palette != palette;
}

/// A ring to set a timer: drag around it for the minutes (a full turn is
/// an hour), with buttons for the hours.
class TimerDial extends StatelessWidget {
  const TimerDial({
    super.key,
    required this.minutes,
    required this.palette,
    required this.onChanged,
  });
  final int minutes;
  final LookPalette palette;
  final ValueChanged<int> onChanged;

  void _pick(Offset local, Size size) {
    final v = local - size.center(Offset.zero);
    final turn = (math.atan2(v.dx, -v.dy) / (2 * math.pi) + 1) % 1;
    var m = (turn * 60).round() % 60;
    final h = minutes ~/ 60;
    if (h == 0 && m == 0) m = 60;
    onChanged(h * 60 + m);
  }

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final h = minutes ~/ 60;
    return Center(
      child: AspectRatio(
        aspectRatio: 1,
        child: LayoutBuilder(
          builder: (context, box) {
            final size = box.biggest;
            return GestureDetector(
              key: const Key('timer-dial'),
              onPanDown: (d) => _pick(d.localPosition, size),
              onPanUpdate: (d) => _pick(d.localPosition, size),
              child: CustomPaint(
                painter: _TimerRing(minutes: minutes, palette: p),
                child: Center(
                  child: FittedBox(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          h > 0 ? '$h:${_two(minutes % 60)}' : '$minutes',
                          key: const Key('timer-minutes'),
                          style: TextStyle(
                            fontSize: math.max(24, size.width * 0.17),
                            fontWeight: FontWeight.w200,
                            color: p.a,
                          ),
                        ),
                        Text(
                          h > 0 ? 'ore' : (minutes == 1 ? 'minuto' : 'minuti'),
                          style: _muted,
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Un\'ora in meno',
                              onPressed: h > 0
                                  ? () => onChanged(math.max(1, minutes - 60))
                                  : null,
                              icon: const Icon(Icons.remove, size: 18),
                            ),
                            Text('ore', style: _muted.copyWith(fontSize: 12)),
                            IconButton(
                              tooltip: 'Un\'ora in più',
                              onPressed: h < 12
                                  ? () => onChanged(minutes + 60)
                                  : null,
                              icon: const Icon(Icons.add, size: 18),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TimerRing extends CustomPainter {
  _TimerRing({required this.minutes, required this.palette});
  final int minutes;
  final LookPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = math.min(size.width, size.height) / 2 - 10;
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
      c,
      r + 10,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.09),
            Colors.white.withValues(alpha: 0.02),
          ],
        ).createShader(rect.inflate(10)),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..color = Colors.white.withValues(alpha: 0.08),
    );
    for (var m = 0; m < 60; m++) {
      final a = m / 60 * 2 * math.pi;
      final out = r - 12, inn = r - (m % 5 == 0 ? 22 : 16);
      canvas.drawLine(
        Offset(c.dx + math.sin(a) * inn, c.dy - math.cos(a) * inn),
        Offset(c.dx + math.sin(a) * out, c.dy - math.cos(a) * out),
        Paint()
          ..color = Colors.white.withValues(alpha: m % 5 == 0 ? 0.4 : 0.15)
          ..strokeWidth = m % 5 == 0 ? 2 : 1,
      );
    }
    final part = minutes % 60 == 0 && minutes > 0 ? 1.0 : (minutes % 60) / 60;
    final sweep = part * 2 * math.pi;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          colors: [palette.b, palette.a],
          transform: const GradientRotation(-math.pi / 2),
        ).createShader(rect),
    );
    final knob = Offset(c.dx + math.sin(sweep) * r, c.dy - math.cos(sweep) * r);
    canvas.drawCircle(
      knob,
      11,
      Paint()
        ..color = palette.a
        ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 5),
    );
  }

  @override
  bool shouldRepaint(_TimerRing old) =>
      old.minutes != minutes || old.palette != palette;
}
