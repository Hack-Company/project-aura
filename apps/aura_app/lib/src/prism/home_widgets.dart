/// The home widgets: panels the user turns on and off, orders and places
/// left or right (menu "Widget"). Built-in ones are free; the catalog is
/// ready for more from the store ([AuraWidgetSpec.storeId]).
library;

import 'dart:async';
import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

import '../adapters/media_bridge.dart';
import 'dashboard.dart';
import 'look_palette.dart';
import 'panel_dialogs.dart';
import 'more_panels.dart' show openPcPanel;
import 'player_panel.dart';
import 'panels.dart';
import 'weather_scene.dart';

enum WidgetSide { left, right }

/// One kind of widget.
class AuraWidgetSpec {
  const AuraWidgetSpec({
    required this.id,
    required this.title,
    required this.description,
    required this.icon,
    required this.side,
    required this.build,
    this.storeId,
    this.desktopOnly = false,
    this.pinBottom = false,
    this.open,
  });

  /// The big panel a touch opens (calendar, list, alarms), if any.
  final Future<void> Function(BuildContext context, Dashboard d, LookPalette p)?
  open;

  /// Kept at the bottom of its column (the music, out of the way).
  final bool pinBottom;

  final String id;
  final String title;
  final String description;
  final IconData icon;
  final WidgetSide side;

  /// Null for built-in widgets; the store product for bought ones.
  final String? storeId;

  /// Needs a PC (processor, music on the PC...).
  final bool desktopOnly;
  final Widget Function(BuildContext context, Dashboard d, LookPalette p) build;
}

/// Where each widget is and whether it is on, saved in memory.
class WidgetLayout {
  WidgetLayout({required this.order, required this.off, required this.side});

  final List<String> order;
  final Set<String> off;
  final Map<String, WidgetSide> side;

  static const key = 'widgets:layout';

  static WidgetLayout defaults(List<AuraWidgetSpec> specs) => WidgetLayout(
    order: [for (final s in specs) s.id],
    off: {},
    side: {for (final s in specs) s.id: s.side},
  );

  static Future<WidgetLayout> load(
    MemoryStore store,
    List<AuraWidgetSpec> specs,
  ) async {
    final d = defaults(specs);
    final raw = await store.recall(key);
    if (raw == null) return d;
    try {
      final j = jsonDecode(raw) as Map;
      final order = [for (final e in j['order'] as List) '$e'];
      // New widgets (an update, a purchase) join at the end.
      for (final id in d.order) {
        if (!order.contains(id)) order.add(id);
      }
      final side = {
        ...d.side,
        for (final MapEntry(:key, :value) in (j['side'] as Map).entries)
          '$key': value == 'left' ? WidgetSide.left : WidgetSide.right,
      };
      return WidgetLayout(
        order: order,
        off: {for (final e in j['off'] as List) '$e'},
        side: side,
      );
    } catch (_) {
      return d;
    }
  }

  Future<void> save(MemoryStore store) => store.remember(
    key,
    jsonEncode({
      'order': order,
      'off': off.toList(),
      'side': {for (final e in side.entries) e.key: e.value.name},
    }),
  );

  bool isOn(String id) => !off.contains(id);

  /// The widgets that are on, in order, on [s].
  List<AuraWidgetSpec> shown(List<AuraWidgetSpec> specs, WidgetSide? s) {
    final byId = {for (final x in specs) x.id: x};
    return [
      for (final id in order)
        if (byId[id] != null && isOn(id) && (s == null || side[id] == s))
          byId[id]!,
    ];
  }
}

String _hm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

const _muted = TextStyle(color: Colors.white60, height: 1.4);

const _wd = ['lun', 'mar', 'mer', 'gio', 'ven', 'sab', 'dom'];

/// "domani", or "mar 15/12".
String _day(DateTime t) {
  final now = DateTime.now();
  final d = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  if (d.difference(today).inDays == 1) return 'domani';
  return '${_wd[t.weekday - 1]} ${t.day}/${t.month}';
}

