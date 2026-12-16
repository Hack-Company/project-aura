/// The big glass panels a home panel opens when touched: the calendar
/// (month, week, day), the shopping list written by hand, alarms and
/// timers in two tabs.
library;

import 'package:material_ui/material_ui.dart';

import '../adapters/ics_calendar.dart';
import 'dashboard.dart';
import 'glass.dart';
import 'look_palette.dart';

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
String _two(int n) => n.toString().padLeft(2, '0');
String _hm(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';
DateTime _date(DateTime t) => DateTime(t.year, t.month, t.day);

/// Opens [child] in a glass panel over everything, like the chat.
Future<void> openGlassPanel(
  BuildContext context, {
  required LookPalette palette,
  required String title,
  required IconData icon,
  required Widget Function(BuildContext context) child,
  Widget? action,
  double maxWidth = 900,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Chiudi',
    barrierColor: const Color(0x66000000),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, _, _) {
      final size = MediaQuery.sizeOf(context);
      return BackdropGroup(
        child: SafeArea(
          child: Center(
            child: Material(
              type: MaterialType.transparency,
              child: Glass(
                palette: palette,
                width: size.width < maxWidth + 40 ? size.width - 24 : maxWidth,
                height: size.height * 0.86,
                radius: 24,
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
                        ?action,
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

/// A soft plate inside the glass (a day, a row of the list).
BoxDecoration _plate(LookPalette p, {bool on = false}) => BoxDecoration(
  color: on
      ? p.a.withValues(alpha: 0.16)
      : Colors.white.withValues(alpha: 0.05),
  border: Border.all(
    color: on
        ? p.a.withValues(alpha: 0.55)
        : Colors.white.withValues(alpha: 0.10),
  ),
  borderRadius: BorderRadius.circular(12),
);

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

  List<CalendarEvent> _on(DateTime day) => [
    for (final e in _events)
      if (!_date(e.start).isAfter(day) &&
          (e.allDay
              ? _date(e.end).isAfter(day) || _date(e.start) == day
              : !_date(e.end).isBefore(day)))
        e,
  ];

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
              CalendarView.week => _week(p),
              CalendarView.day => _dayList(p, _focus),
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
          decoration: _plate(p, on: today),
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
                          Text(
                            e.allDay ? e.title : '${_hm(e.start)} ${e.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10.5, color: p.a),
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

  Widget _week(LookPalette p) {
    final start = _weekStart(_focus);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Container(
                decoration: _plate(
                  p,
                  on: start.add(Duration(days: i)) == _today,
                ),
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_days[i]} ${start.add(Duration(days: i)).day}',
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: ListView(
                        children: [
                          for (final e in _on(start.add(Duration(days: i))))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                e.allDay
                                    ? e.title
                                    : '${_hm(e.start)}\n${e.title}',
                                style: TextStyle(fontSize: 12, color: p.a),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _dayList(LookPalette p, DateTime day) {
    final events = _on(day);
    if (events.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Text('Nessun impegno in questo giorno.', style: _muted),
      );
    }
    return ListView(
      children: [
        for (final e in events)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: _plate(p),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 110,
                  child: Text(
                    e.allDay
                        ? 'tutto il giorno'
                        : '${_hm(e.start)} – ${_hm(e.end)}',
                    style: TextStyle(color: p.a),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.title, style: const TextStyle(fontSize: 15)),
                      if (e.location case final l? when l.isNotEmpty)
                        Text(l, style: _muted),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

// ---- Shopping list ---------------------------------------------------------

Future<void> openShoppingPanel(
  BuildContext context,
  Dashboard d,
  LookPalette p,
) => openGlassPanel(
  context,
  palette: p,
  title: 'Lista della spesa',
  icon: Icons.shopping_cart_outlined,
  maxWidth: 620,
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
                  fillColor: Colors.white.withValues(alpha: 0.06),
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
              : ListView(
                  children: [
                    for (final i in _items)
                      _Plate(
                        key: Key('shopping-$i'),
                        palette: p,
                        child: ListTile(
                          dense: true,
                          leading: IconButton(
                            tooltip: 'Preso',
                            onPressed: () => _remove(i),
                            icon: Icon(
                              Icons.radio_button_unchecked,
                              color: p.a,
                            ),
                          ),
                          title: Text(i, style: const TextStyle(fontSize: 15)),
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
  maxWidth: 640,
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
  TimeOfDay _time = const TimeOfDay(hour: 7, minute: 0);
  int _minutes = 10;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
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
        ? 'timer di $_minutes minut${_minutes == 1 ? 'o' : 'i'}'
        : _label.text.trim();
    await r.add(
      DateTime.now().add(Duration(minutes: _minutes)),
      text,
      timer: true,
    );
    _label.clear();
    await _reload();
  }

  Future<void> _cancel(String key) async {
    await widget.dashboard.reminders?.cancel(key);
    await _reload();
  }

  String _when(DateTime at, bool timer) {
    final now = DateTime.now();
    if (timer) {
      final left = at.difference(now);
      if (left.isNegative) return 'ora';
      final m = left.inMinutes, s = left.inSeconds % 60;
      return m >= 60
          ? '${m ~/ 60} h ${_two(m % 60)} min'
          : '$m min ${_two(s)} s';
    }
    final days = _date(at).difference(_date(now)).inDays;
    final day = switch (days) {
      0 => 'oggi',
      1 => 'domani',
      _ => '${_days[at.weekday - 1]} ${at.day}/${_two(at.month)}',
    };
    return '$day ${_hm(at)}';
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
        Container(
          padding: const EdgeInsets.all(12),
          decoration: _plate(p),
          child: Row(
            children: [
              if (!_timers)
                OutlinedButton.icon(
                  key: const Key('alarm-time'),
                  onPressed: () async {
                    final t = await showTimePicker(
                      context: context,
                      initialTime: _time,
                    );
                    if (t != null) setState(() => _time = t);
                  },
                  icon: const Icon(Icons.schedule, size: 18),
                  label: Text(
                    '${_two(_time.hour)}:${_two(_time.minute)}',
                    style: const TextStyle(fontSize: 18),
                  ),
                )
              else ...[
                IconButton(
                  onPressed: () => setState(
                    () => _minutes = (_minutes - (_minutes > 10 ? 5 : 1)).clamp(
                      1,
                      600,
                    ),
                  ),
                  icon: const Icon(Icons.remove),
                ),
                SizedBox(
                  width: 64,
                  child: Text(
                    '$_minutes min',
                    key: const Key('timer-minutes'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 18),
                  ),
                ),
                IconButton(
                  onPressed: () => setState(
                    () => _minutes = (_minutes + (_minutes >= 10 ? 5 : 1))
                        .clamp(1, 600),
                  ),
                  icon: const Icon(Icons.add),
                ),
              ],
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _label,
                  decoration: InputDecoration(
                    hintText: _timers
                        ? 'Per cosa? (pasta, forno…)'
                        : 'Nome (facoltativo)',
                    isDense: true,
                    border: InputBorder.none,
                  ),
                  onSubmitted: (_) => _timers ? _addTimer() : _addAlarm(),
                ),
              ),
              FilledButton(
                key: const Key('alarm-add'),
                onPressed: _timers ? _addTimer : _addAlarm,
                child: Text(_timers ? 'Avvia' : 'Imposta'),
              ),
            ],
          ),
        ),
        if (_timers)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 6,
              children: [
                for (final m in const [1, 3, 5, 10, 15, 30, 60])
                  ActionChip(
                    label: Text(m == 60 ? '1 ora' : '$m min'),
                    onPressed: () => setState(() => _minutes = m),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Text(
                    _timers
                        ? 'Nessun timer attivo. Anche a voce: "timer di 10 '
                              'minuti".'
                        : 'Nessuna sveglia. Anche a voce: "svegliami alle 7".',
                    style: _muted,
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView(
                  children: [
                    for (final a in list)
                      _Plate(
                        palette: p,
                        child: ListTile(
                          leading: Icon(
                            a.timer ? Icons.timer_outlined : Icons.alarm,
                            color: p.a,
                          ),
                          title: Text(a.text),
                          subtitle: Text(_when(a.at, a.timer), style: _muted),
                          trailing: IconButton(
                            tooltip: 'Annulla',
                            onPressed: () => _cancel(a.key),
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// A row plate that a [ListTile] can ripple on ([Ink], not a box that
/// would hide the splash).
class _Plate extends StatelessWidget {
  const _Plate({super.key, required this.palette, required this.child});
  final LookPalette palette;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Material(
      type: MaterialType.transparency,
      child: Ink(decoration: _plate(palette), child: child),
    ),
  );
}
