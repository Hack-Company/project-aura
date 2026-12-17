/// One calendar event in detail, and its editor: title, day and time,
/// place, notes. Changes are kept in Aura; "Salva anche online" prepares
/// the same event in the user's online calendar.
library;

import 'package:material_ui/material_ui.dart';

import '../adapters/ics_calendar.dart';
import 'look_palette.dart';
import 'panel_dialogs.dart';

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
const _daysLong = [
  'lunedì',
  'martedì',
  'mercoledì',
  'giovedì',
  'venerdì',
  'sabato',
  'domenica',
];
String _two(int n) => n.toString().padLeft(2, '0');
String _hm(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';
String _dayText(DateTime d) =>
    '${_daysLong[d.weekday - 1]} ${d.day} ${_months[d.month - 1]} ${d.year}';

/// Opens [event] (or a new one on [day] when null). True when it changed.
Future<bool> openEventSheet(
  BuildContext context, {
  required LookPalette palette,
  required IcsCalendar calendar,
  CalendarEvent? event,
  DateTime? day,
}) async {
  var changed = false;
  await openGlassPanel(
    context,
    palette: palette,
    title: event == null ? 'Nuovo impegno' : 'Impegno',
    icon: Icons.event_note_outlined,
    maxWidth: 580,
    maxHeight: 660,
    child: (c) => EventSheet(
      calendar: calendar,
      palette: palette,
      event: event,
      day: day,
      onChanged: () => changed = true,
    ),
  );
  return changed;
}

class EventSheet extends StatefulWidget {
  const EventSheet({
    super.key,
    required this.calendar,
    required this.palette,
    required this.onChanged,
    this.event,
    this.day,
  });
  final IcsCalendar calendar;
  final LookPalette palette;
  final CalendarEvent? event;
  final DateTime? day;
  final VoidCallback onChanged;

  @override
  State<EventSheet> createState() => _EventSheetState();
}

class _EventSheetState extends State<EventSheet> {
  late CalendarEvent? _event = widget.event;
  late bool _editing = widget.event == null;
  late final _title = TextEditingController(text: _event?.title ?? '');
  late final _place = TextEditingController(text: _event?.location ?? '');
  late final _notes = TextEditingController(text: _event?.notes ?? '');
  late DateTime _start = _event?.start ?? _defaultStart();
  late DateTime _end = _event?.end ?? _start.add(const Duration(hours: 1));
  late bool _allDay = _event?.allDay ?? false;
  String? _note;
  bool _busy = false;

  DateTime _defaultStart() {
    final now = DateTime.now();
    final d = widget.day ?? now;
    final h = d.year == now.year && d.month == now.month && d.day == now.day
        ? now.hour + 1
        : 9;
    return DateTime(d.year, d.month, d.day, h.clamp(0, 23));
  }

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (d == null) return;
    final length = _end.difference(_start);
    setState(() {
      _start = DateTime(d.year, d.month, d.day, _start.hour, _start.minute);
      _end = _start.add(length);
    });
  }

  Future<void> _pickTime(bool start) async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start ? _start : _end),
    );
    if (t == null) return;
    setState(() {
      if (start) {
        final length = _end.difference(_start);
        _start = DateTime(
          _start.year,
          _start.month,
          _start.day,
          t.hour,
          t.minute,
        );
        _end = _start.add(length);
      } else {
        var e = DateTime(
          _start.year,
          _start.month,
          _start.day,
          t.hour,
          t.minute,
        );
        if (!e.isAfter(_start)) e = e.add(const Duration(days: 1));
        _end = e;
      }
    });
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _note = 'Dagli un titolo.');
      return;
    }
    setState(() => _busy = true);
    final start = _allDay
        ? DateTime(_start.year, _start.month, _start.day)
        : _start;
    final end = _allDay ? start.add(const Duration(days: 1)) : _end;
    final place = _place.text.trim(), notes = _notes.text.trim();
    final old = _event;
    CalendarEvent saved;
    if (old == null) {
      saved = await widget.calendar.create(
        title,
        start,
        end,
        allDay: _allDay,
        location: place.isEmpty ? null : place,
        notes: notes.isEmpty ? null : notes,
      );
    } else {
      saved = CalendarEvent(
        title,
        start,
        end,
        allDay: _allDay,
        location: place.isEmpty ? null : place,
        notes: notes.isEmpty ? null : notes,
        uid: old.uid,
        local: true,
        ref: old.id,
      );
      await widget.calendar.change(old, saved);
    }
    widget.onChanged();
    if (!mounted) return;
    setState(() {
      _event = saved;
      _editing = false;
      _busy = false;
      _note = 'Salvato in Aura.';
    });
  }

  Future<void> _delete() async {
    final e = _event;
    if (e == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Togliere questo impegno?'),
        content: Text(
          '"${e.title}" non comparirà più in Aura. '
          'Nel calendario online resta, se c\'era.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            key: const Key('event-delete-ok'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Togli'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.calendar.delete(e);
    widget.onChanged();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _online() async {
    final e = _event;
    if (e == null) return;
    final r = await widget.calendar.add(
      e.title,
      e.start,
      e.end.difference(e.start),
    );
    if (mounted) setState(() => _note = r);
  }

  @override
  Widget build(BuildContext context) => _editing ? _editor() : _details();

  Widget _details() {
    final p = widget.palette;
    final e = _event!;
    final sameDay =
        e.start.year == e.end.year &&
        e.start.month == e.end.month &&
        e.start.day == e.end.day;
    final when = e.allDay
        ? 'Tutto il giorno'
        : sameDay
        ? '${_hm(e.start)} – ${_hm(e.end)}'
        : '${_hm(e.start)} → ${_dayText(e.end)} ${_hm(e.end)}';
    final mins = e.end.difference(e.start).inMinutes;
    Widget row(IconData icon, String text, {Key? key}) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: p.a),
          const SizedBox(width: 12),
          Expanded(child: SelectableText(text, key: key)),
        ],
      ),
    );
    return ListView(
      children: [
        Text(
          e.title,
          key: const Key('event-title'),
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600),
        ),
        if (e.local)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              e.uid.startsWith('aura-')
                  ? 'Creato in Aura'
                  : 'Modificato in Aura',
              style: TextStyle(color: p.a, fontSize: 12),
            ),
          ),
        const SizedBox(height: 16),
        row(Icons.today_outlined, _dayText(e.start)),
        row(
          Icons.schedule,
          e.allDay || mins <= 0
              ? when
              : '$when  ·  ${mins >= 60 ? '${mins ~/ 60} h${mins % 60 > 0 ? ' ${mins % 60} min' : ''}' : '$mins min'}',
        ),
        if (e.location case final l? when l.isNotEmpty)
          row(Icons.place_outlined, l),
        if (e.notes case final n? when n.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.all(14),
            decoration: glassPlate(p),
            child: SelectableText(n, key: const Key('event-notes')),
          ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const Key('event-edit'),
              onPressed: () => setState(() => _editing = true),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Modifica'),
            ),
            OutlinedButton.icon(
              key: const Key('event-delete'),
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('Togli'),
            ),
            if (e.local)
              OutlinedButton.icon(
                onPressed: _online,
                icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                label: const Text('Salva anche online'),
              ),
            if (e.local && !e.uid.startsWith('aura-'))
              TextButton(
                onPressed: () async {
                  await widget.calendar.restore(e);
                  widget.onChanged();
                  if (mounted) Navigator.of(context).pop();
                },
                child: const Text('Torna come prima'),
              ),
          ],
        ),
        if (_note case final n?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(n, style: _muted),
          ),
        const SizedBox(height: 10),
        Text(
          'Puoi anche dirlo: "sposta ${e.title} alle 17".',
          style: _muted.copyWith(fontSize: 12),
        ),
      ],
    );
  }

  Widget _editor() {
    final p = widget.palette;
    InputDecoration deco(String hint, IconData icon) => InputDecoration(
      hintText: hint,
      prefixIcon: Icon(icon, size: 18),
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.06),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    );
    Widget chip(String text, VoidCallback onTap, Key key) => InkWell(
      key: key,
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: glassPlate(p),
        child: Text(text, style: const TextStyle(fontSize: 15)),
      ),
    );
    return ListView(
      children: [
        TextField(
          key: const Key('event-field-title'),
          controller: _title,
          autofocus: _event == null,
          style: const TextStyle(fontSize: 20),
          decoration: deco('Titolo', Icons.title),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            chip(_dayText(_start), _pickDay, const Key('event-day')),
            if (!_allDay) ...[
              chip(_hm(_start), () => _pickTime(true), const Key('event-from')),
              const Text('–'),
              chip(_hm(_end), () => _pickTime(false), const Key('event-to')),
            ],
            FilterChip(
              key: const Key('event-allday'),
              label: const Text('Tutto il giorno'),
              selected: _allDay,
              onSelected: (v) => setState(() => _allDay = v),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('event-field-place'),
          controller: _place,
          decoration: deco('Luogo', Icons.place_outlined),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('event-field-notes'),
          controller: _notes,
          minLines: 3,
          maxLines: 8,
          decoration: deco('Note', Icons.notes),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            FilledButton.icon(
              key: const Key('event-save'),
              onPressed: _busy ? null : _save,
              icon: const Icon(Icons.check, size: 18),
              label: const Text('Salva'),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => _event == null
                  ? Navigator.of(context).pop()
                  : setState(() => _editing = false),
              child: const Text('Annulla'),
            ),
          ],
        ),
        if (_note case final n?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(n, style: _muted),
          ),
      ],
    );
  }
}