/// "tra 4 min" for a timer.
String _left(DateTime at) {
  final m = at.difference(DateTime.now()).inSeconds;
  if (m < 60) return 'tra ${m < 0 ? 0 : m} s';
  if (m < 3600) return 'tra ${(m / 60).ceil()} min';
  return _hm(at);
}

/// "07:00", or "domani 07:00".
String _when(DateTime at) {
  final now = DateTime.now();
  final same =
      at.year == now.year && at.month == now.month && at.day == now.day;
  return same ? _hm(at) : '${_day(at)} ${_hm(at)}';
}

/// Asks the user's town and saves it for the weather.
Future<void> askTown(BuildContext context, Dashboard d) async {
  final field = TextEditingController(text: d.town ?? '');
  String? error;
  var busy = false;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        Future<void> save() async {
          final name = field.text.trim();
          if (name.isEmpty || busy) return;
          setState(() => busy = true);
          String? out;
          try {
            out = await d.setTown(name);
          } catch (_) {
            out = 'Non riesco a cercare la città ora: controlla la rete.';
          }
          if (!context.mounted) return;
          if (out == null) {
            Navigator.pop(context);
          } else {
            setState(() {
              busy = false;
              error = out;
            });
          }
        }

        return AlertDialog(
          title: const Text('La tua città'),
          content: TextField(
            key: const Key('weather-town-field'),
            controller: field,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              hintText: 'Per esempio Riccione',
              errorText: error,
            ),
            onSubmitted: (_) => save(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annulla'),
            ),
            FilledButton(
              key: const Key('weather-town-save'),
              onPressed: busy ? null : save,
              child: Text(busy ? 'Cerco…' : 'Salva'),
            ),
          ],
        );
      },
    ),
  );
  field.dispose();
}

