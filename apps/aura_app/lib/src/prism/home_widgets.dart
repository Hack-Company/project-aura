/// The home widgets: panels the user turns on and off, orders and places
/// left or right (menu "Widget"). Built-in ones are free; the catalog is
/// ready for more from the store ([AuraWidgetSpec.storeId]).
library;

import 'dart:async';
import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

import 'dashboard.dart';
import 'look_palette.dart';
import 'panels.dart';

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
  });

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
    build: (c, d, p) => GlassPanel(
      palette: p,
      label: d.town == null ? 'Meteo' : 'Meteo · ${d.town}',
      child: d.weatherText == null
          ? const Text(
              'Dimmi in che città sei, o impostala in Collegamenti.',
              style: _muted,
            )
          : Text(d.weatherText!, style: const TextStyle(height: 1.4)),
    ),
  ),
  AuraWidgetSpec(
    id: 'oggi',
    title: 'Oggi',
    description: 'I tuoi impegni di oggi dal calendario.',
    icon: Icons.event_note_outlined,
    side: WidgetSide.left,
    build: (c, d, p) => GlassPanel(
      palette: p,
      label: 'Oggi',
      child: d.agenda.isEmpty
          ? Text(
              d.calendar == null
                  ? 'Calendario non disponibile qui.'
                  : 'Nessun impegno oggi (o calendario da collegare in '
                        'Impostazioni › Collegamenti).',
              style: _muted,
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
      build: (c, d, p) => GlassPanel(
        palette: p,
        label: 'In riproduzione',
        child: Text(
          d.playing ?? 'Niente in riproduzione.',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: d.playing == null ? _muted : null,
        ),
      ),
    ),
];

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