/// The built-in widgets, in their default order.
List<AuraWidgetSpec> builtInWidgets({required bool desktop}) => [
  AuraWidgetSpec(
    id: 'ora',
    title: 'Ora',
    description: 'Ora e data di oggi.',
    icon: Icons.schedule,
    side: WidgetSide.left,
    build: (c, d, p) =>
        GlassPanel(palette: p, label: 'Ora', child: const ClockText()),
  ),
  AuraWidgetSpec(
    id: 'meteo',
    title: 'Meteo',
    description: 'Tempo di oggi e di domani nella tua città.',
    icon: Icons.wb_sunny_outlined,
    side: WidgetSide.left,
    // No hover hint: the panel just opens the town choice when touched.
    build: (c, d, p) => Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: const Key('weather-town'),
        borderRadius: BorderRadius.circular(18),
        onTap: () => openWeatherPanel(c, d, p),
        child: GlassPanel(
          palette: p,
          label: d.town == null ? 'Meteo' : 'Meteo · ${d.town}',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (d.weatherText != null) WeatherView(text: d.weatherText!),
              if (d.weatherError != null)
                Text(d.weatherError!, style: _muted)
              else if (d.weatherText == null)
                Text(
                  d.town == null
                      ? 'Tocca qui per scegliere la tua città.'
                      : 'Carico il meteo…',
                  style: _muted,
                ),
            ],
          ),
        ),
      ),
    ),
  ),
  AuraWidgetSpec(
    id: 'oggi',
    open: openCalendarPanel,
    title: 'Oggi',
    description: 'I tuoi impegni di oggi dal calendario.',
    icon: Icons.event_note_outlined,
    side: WidgetSide.left,
    build: (c, d, p) => GlassPanel(
      palette: p,
      label: 'Oggi',
      child: d.agenda.isEmpty
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  d.calendar == null
                      ? 'Calendario non disponibile qui.'
                      : !d.calendarLinked
                      ? 'Collega il tuo calendario in '
                            'Impostazioni › Collegamenti.'
                      : d.agendaError ??
                            (d.nextEvent != null
                                ? 'Nessun impegno oggi. Il prossimo:'
                                : 'Nessun impegno oggi.'),
                  style: _muted,
                ),
                if (d.nextEvent case final e?)
                  PanelRow(
                    e.allDay
                        ? _day(e.start)
                        : '${_day(e.start)} ${_hm(e.start)}',
                    e.title,
                  ),
              ],
            )
          : Column(
              children: [
                for (final e in d.agenda.take(5))
                  PanelRow(
                    e.allDay ? 'tutto il giorno' : _hm(e.start),
                    e.title,
                  ),
              ],
            ),
    ),
  ),
  AuraWidgetSpec(
    id: 'sveglie',
    open: openAlarmsPanel,
    title: 'Sveglie e timer',
    description:
        'Timer, sveglie e promemoria in arrivo: te li dico io '
        'quando scadono.',
    icon: Icons.alarm,
    side: WidgetSide.left,
    build: (c, d, p) => GlassPanel(
      palette: p,
      label: 'Sveglie e timer',
      child: d.alarms.isEmpty
          ? const Text(
              'Niente in arrivo. Di\' "timer di 10 minuti" o "svegliami '
              'alle 7".',
              style: _muted,
            )
          : Column(
              children: [
                for (final a in d.alarms.take(4))
                  PanelRow(
                    a.timer ? _left(a.at) : _when(a.at),
                    _alarmLabel(a.text, a.timer),
                  ),
              ],
            ),
    ),
  ),
  AuraWidgetSpec(
    id: 'spesa',
    open: openShoppingPanel,
    title: 'Lista della spesa',
    description:
        'Quello che detti ad Aura ("aggiungi il latte alla spesa"), uguale '
        'sul telefono e sul PC.',
    icon: Icons.shopping_cart_outlined,
    side: WidgetSide.left,
    build: (c, d, p) => GlassPanel(
      palette: p,
      label: 'Lista della spesa',
      child: d.shopping.isEmpty
          ? const Text(
              'Vuota. Di\' "aggiungi il latte alla spesa".',
              style: _muted,
            )
          : ShoppingColumns(items: d.shopping, palette: p),
    ),
  ),
  AuraWidgetSpec(
    id: 'email',
    title: 'Email',
    description: 'Le email non lette più recenti.',
    icon: Icons.mail_outline,
    side: WidgetSide.left,
    build: (c, d, p) => GlassPanel(
      palette: p,
      label: 'Email',
      child: d.unread.isEmpty
          ? Text(
              d.mail == null
                  ? 'Email non disponibile qui.'
                  : 'Nessuna email nuova (o casella da collegare in '
                        'Impostazioni › Collegamenti).',
              style: _muted,
            )
          : Column(
              children: [
                for (final m in d.unread.take(4)) PanelRow(m.from, m.subject),
              ],
            ),
    ),
  ),
  if (desktop)
    AuraWidgetSpec(
      id: 'computer',
      title: 'Computer',
      description: 'Processore, memoria e dove gira il cervello.',
      icon: Icons.memory,
      side: WidgetSide.right,
      open: openPcPanel,
      desktopOnly: true,
      build: (c, d, p) {
        final s = d.sys;
        return GlassPanel(
          palette: p,
          label: 'Computer',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (s != null) ...[
                PanelBar(
                  'Processore ${s.cpu.round()}%',
                  s.cpu / 100,
                  palette: p,
                ),
                if (s.ramTotalGb > 0)
                  PanelBar(
                    'Memoria ${s.ramUsedGb.toStringAsFixed(1).replaceAll('.', ',')} / ${s.ramTotalGb.round()} GB',
                    s.ramPercent / 100,
                    palette: p,
                  ),
              ],
              for (final g in d.gpus)
                PanelBar(
                  '${g.dedicated ? 'Scheda video' : 'Grafica integrata'} '
                  '${g.shortName}: ${g.load.round()}%'
                  '${g.tempC == null ? '' : ' · ${g.tempC} °C'}',
                  g.load / 100,
                  palette: p,
                ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  d.brainLine,
                  style: const TextStyle(fontSize: 12, color: Colors.white60),
                ),
              ),
            ],
          ),
        );
      },
    ),
  AuraWidgetSpec(
    id: 'riposo',
    title: 'Mentre riposavo',
    description: 'Cosa ha imparato Aura mentre il PC era libero.',
    icon: Icons.auto_awesome_outlined,
    side: WidgetSide.right,
    build: (c, d, p) => GlassPanel(
      palette: p,
      label: 'Mentre riposavo',
      child: d.rested.isEmpty
          ? const Text(
              'Ancora niente: lavoro su me stessa quando il PC è libero.',
              style: _muted,
            )
          : Column(children: [for (final (a, b) in d.rested) PanelRow(a, b)]),
    ),
  ),
  if (desktop)
    AuraWidgetSpec(
      id: 'musica',
      title: 'In riproduzione',
      description: 'Musica o video in riproduzione sul PC.',
      icon: Icons.music_note_outlined,
      side: WidgetSide.right,
      desktopOnly: true,
      pinBottom: true,
      open: openPlayerPanel,
      build: (c, d, p) => GlassPanel(
        palette: p,
        label: d.session == null
            ? 'In riproduzione'
            : 'In riproduzione · ${d.session!.player}',
        child: d.session != null
            ? _playingRow(d, d.session!, p)
            : Text(
                d.playing ?? 'Niente in riproduzione. Tocca per il lettore.',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: d.playing == null ? _muted : null,
              ),
      ),
    ),
];

/// What plays, in the home panel: title, artist and play/pause.
Widget _playingRow(Dashboard d, MediaSession s, LookPalette p) => Row(
  children: [
    Icon(
      s.playing ? Icons.graphic_eq : Icons.pause_circle_outline,
      color: p.a,
      size: 26,
    ),
    const SizedBox(width: 10),
    Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.title.isEmpty ? 'Senza titolo' : s.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (s.artist.isNotEmpty)
            Text(
              s.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _muted,
            ),
        ],
      ),
    ),
    IconButton(
      tooltip: s.playing ? 'Pausa' : 'Riproduci',
      onPressed: () async {
        await d.media?.control(s.app, 'toggle');
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await d.refresh('musica');
      },
      icon: Icon(s.playing ? Icons.pause : Icons.play_arrow),
    ),
  ],
);

/// Time and date, redrawn once a minute (nothing in between).
class ClockText extends StatefulWidget {
  const ClockText({super.key});
  @override
  State<ClockText> createState() => _ClockTextState();
}

class _ClockTextState extends State<ClockText> {
  Timer? _t;
  DateTime _now = DateTime.now();

  static const _days = [
    'lunedì', 'martedì', 'mercoledì', 'giovedì', 'venerdì', 'sabato', //
    'domenica',
  ];
  static const _months = [
    'gennaio', 'febbraio', 'marzo', 'aprile', 'maggio', 'giugno', 'luglio', //
    'agosto', 'settembre', 'ottobre', 'novembre', 'dicembre',
  ];

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  void _schedule() {
    final now = DateTime.now();
    _t = Timer(Duration(seconds: 60 - now.second), () {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _schedule();
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        _hm(_now),
        style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w200),
      ),
      Text(
        '${_days[_now.weekday - 1]} ${_now.day} ${_months[_now.month - 1]}',
        style: _muted,
      ),
    ],
  );
}

/// What a pending alarm is for. Timers store the sentence said when they
/// end ("Il timer della pasta è finito."): the widget shows "Timer della
/// pasta" instead.
String _alarmLabel(String text, bool timer) {
  if (!timer) return text.isEmpty ? 'Promemoria' : text;
  final m = RegExp(r'^Il timer (.+) è finito\.?$').firstMatch(text.trim());
  final what = m?.group(1)?.trim() ?? '';
  return what.isEmpty || RegExp(r'^(tempo|timer)$').hasMatch(what)
      ? 'Timer'
      : 'Timer $what';
}
