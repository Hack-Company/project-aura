/// The glass panels of the newer features (notes, focus, PC monitor...),
/// opened from the command palette, from a home widget or by Aura.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:aura_core/aura_core.dart'
    show
        ClipboardHistory,
        DocChunk,
        DocIndex,
        LifeKit,
        Pomodoro,
        QuickNote,
        QuickNotes;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../adapters/ics_calendar.dart';
import '../adapters/dictation_key.dart';
import '../adapters/pc_tools.dart';
import '../adapters/screen_text.dart';
import '../adapters/sys_load_stub.dart'
    if (dart.library.ffi) '../adapters/sys_load.dart';
import '../adapters/live_subtitles.dart';
import '../adapters/routines.dart';
import '../features/auto_backup.dart';
import '../features/wellbeing.dart';
import '../adapters/thermal.dart';
import '../adapters/weather.dart';
import 'command_palette.dart';
import 'dashboard.dart';
import 'look_palette.dart';
import 'panel_dialogs.dart' show glassPlate, openGlassPanel;

const _muted = TextStyle(color: Colors.white60);

/// The palette entries for these panels.
List<PaletteEntry> morePanels(
  BuildContext context,
  Dashboard d,
  LookPalette p,
) => [
  if (d.notes != null)
    PaletteEntry(
      title: 'Note rapide',
      subtitle: 'Scrivi, cerca e fissa le tue note',
      icon: Icons.sticky_note_2_outlined,
      keywords: 'appunti annota promemoria',
      group: 'Pannelli',
      run: () => unawaited(openNotesPanel(context, d, p)),
    ),
  PaletteEntry(
    title: 'Riepilogo della sera',
    subtitle: 'Com\'è andata oggi, cosa resta, domani e il meteo',
    icon: Icons.nights_stay_outlined,
    keywords: 'giornata domani diario serata',
    group: 'Pannelli',
    run: () => unawaited(openEveningPanel(context, d, p)),
  ),
  if (d.pc != null)
    PaletteEntry(
      title: 'Monitor del PC',
      subtitle: 'Processore, memoria, scheda video, temperature, batteria',
      icon: Icons.memory,
      keywords: 'temperatura ventole calore cpu gpu ram batteria computer',
      group: 'Pannelli',
      run: () => unawaited(openPcPanel(context, d, p)),
    ),
  if (d.clipboard != null)
    PaletteEntry(
      title: 'Appunti copiati',
      subtitle: 'Cronologia di ciò che hai copiato, con ricerca e voci fissate',
      icon: Icons.content_paste,
      keywords: 'clipboard copia incolla ctrl+c cronologia',
      group: 'Pannelli',
      run: () => unawaited(openClipboardPanel(context, d, p)),
    ),
  if (d.pc != null)
    PaletteEntry(
      title: 'Cerca nei miei file',
      subtitle: 'Per nome, tipo, data e dentro il testo dei documenti',
      icon: Icons.manage_search,
      keywords: 'trova file documenti pdf cartelle',
      group: 'Pannelli',
      run: () => unawaited(openFilesPanel(context, d, p)),
    ),
  if (d.pc != null && Ocr.supported)
    PaletteEntry(
      title: 'Lettura dello schermo',
      subtitle: 'Il testo che hai sullo schermo: copialo, traducilo, salvalo',
      icon: Icons.document_scanner_outlined,
      keywords: 'ocr leggi testo schermata cosa scritto',
      group: 'Pannelli',
      run: () => unawaited(openScreenPanel(context, d, p)),
    ),
  if (d.dictation != null)
    PaletteEntry(
      title: 'Dettatura ovunque',
      subtitle: 'Tieni premuto un tasto e detta in qualsiasi programma',
      icon: Icons.keyboard_voice_outlined,
      keywords: 'scrivi detta voce tastiera microfono',
      group: 'Pannelli',
      run: () => unawaited(openDictationPanel(context, d, p)),
    ),
  if (d.subtitles != null)
    PaletteEntry(
      title: 'Sottotitoli dal vivo',
      subtitle: 'Traduce video e chiamate con i sottotitoli sopra lo schermo',
      icon: Icons.closed_caption_outlined,
      keywords: 'traduttore traduci video film chiamata inglese lingua',
      group: 'Pannelli',
      run: () => unawaited(openSubtitlesPanel(context, d, p)),
    ),
  if (d.routines != null)
    PaletteEntry(
      title: 'Routine',
      subtitle: 'Più azioni con una frase, anche a un orario',
      icon: Icons.auto_awesome_motion_outlined,
      keywords: 'modalità lavoro mattina sera automatico sequenza',
      group: 'Pannelli',
      run: () => unawaited(openRoutinesPanel(context, d, p)),
    ),
  if (d.pc != null)
    PaletteEntry(
      title: 'Notizie',
      subtitle: 'Le principali e quelle sui tuoi temi',
      icon: Icons.newspaper,
      keywords: 'news giornale attualità titoli notiziario',
      group: 'Pannelli',
      run: () => unawaited(openNewsPanel(context, d, p)),
    ),
  if (d.life != null)
    PaletteEntry(
      title: 'Pacchi in arrivo',
      subtitle: 'Le spedizioni che segui e a che punto sono',
      icon: Icons.local_shipping_outlined,
      keywords: 'spedizione corriere tracking amazon consegna ordine',
      group: 'Pannelli',
      run: () => unawaited(openParcelsPanel(context, d, p)),
    ),
  if (d.life != null)
    PaletteEntry(
      title: 'Finanze',
      subtitle: 'Spese del mese, abbonamenti e bollette',
      icon: Icons.account_balance_wallet_outlined,
      keywords: 'soldi spese abbonamenti bollette pagamenti budget conti',
      group: 'Pannelli',
      run: () => unawaited(openFinancesPanel(context, d, p)),
    ),
  if (d.wellbeing != null)
    PaletteEntry(
      title: 'Benessere',
      subtitle: 'Occhi, acqua, postura e tempo allo schermo',
      icon: Icons.spa_outlined,
      keywords: 'salute pausa occhi acqua bere postura schiena schermo',
      group: 'Pannelli',
      run: () => unawaited(openWellbeingPanel(context, d, p)),
    ),
  if (d.backup != null)
    PaletteEntry(
      title: 'Backup della memoria',
      subtitle: 'Cifrato, automatico, da rimettere quando serve',
      icon: Icons.shield_outlined,
      keywords: 'backup copia sicurezza ripristina memoria cifrato',
      group: 'Pannelli',
      run: () => unawaited(openBackupPanel(context, d, p)),
    ),
  if (d.pomodoro != null)
    PaletteEntry(
      title: 'Focus',
      subtitle: 'Pomodoro, distrazioni via, musica di concentrazione',
      icon: Icons.center_focus_strong,
      keywords: 'concentrazione pomodoro studio lavoro non disturbare',
      group: 'Pannelli',
      run: () => unawaited(openFocusPanel(context, d, p)),
    ),
  if (d.life != null)
    PaletteEntry(
      title: 'Luoghi e promemoria',
      subtitle: 'Ricordami quando arrivo a casa (rete Wi-Fi)',
      icon: Icons.place_outlined,
      keywords: 'posizione casa lavoro wifi arrivo esco',
      group: 'Pannelli',
      run: () => unawaited(openPlacesPanel(context, d, p)),
    ),
];

InputDecoration glassField(String hint, {IconData? icon}) => InputDecoration(
  isDense: true,
  hintText: hint,
  prefixIcon: icon == null ? null : Icon(icon, size: 18),
  filled: true,
  fillColor: Colors.white.withValues(alpha: 0.07),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide.none,
  ),
);

String _when(DateTime at, DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  final time = '${two(at.hour)}:${two(at.minute)}';
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(at.year, at.month, at.day)).inDays;
  return switch (days) {
    0 => 'oggi $time',
    1 => 'ieri $time',
    _ => '${two(at.day)}/${two(at.month)}/${at.year % 100}',
  };
}

// ---- Quick notes ----------------------------------------------------------

Future<void> openNotesPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Note rapide',
      icon: Icons.sticky_note_2_outlined,
      maxWidth: 940,
      maxHeight: 720,
      child: (_) => NotesPanel(notes: d.notes!, palette: p),
    );

class NotesPanel extends StatefulWidget {
  const NotesPanel({super.key, required this.notes, required this.palette});
  final QuickNotes notes;
  final LookPalette palette;

  @override
  State<NotesPanel> createState() => _NotesPanelState();
}

class _NotesPanelState extends State<NotesPanel> {
  final _write = TextEditingController();
  final _find = TextEditingController();
  List<QuickNote> _notes = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _write.dispose();
    _find.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final q = _find.text.trim();
    final l = q.isEmpty
        ? await widget.notes.all()
        : await widget.notes.search(q);
    if (mounted) setState(() => _notes = l);
  }

  Future<void> _add() async {
    final t = _write.text;
    _write.clear();
    await widget.notes.add(t);
    await _load();
  }

  Future<void> _edit(QuickNote n) async {
    final c = TextEditingController(text: n.text);
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Modifica nota'),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: c,
            autofocus: true,
            minLines: 3,
            maxLines: 10,
          ),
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
    if (text == null) return;
    await widget.notes.update(n.id, text: text);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final now = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              flex: 3,
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    control: true,
                  ): _add,
                },
                child: TextField(
                  key: const Key('notes-write'),
                  controller: _write,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.done,
                  decoration: glassField(
                    'Scrivi una nota (Invio per salvare)',
                    icon: Icons.edit_note,
                  ),
                  onSubmitted: (_) => _add(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              key: const Key('notes-add'),
              onPressed: _add,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Aggiungi'),
            ),
            const SizedBox(width: 16),
            Expanded(
              flex: 2,
              child: TextField(
                key: const Key('notes-find'),
                controller: _find,
                decoration: glassField('Cerca', icon: Icons.search),
                onChanged: (_) => _load(),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Puoi anche dirlo ad Aura: "annota che…", "cosa avevo annotato su…".',
          style: _muted.copyWith(fontSize: 12),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _notes.isEmpty
              ? Center(
                  child: Text(
                    _find.text.isEmpty
                        ? 'Nessuna nota.'
                        : 'Nessuna nota trovata.',
                    style: _muted,
                  ),
                )
              : LayoutBuilder(
                  builder: (context, box) {
                    final cols = (box.maxWidth / 280).floor().clamp(1, 3);
                    return GridView.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        mainAxisExtent: 150,
                      ),
                      itemCount: _notes.length,
                      itemBuilder: (context, i) {
                        final n = _notes[i];
                        return Material(
                          type: MaterialType.transparency,
                          child: Ink(
                            key: Key('note-$i'),
                            decoration: glassPlate(p, on: n.pinned),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => _edit(n),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(12, 8, 4, 6),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        n.text,
                                        overflow: TextOverflow.fade,
                                      ),
                                    ),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            _when(n.at, now),
                                            style: _muted.copyWith(
                                              fontSize: 11,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: n.pinned
                                              ? 'Sblocca'
                                              : 'Fissa in alto',
                                          visualDensity: VisualDensity.compact,
                                          iconSize: 18,
                                          color: n.pinned ? p.a : null,
                                          onPressed: () async {
                                            await widget.notes.update(
                                              n.id,
                                              pinned: !n.pinned,
                                            );
                                            await _load();
                                          },
                                          icon: Icon(
                                            n.pinned
                                                ? Icons.push_pin
                                                : Icons.push_pin_outlined,
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Copia',
                                          visualDensity: VisualDensity.compact,
                                          iconSize: 18,
                                          onPressed: () => Clipboard.setData(
                                            ClipboardData(text: n.text),
                                          ),
                                          icon: const Icon(Icons.copy),
                                        ),
                                        IconButton(
                                          tooltip: 'Elimina',
                                          visualDensity: VisualDensity.compact,
                                          iconSize: 18,
                                          onPressed: () async {
                                            await widget.notes.remove(n.id);
                                            await _load();
                                          },
                                          icon: const Icon(
                                            Icons.delete_outline,
                                          ),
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
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// ---- Places (reminders on arrival, Wi-Fi networks) -------------------------

Future<void> openPlacesPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Luoghi e promemoria',
      icon: Icons.place_outlined,
      maxWidth: 900,
      maxHeight: 640,
      child: (_) => PlacesPanel(life: d.life!, palette: p),
    );

class PlacesPanel extends StatefulWidget {
  const PlacesPanel({super.key, required this.life, required this.palette});
  final LifeKit life;
  final LookPalette palette;

  @override
  State<PlacesPanel> createState() => _PlacesPanelState();
}

class _PlacesPanelState extends State<PlacesPanel> {
  String? _net;
  Map<String, String> _places = const {};
  List<({String place, String text, bool leave})> _items = const [];
  final _text = TextEditingController();
  final _name = TextEditingController();
  String? _place;
  bool _leave = false;
  String? _note;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final l = widget.life;
    final net = await l.currentWifi?.call();
    final places = await l.wifiPlaces();
    final items = await l.placeReminders();
    if (!mounted) return;
    setState(() {
      _net = net;
      _places = places;
      _items = items;
      if (_place == null || !places.containsKey(_place)) {
        _place = places.keys.firstOrNull;
      }
    });
  }

  Future<void> _tie(String place) async {
    if (place.trim().isEmpty) return;
    final r = await widget.life.setWifiPlace(place, _net);
    _name.clear();
    setState(() => _note = r);
    await _load();
  }

  Future<void> _add() async {
    final place = _place;
    if (place == null || _text.text.trim().isEmpty) return;
    final r = await widget.life.addPlaceReminder(
      place,
      _text.text.trim(),
      _leave,
    );
    _text.clear();
    setState(() => _note = r);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final here = _places.entries
        .where((e) => e.value == _net)
        .map((e) => e.key)
        .firstOrNull;
    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: glassPlate(p, on: here != null),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(_net == null ? Icons.wifi_off : Icons.wifi, color: p.a),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _net == null ? 'Nessuna rete Wi-Fi' : _net!,
                      key: const Key('places-net'),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                here != null
                    ? 'Sei a: $here'
                    : _net == null
                    ? 'Il PC riconosce i luoghi dalla rete Wi-Fi.'
                    : 'Questa rete è…',
                style: _muted,
              ),
              if (_net != null && here == null) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final s in const [
                      'casa',
                      'lavoro',
                      'scuola',
                      'palestra',
                    ])
                      ActionChip(
                        key: Key('places-tie-$s'),
                        label: Text(s),
                        onPressed: () => _tie(s),
                      ),
                    SizedBox(
                      width: 140,
                      child: TextField(
                        controller: _name,
                        decoration: glassField('altro…'),
                        onSubmitted: _tie,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'LUOGHI CONOSCIUTI',
          style: TextStyle(
            fontSize: 10.5,
            letterSpacing: 2.5,
            color: Colors.white54,
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: _places.isEmpty
              ? const Text('Ancora nessuno.', style: _muted)
              : ListView(
                  children: [
                    for (final e in _places.entries)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          e.key == 'casa'
                              ? Icons.home_outlined
                              : Icons.place_outlined,
                          color: e.value == _net ? p.a : null,
                        ),
                        title: Text(e.key),
                        subtitle: Text('Wi-Fi: ${e.value}', style: _muted),
                        trailing: IconButton(
                          tooltip: 'Dimentica',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () async {
                            await widget.life.removeWifiPlace(e.key);
                            await _load();
                          },
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
    final right = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'NUOVO PROMEMORIA',
          style: TextStyle(
            fontSize: 10.5,
            letterSpacing: 2.5,
            color: Colors.white54,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('places-text'),
          controller: _text,
          decoration: glassField(
            'Cosa ricordarti',
            icon: Icons.notifications_none,
          ),
          onSubmitted: (_) => _add(),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Arrivo a')),
                ButtonSegment(value: true, label: Text('Esco da')),
              ],
              selected: {_leave},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _leave = s.first),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButton<String>(
                isExpanded: true,
                value: _place,
                hint: const Text('scegli il luogo'),
                items: [
                  for (final k in _places.keys)
                    DropdownMenuItem(value: k, child: Text(k)),
                ],
                onChanged: (v) => setState(() => _place = v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('places-add'),
          onPressed: _place == null ? null : _add,
          child: const Text('Ricordamelo'),
        ),
        if (_note case final n?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(n, style: _muted.copyWith(fontSize: 12.5)),
          ),
        const SizedBox(height: 12),
        const Text(
          'IN ATTESA',
          style: TextStyle(
            fontSize: 10.5,
            letterSpacing: 2.5,
            color: Colors.white54,
          ),
        ),
        Expanded(
          child: _items.isEmpty
              ? const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Nessun promemoria. Puoi anche dire: "quando arrivo a casa '
                    'ricordami di…".',
                    style: _muted,
                  ),
                )
              : ListView(
                  children: [
                    for (final (i, r) in _items.indexed)
                      ListTile(
                        key: Key('places-item-$i'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          r.leave ? Icons.logout : Icons.login,
                          color: p.a,
                        ),
                        title: Text(r.text),
                        subtitle: Text(
                          '${r.leave ? 'quando esci da' : 'quando arrivi a'} ${r.place}',
                          style: _muted,
                        ),
                        trailing: IconButton(
                          tooltip: 'Elimina',
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () async {
                            await widget.life.removePlaceReminder(i);
                            await _load();
                          },
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 640
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: left),
                const SizedBox(width: 20),
                Expanded(child: right),
              ],
            )
          : Column(
              children: [
                Expanded(child: left),
                Expanded(child: right),
              ],
            ),
    );
  }
}

// ---- Focus (Pomodoro, distractions away, focus music) ----------------------

Future<void> openFocusPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Focus',
      icon: Icons.center_focus_strong,
      maxWidth: 860,
      maxHeight: 600,
      child: (_) => FocusPanel(dashboard: d, palette: p),
    );

/// Opens a link or app address with Windows (Spotify, settings...).
Future<void> openWithWindows(String uri) async {
  if (!Platform.isWindows) return;
  await Process.start('rundll32', ['url.dll,FileProtocolHandler', uri]);
}

class FocusPanel extends StatefulWidget {
  const FocusPanel({super.key, required this.dashboard, required this.palette});
  final Dashboard dashboard;
  final LookPalette palette;

  @override
  State<FocusPanel> createState() => _FocusPanelState();
}

class _FocusPanelState extends State<FocusPanel> {
  ({bool rest, int round, int rounds, Duration left, Duration length})? _now;
  int _work = 25, _rest = 5, _rounds = 4;
  bool _shield = true, _music = false;
  Timer? _tick;
  String? _note;

  Pomodoro get _pomodoro => widget.dashboard.pomodoro!;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _load());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final c = await _pomodoro.current();
    if (mounted) setState(() => _now = c);
  }

  Future<void> _start() async {
    await _pomodoro.start(work: _work, rest: _rest, rounds: _rounds);
    final total = _work * _rounds + _rest * (_rounds - 1);
    if (_shield) await widget.dashboard.setFocus?.call(total);
    if (_music) await _playMusic();
    await _load();
  }

  Future<void> _stop() async {
    await _pomodoro.stop();
    if (widget.dashboard.focusUntil?.call() != null) {
      await widget.dashboard.setFocus?.call(0);
    }
    await _load();
  }

  /// Focus music: through the linked Spotify when there is one, otherwise
  /// the Spotify app opens on a search.
  Future<void> _playMusic() async {
    final s = widget.dashboard.spotify;
    if (s != null && await s.linked) {
      final found = await s.search('deep focus');
      final pick =
          found.where((i) => i.uri.contains('playlist')).firstOrNull ??
          found.firstOrNull;
      if (pick != null) {
        final why = await s.play(pick.uri);
        if (why == null) return;
        if (mounted) setState(() => _note = why);
      }
    }
    await openWithWindows('spotify:search:deep%20focus');
  }

  String _mmss(Duration d) =>
      '${d.inMinutes.toString().padLeft(2, '0')}:'
      '${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  Widget _chips(
    String label,
    List<int> values,
    int value,
    void Function(int) set, {
    String unit = ' min',
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: _muted.copyWith(fontSize: 12)),
      const SizedBox(height: 4),
      Wrap(
        spacing: 6,
        children: [
          for (final v in values)
            ChoiceChip(
              label: Text('$v$unit'),
              selected: v == value,
              onSelected: (_) => setState(() => set(v)),
            ),
        ],
      ),
      const SizedBox(height: 10),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final n = _now;
    final running = n != null;
    final progress = running
        ? 1 - n.left.inMilliseconds / n.length.inMilliseconds.clamp(1, 1 << 40)
        : 0.0;
    final dial = AspectRatio(
      aspectRatio: 1,
      child: CustomPaint(
        painter: _RingPainter(
          progress.toDouble(),
          running && n.rest ? p.b : p.a,
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                running ? (n.rest ? 'PAUSA' : 'CONCENTRAZIONE') : 'PRONTO',
                style: const TextStyle(
                  fontSize: 11,
                  letterSpacing: 3,
                  color: Colors.white60,
                ),
              ),
              Text(
                running ? _mmss(n.left) : _mmss(Duration(minutes: _work)),
                key: const Key('focus-time'),
                style: const TextStyle(
                  fontSize: 54,
                  fontWeight: FontWeight.w300,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                running
                    ? 'blocco ${n.round} di ${n.rounds}'
                    : '$_rounds blocchi',
                style: _muted,
              ),
            ],
          ),
        ),
      ),
    );
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!running) ...[
          _chips(
            'Concentrazione',
            const [15, 25, 45, 50],
            _work,
            (v) => _work = v,
          ),
          _chips('Pausa', const [5, 10, 15], _rest, (v) => _rest = v),
          _chips(
            'Blocchi',
            const [1, 2, 3, 4],
            _rounds,
            (v) => _rounds = v,
            unit: '',
          ),
          if (widget.dashboard.setFocus != null)
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _shield,
              onChanged: (v) => setState(() => _shield = v),
              title: const Text('Metti da parte le distrazioni'),
              subtitle: const Text(
                'Social, video e giochi si chiudono in secondo piano; Aura '
                'resta zitta fino alla fine.',
                style: _muted,
              ),
            ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: _music,
            onChanged: (v) => setState(() => _music = v),
            title: const Text('Musica di concentrazione'),
            subtitle: const Text('Da Spotify', style: _muted),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const Key('focus-start'),
            onPressed: _start,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Inizia'),
          ),
        ] else ...[
          Text(
            n.rest
                ? 'Alzati, guarda lontano, bevi un bicchiere d\'acqua.'
                : 'Una cosa sola. Ti avviso io quando è ora di staccare.',
            style: const TextStyle(fontSize: 16),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _playMusic,
            icon: const Icon(Icons.music_note),
            label: const Text('Musica di concentrazione'),
          ),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            key: const Key('focus-stop'),
            onPressed: _stop,
            icon: const Icon(Icons.stop),
            label: const Text('Ferma'),
          ),
        ],
        const SizedBox(height: 10),
        TextButton.icon(
          onPressed: () => openWithWindows('ms-settings:notifications'),
          icon: const Icon(Icons.notifications_paused_outlined, size: 18),
          label: const Text('Non disturbare di Windows'),
        ),
        if (_note case final t?) Text(t, style: _muted.copyWith(fontSize: 12)),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 640
          ? Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: dial,
                  ),
                ),
                const SizedBox(width: 20),
                SizedBox(
                  width: 340,
                  child: SingleChildScrollView(child: controls),
                ),
              ],
            )
          : SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(height: 280, child: dial),
                  controls,
                ],
              ),
            ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.progress, this.color);
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 14;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..color = Colors.white.withValues(alpha: 0.08),
    );
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawArc(
      rect,
      -math.pi / 2,
      2 * math.pi * progress.clamp(0, 1),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          startAngle: -math.pi / 2,
          endAngle: 3 * math.pi / 2,
          colors: [color.withValues(alpha: 0.4), color],
          transform: const GradientRotation(-math.pi / 2),
        ).createShader(rect)
        ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 3),
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.color != color;
}

// ---- Evening summary --------------------------------------------------------

Future<void> openEveningPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Riepilogo della sera',
      icon: Icons.nights_stay_outlined,
      maxWidth: 940,
      maxHeight: 700,
      child: (_) => EveningPanel(dashboard: d, palette: p),
    );

class EveningPanel extends StatefulWidget {
  const EveningPanel({
    super.key,
    required this.dashboard,
    required this.palette,
  });
  final Dashboard dashboard;
  final LookPalette palette;

  @override
  State<EveningPanel> createState() => _EveningPanelState();
}

class _EveningPanelState extends State<EveningPanel> {
  List<CalendarEvent> _today = const [], _tomorrow = const [];
  DayCast? _weather;
  List<String> _pending = const [], _facts = const [], _notes = const [];
  String? _diary;
  bool _loading = true;
  final _write = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _write.dispose();
    super.dispose();
  }

  Future<T?> _safe<T>(Future<T>? f) async {
    if (f == null) return null;
    try {
      return await f.timeout(const Duration(seconds: 12));
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    final d = widget.dashboard;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final after = today.add(const Duration(days: 2));
    final results = await Future.wait<Object?>([
      _safe(d.calendar?.events(today, tomorrow)),
      _safe(d.calendar?.events(tomorrow, after)),
      _safe<Object?>(d.weather?.outlook()),
      _safe(d.pendingReminders?.call()),
      _safe(d.life?.eveningFacts()),
      _safe(d.notes?.all()),
      _safe<Object?>(d.diary?.read(now)),
    ]);
    if (!mounted) return;
    final outlook = results[2] as WeatherOutlook?;
    final pending =
        results[3]
            as List<({String key, DateTime at, String text, bool timer})>?;
    setState(() {
      _loading = false;
      _today = (results[0] as List<CalendarEvent>?) ?? const [];
      _tomorrow = (results[1] as List<CalendarEvent>?) ?? const [];
      _weather = outlook?.days
          .where(
            (x) =>
                x.day.year == tomorrow.year &&
                x.day.month == tomorrow.month &&
                x.day.day == tomorrow.day,
          )
          .firstOrNull;
      _pending = [
        for (final r in pending ?? const [])
          if (r.at.isBefore(after))
            '${_hm(r.at)}${r.at.isBefore(tomorrow) ? '' : ' (domani)'} · ${r.text}',
      ];
      _facts = (results[4] as List<String>?) ?? const [];
      _notes = [
        for (final n in (results[5] as List<QuickNote>?) ?? const <QuickNote>[])
          if (!n.at.isBefore(today)) n.text,
      ];
      _diary = results[6] as String?;
    });
  }

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget _section(
    String title,
    IconData icon,
    List<String> lines,
    String empty,
  ) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
    decoration: glassPlate(widget.palette),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: widget.palette.a),
            const SizedBox(width: 8),
            Text(
              title.toUpperCase(),
              style: const TextStyle(
                fontSize: 10.5,
                letterSpacing: 2.2,
                color: Colors.white70,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (lines.isEmpty)
          Text(empty, style: _muted)
        else
          for (final l in lines.take(8))
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(l, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
      ],
    ),
  );

  String _event(CalendarEvent e) => e.allDay
      ? 'tutto il giorno · ${e.title}'
      : '${_hm(e.start)} · ${e.title}';

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final d = widget.dashboard;
    if (_loading) return const Center(child: CircularProgressIndicator());
    final w = _weather;
    final left = ListView(
      children: [
        _section('Oggi', Icons.today, [
          for (final e in _today) _event(e),
          ..._notes.map((n) => 'nota · $n'),
        ], 'Nessun impegno in agenda oggi.'),
        _section('Ancora in sospeso', Icons.pending_actions, [
          ..._pending,
          ..._facts,
        ], 'Niente in sospeso. Serata libera.'),
      ],
    );
    final right = ListView(
      children: [
        _section('Domani', Icons.event, [
          for (final e in _tomorrow) _event(e),
        ], 'Domani l\'agenda è vuota.'),
        if (w != null)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: glassPlate(p),
            child: Row(
              children: [
                Icon(Icons.wb_twilight, color: p.a),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Meteo di domani: ${Weather.wmo(w.code)}, '
                    '${w.min.round()}–${w.max.round()}°'
                    '${w.rain >= 30 ? ', pioggia ${w.rain}%' : ''}',
                    key: const Key('evening-weather'),
                  ),
                ),
              ],
            ),
          ),
        if (d.diary != null)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: glassPlate(p),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Com\'è andata oggi?',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                if (_diary != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      _diary!,
                      style: _muted,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('evening-diary'),
                  controller: _write,
                  minLines: 2,
                  maxLines: 4,
                  decoration: glassField('Due righe per il diario'),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(
                    key: const Key('evening-diary-save'),
                    onPressed: () async {
                      if (_write.text.trim().isEmpty) return;
                      await d.diary!.write(_write.text);
                      _write.clear();
                      await _load();
                    },
                    child: const Text('Salva nel diario'),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => box.maxWidth >= 640
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: left),
                      const SizedBox(width: 14),
                      Expanded(child: right),
                    ],
                  )
                : ListView(
                    children: [
                      SizedBox(height: 400, child: left),
                      SizedBox(height: 500, child: right),
                    ],
                  ),
          ),
        ),
        if (d.ask != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                unawaited(
                  d.ask!(
                    'Fammi il riepilogo della sera, con il meteo di domani',
                  ),
                );
              },
              icon: const Icon(Icons.record_voice_over_outlined, size: 18),
              label: const Text('Dimmelo a voce'),
            ),
          ),
      ],
    );
  }
}

// ---- PC monitor ---------------------------------------------------------------

Future<void> openPcPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Monitor del PC',
      icon: Icons.memory,
      maxWidth: 980,
      maxHeight: 680,
      child: (_) => PcPanel(dashboard: d, palette: p),
    );

class PcPanel extends StatefulWidget {
  const PcPanel({
    super.key,
    required this.dashboard,
    required this.palette,
    this.readHeat = ThermalReading.read,
  });
  final Dashboard dashboard;
  final LookPalette palette;
  final Future<ThermalReading?> Function() readHeat;

  @override
  State<PcPanel> createState() => _PcPanelState();
}

class _PcPanelState extends State<PcPanel> {
  final _cpu = <double>[], _ram = <double>[], _gpu = <double>[];
  ThermalReading? _heat;
  Timer? _tick;
  String? _check;
  bool _checking = false;
  SysSample? _lastSample;

  @override
  void initState() {
    super.initState();
    widget.dashboard.addListener(_sample);
    _sample();
    unawaited(_readHeat());
    _tick = Timer.periodic(const Duration(seconds: 60), (_) => _readHeat());
  }

  @override
  void dispose() {
    widget.dashboard.removeListener(_sample);
    _tick?.cancel();
    super.dispose();
  }

  static void _push(List<double> l, double v) {
    l.add(v);
    if (l.length > 60) l.removeAt(0);
  }

  void _sample() {
    final d = widget.dashboard;
    final s = d.sys;
    if (s == null || identical(s, _lastSample)) return;
    _lastSample = s;
    _push(_cpu, s.cpu);
    _push(_ram, s.ramPercent);
    final g = d.gpus.firstOrNull;
    if (g != null) _push(_gpu, g.load);
    if (mounted) setState(() {});
  }

  Future<void> _readHeat() async {
    final h = await widget.readHeat();
    if (mounted) setState(() => _heat = h ?? widget.dashboard.thermal);
  }

  Future<void> _runCheck() async {
    final pc = widget.dashboard.pc;
    if (pc == null) return;
    setState(() => _checking = true);
    try {
      final s = await pc.status();
      if (mounted) setState(() => _check = s.text);
    } catch (e) {
      if (mounted) setState(() => _check = 'Controllo non riuscito: $e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  static const _cool = Color(0xFF5EE7FF),
      _warm = Color(0xFFFFB454),
      _hot = Color(0xFFFF5C7A);

  static Color _heatColor(double c) => c >= 90
      ? _hot
      : c >= 75
      ? Color.lerp(_warm, _hot, (c - 75) / 15)!
      : Color.lerp(_cool, _warm, ((c - 40) / 35).clamp(0, 1))!;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final d = widget.dashboard;
    final s = d.sys;
    final h = _heat;
    final gpu = d.gpus.firstOrNull;
    final cards = <Widget>[
      if (s != null)
        _MetricCard(
          key: const Key('pc-cpu'),
          label: 'Processore',
          icon: Icons.memory,
          value: '${s.cpu.round()}%',
          detail: h?.hottest == null
              ? 'in uso'
              : '${h!.hottest!.round()}° · in uso',
          history: _cpu,
          color: p.a,
          palette: p,
        ),
      if (s != null)
        _MetricCard(
          label: 'Memoria',
          icon: Icons.developer_board,
          value: '${s.ramPercent.round()}%',
          detail:
              '${s.ramUsedGb.toStringAsFixed(1)} di ${s.ramTotalGb.toStringAsFixed(0)} GB',
          history: _ram,
          color: p.b,
          palette: p,
        ),
      if (gpu != null)
        _MetricCard(
          label: gpu.dedicated ? 'Scheda video' : 'Grafica',
          icon: Icons.videogame_asset_outlined,
          value: '${gpu.load.round()}%',
          detail: [
            gpu.shortName,
            if (gpu.tempC != null) '${gpu.tempC}°',
          ].join(' · '),
          history: _gpu,
          color: const Color(0xFF7CFFB2),
          palette: p,
        ),
      if (s != null) _PowerCard(sample: s, palette: p),
    ];
    final sensors = <(String, double)>[
      if (h != null)
        for (final z in h.zones) ('Processore (${z.name})', z.celsius),
      for (final g in d.gpus)
        if (g.tempC != null) (g.shortName, g.tempC!.toDouble()),
    ];
    final heat = Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: glassPlate(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.thermostat, size: 18, color: p.a),
              const SizedBox(width: 8),
              Text(
                'TEMPERATURE',
                style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2.2),
              ),
              const Spacer(),
              if (h != null && h.zones.isNotEmpty)
                _Chip(
                  h.throttling
                      ? 'Rallentato dal calore'
                      : 'Nessun rallentamento',
                  h.throttling ? _hot : const Color(0xFF7CFFB2),
                ),
              if (h != null && h.fans.isNotEmpty) ...[
                const SizedBox(width: 6),
                _Chip(
                  'Ventole: ${h.fans.length} ${h.fans.any((f) => f.rpm != null) ? h.fans.map((f) => f.rpm ?? '-').join('/') : 'attive'}',
                  Colors.white70,
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          if (sensors.isEmpty)
            Text(
              h == null ? 'Leggo i sensori…' : 'Nessun sensore disponibile.',
              style: _muted,
            )
          else
            for (final (name, c) in sensors)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _HeatBar(name: name, celsius: c, color: _heatColor(c)),
              ),
          Text(
            'Se scalda troppo te lo dico io.',
            style: _muted.copyWith(fontSize: 12),
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 860 ? 4 : 2;
        return ListView(
          children: [
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: cols,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: cols == 4 ? 0.92 : 1.5,
              children: cards,
            ),
            const SizedBox(height: 12),
            heat,
            if (d.pc != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _checking ? null : _runCheck,
                    icon: _checking
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(
                            Icons.health_and_safety_outlined,
                            size: 18,
                          ),
                    label: const Text('Controlla dischi e programmi bloccati'),
                  ),
                ],
              ),
              if (_check case final c?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(c, style: _muted),
                ),
            ],
          ],
        );
      },
    );
  }
}

/// A live figure: big value, label, and its last minute as a glowing area.
class _MetricCard extends StatelessWidget {
  const _MetricCard({
    super.key,
    required this.label,
    required this.icon,
    required this.value,
    required this.detail,
    required this.history,
    required this.color,
    required this.palette,
  });
  final String label, value, detail;
  final IconData icon;
  final List<double> history;
  final Color color;
  final LookPalette palette;

  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: glassPlate(palette),
    child: Stack(
      children: [
        Positioned.fill(
          top: 60,
          child: CustomPaint(painter: _AreaPainter(List.of(history), color)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 16, color: color),
                  const SizedBox(width: 6),
                  Text(
                    label.toUpperCase(),
                    style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.w200,
                  height: 1.1,
                  color: Colors.white,
                  shadows: [
                    Shadow(color: color.withValues(alpha: 0.6), blurRadius: 18),
                  ],
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _muted.copyWith(fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Battery and power: a battery that fills, or "alimentazione di rete".
class _PowerCard extends StatelessWidget {
  const _PowerCard({required this.sample, required this.palette});
  final SysSample sample;
  final LookPalette palette;

  @override
  Widget build(BuildContext context) {
    final b = sample.battery;
    final low = b != null && b <= 20 && !sample.onAc;
    final color = low ? const Color(0xFFFF5C7A) : const Color(0xFF7CFFB2);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: glassPlate(palette),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                sample.onAc ? Icons.power : Icons.battery_std,
                size: 16,
                color: color,
              ),
              const SizedBox(width: 6),
              Text(
                b == null ? 'ALIMENTAZIONE' : 'BATTERIA',
                style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            b == null ? 'Rete' : '$b%',
            style: TextStyle(
              fontSize: 40,
              fontWeight: FontWeight.w200,
              height: 1.1,
              shadows: [
                Shadow(color: color.withValues(alpha: 0.6), blurRadius: 18),
              ],
            ),
          ),
          Text(
            b == null ? 'PC fisso' : (sample.onAc ? 'in carica' : 'a batteria'),
            style: _muted.copyWith(fontSize: 12),
          ),
          const Spacer(),
          if (b != null)
            Container(
              height: 16,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white38),
                borderRadius: BorderRadius.circular(5),
              ),
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: (b / 100).clamp(0.02, 1),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3),
                    gradient: LinearGradient(
                      colors: [color.withValues(alpha: 0.5), color],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: color.withValues(alpha: 0.5),
                        blurRadius: 8,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One sensor: name, degrees, and a bar from cool to hot up to 100°.
class _HeatBar extends StatelessWidget {
  const _HeatBar({
    required this.name,
    required this.celsius,
    required this.color,
  });
  final String name;
  final double celsius;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          Text(
            '${celsius.round()}°',
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w600,
              fontSize: 16,
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      LayoutBuilder(
        builder: (context, box) {
          final f = (celsius / 100).clamp(0.02, 1.0);
          return Stack(
            children: [
              Container(
                height: 8,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Container(
                width: box.maxWidth * f,
                height: 8,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  gradient: const LinearGradient(
                    colors: [
                      _PcPanelState._cool,
                      _PcPanelState._warm,
                      _PcPanelState._hot,
                    ],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: 0.55),
                      blurRadius: 10,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ],
  );
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      border: Border.all(color: color.withValues(alpha: 0.4)),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(text, style: TextStyle(fontSize: 11.5, color: color)),
  );
}

/// The last minute of a percentage, as a line over a fading area.
class _AreaPainter extends CustomPainter {
  _AreaPainter(this.values, this.color);
  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = size.width * i / (values.length - 1);
      final y = size.height * (1 - values[i].clamp(0, 100) / 100 * 0.9);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    final area = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.35), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color
        ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 2),
    );
  }

  @override
  bool shouldRepaint(_AreaPainter old) => true;
}

// ---- Clipboard history --------------------------------------------------------

Future<void> openClipboardPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Appunti copiati',
      icon: Icons.content_paste,
      maxWidth: 820,
      maxHeight: 680,
      child: (_) => ClipboardPanel(history: d.clipboard!, palette: p),
    );

class ClipboardPanel extends StatefulWidget {
  const ClipboardPanel({
    super.key,
    required this.history,
    required this.palette,
  });
  final ClipboardHistory history;
  final LookPalette palette;

  @override
  State<ClipboardPanel> createState() => _ClipboardPanelState();
}

class _ClipboardPanelState extends State<ClipboardPanel> {
  List<String> _items = const [], _pinned = const [];
  bool _on = true;
  final _find = TextEditingController();
  String? _copied;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final h = widget.history;
    final items = await h.items(),
        pinned = await h.pinned(),
        on = await h.enabled;
    if (!mounted) return;
    setState(() {
      _pinned = pinned;
      _items = [
        for (final i in items)
          if (!pinned.contains(i)) i,
      ];
      _on = on;
    });
  }

  Future<void> _copy(String t) async {
    await widget.history.copy(t);
    if (mounted) setState(() => _copied = t);
  }

  Widget _row(String t, bool pinned, int i) {
    final p = widget.palette;
    final done = _copied == t;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        type: MaterialType.transparency,
        child: Ink(
          decoration: glassPlate(p, on: pinned),
          child: InkWell(
            key: Key('clip-${pinned ? 'pin' : 'item'}-$i'),
            borderRadius: BorderRadius.circular(14),
            onTap: () => _copy(t),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
              child: Row(
                children: [
                  Icon(
                    done
                        ? Icons.check
                        : (t.contains('://') ? Icons.link : Icons.notes),
                    size: 18,
                    color: done ? p.a : Colors.white54,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      t,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: pinned ? 'Sblocca' : 'Fissa',
                    iconSize: 18,
                    visualDensity: VisualDensity.compact,
                    color: pinned ? p.a : null,
                    onPressed: () async {
                      await widget.history.pin(t, on: !pinned);
                      await _load();
                    },
                    icon: Icon(
                      pinned ? Icons.push_pin : Icons.push_pin_outlined,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Elimina',
                    iconSize: 18,
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      await widget.history.remove(t);
                      await _load();
                    },
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _find.text.trim().toLowerCase();
    bool hit(String t) => q.isEmpty || t.toLowerCase().contains(q);
    final pins = _pinned.where(hit).toList();
    final items = _items.where(hit).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('clip-find'),
                controller: _find,
                decoration: glassField(
                  'Cerca in quello che hai copiato',
                  icon: Icons.search,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 12),
            const Text('Ricorda'),
            Switch(
              key: const Key('clip-on'),
              value: _on,
              onChanged: (v) async {
                await widget.history.setEnabled(v);
                await _load();
              },
            ),
            IconButton(
              tooltip: 'Svuota la cronologia',
              onPressed: () async {
                for (final t in _items) {
                  await widget.history.remove(t);
                }
                await _load();
              },
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          _on
              ? 'Clic su una voce per ricopiarla. Password e chiavi non vengono mai salvate.'
              : 'La cronologia è spenta: non salvo niente di quello che copi.',
          style: _muted.copyWith(fontSize: 12),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ListView(
            children: [
              if (pins.isNotEmpty) ...[
                Text(
                  'FISSATE',
                  style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2.2),
                ),
                const SizedBox(height: 4),
                for (final (i, t) in pins.indexed) _row(t, true, i),
                const SizedBox(height: 8),
              ],
              if (items.isEmpty && pins.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 30),
                  child: Center(
                    child: Text('Niente da mostrare.', style: _muted),
                  ),
                ),
              for (final (i, t) in items.indexed) _row(t, false, i),
            ],
          ),
        ),
      ],
    );
  }
}

// ---- Find my files ---------------------------------------------------------------

Future<void> openFilesPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Cerca nei miei file',
      icon: Icons.manage_search,
      maxWidth: 1000,
      maxHeight: 700,
      child: (_) => FilesPanel(
        find: d.pc!.findFiles,
        open: d.pc!.openPath,
        index: d.docIndex,
        palette: p,
      ),
    );

class FilesPanel extends StatefulWidget {
  const FilesPanel({
    super.key,
    required this.find,
    required this.open,
    required this.palette,
    this.index,
  });
  final Future<List<File>> Function(
    String q, {
    int limit,
    String? kind,
    DateTime? since,
  })
  find;
  final Future<String> Function(String path) open;
  final DocIndex? Function()? index;
  final LookPalette palette;

  @override
  State<FilesPanel> createState() => _FilesPanelState();
}

class _FilesPanelState extends State<FilesPanel> {
  final _q = TextEditingController();
  String? _kind;
  int? _days;
  List<File> _files = const [];
  List<DocChunk> _inside = const [];
  bool _busy = false, _searched = false;

  static const _kindLabels = {
    'pdf': 'PDF',
    'word': 'Word',
    'excel': 'Excel',
    'presentazione': 'Presentazioni',
    'immagine': 'Immagini',
    'video': 'Video',
    'audio': 'Audio',
  };

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _q.text.trim();
    if (q.isEmpty && _kind == null && _days == null) return;
    setState(() => _busy = true);
    final since = _days == null
        ? null
        : DateTime.now().subtract(Duration(days: _days!));
    final files = await widget.find(q, limit: 40, kind: _kind, since: since);
    final idx = widget.index?.call();
    final inside = q.isEmpty || idx == null
        ? const <DocChunk>[]
        : idx.search(q, limit: 8);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _searched = true;
      _files = files;
      _inside = inside;
    });
  }

  static String _name(String path) => path.split(RegExp(r'[\\/]')).last;
  static String _folder(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.length < 2 ? '' : parts[parts.length - 2];
  }

  static IconData _icon(String name) {
    final ext = name.split('.').last.toLowerCase();
    for (final e in PcToolsKinds.icons.entries) {
      if (PcTools.kinds[e.key]!.contains(ext)) return e.value;
    }
    return Icons.insert_drive_file_outlined;
  }

  Future<void> _reveal(String path) async {
    if (!Platform.isWindows) return;
    await Process.start('explorer.exe', ['/select,', path]);
  }

  Widget _fileRow(File f, int i) {
    String when = '';
    String size = '';
    try {
      final s = f.statSync();
      final m = s.modified;
      when =
          '${m.day.toString().padLeft(2, '0')}/${m.month.toString().padLeft(2, '0')}/${m.year}';
      final kb = s.size / 1024;
      size = kb > 1024
          ? '${(kb / 1024).toStringAsFixed(1)} MB'
          : '${kb.round()} KB';
    } catch (_) {}
    final name = _name(f.path);
    return ListTile(
      key: Key('file-$i'),
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
      leading: Icon(_icon(name), color: widget.palette.a),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [_folder(f.path), when, size].where((s) => s.isNotEmpty).join(' · '),
        style: _muted.copyWith(fontSize: 11.5),
      ),
      onTap: () => widget.open(f.path),
      trailing: IconButton(
        tooltip: 'Mostra nella cartella',
        iconSize: 18,
        onPressed: () => _reveal(f.path),
        icon: const Icon(Icons.folder_open_outlined),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final byName = Container(
      padding: const EdgeInsets.all(10),
      decoration: glassPlate(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'PER NOME',
            style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2.2),
          ),
          Expanded(
            child: _files.isEmpty
                ? Center(
                    child: Text(
                      _searched
                          ? 'Nessun file trovato.'
                          : 'Scrivi qualche parola del nome.',
                      style: _muted,
                    ),
                  )
                : ListView(
                    children: [
                      for (final (i, f) in _files.indexed) _fileRow(f, i),
                    ],
                  ),
          ),
        ],
      ),
    );
    final byContent = Container(
      padding: const EdgeInsets.all(10),
      decoration: glassPlate(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'NEL CONTENUTO',
            style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2.2),
          ),
          Expanded(
            child: widget.index?.call() == null
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'Leggo i tuoi documenti mentre il PC riposa: la ricerca nel testo arriva appena ho finito.',
                        style: _muted,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : _inside.isEmpty
                ? Center(
                    child: Text(
                      _searched ? 'Niente nel testo dei documenti.' : '',
                      style: _muted,
                    ),
                  )
                : ListView(
                    children: [
                      for (final c in _inside)
                        ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 6,
                          ),
                          leading: Icon(_icon(_name(c.path)), color: p.b),
                          title: Text(
                            _name(c.path),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            c.text.replaceAll(RegExp(r'\s+'), ' '),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: _muted.copyWith(fontSize: 11.5),
                          ),
                          onTap: () => widget.open(c.path),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('files-query'),
                controller: _q,
                autofocus: true,
                decoration: glassField(
                  'Es. contratto affitto',
                  icon: Icons.search,
                ),
                onSubmitted: (_) => _search(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('files-go'),
              onPressed: _busy ? null : _search,
              child: _busy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Cerca'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final e in _kindLabels.entries)
              FilterChip(
                label: Text(e.value),
                selected: _kind == e.key,
                onSelected: (on) {
                  setState(() => _kind = on ? e.key : null);
                  _search();
                },
              ),
            const SizedBox(width: 10),
            for (final (d, l) in const [
              (2, 'Da ieri'),
              (7, 'Settimana'),
              (30, 'Mese'),
            ])
              FilterChip(
                label: Text(l),
                selected: _days == d,
                onSelected: (on) {
                  setState(() => _days = on ? d : null);
                  _search();
                },
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Anche a voce: "trova il PDF del contratto di ieri".',
          style: _muted.copyWith(fontSize: 12),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => box.maxWidth >= 700
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: byName),
                      const SizedBox(width: 12),
                      Expanded(child: byContent),
                    ],
                  )
                : Column(
                    children: [
                      Expanded(child: byName),
                      const SizedBox(height: 10),
                      Expanded(child: byContent),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

/// Icons for the kinds of [PcTools.kinds].
abstract final class PcToolsKinds {
  static const icons = {
    'pdf': Icons.picture_as_pdf_outlined,
    'word': Icons.description_outlined,
    'excel': Icons.table_chart_outlined,
    'presentazione': Icons.slideshow_outlined,
    'immagine': Icons.image_outlined,
    'video': Icons.movie_outlined,
    'audio': Icons.audiotrack_outlined,
    'testo': Icons.notes,
  };
}

// ---- Screen reading ------------------------------------------------------------

Future<void> openScreenPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Lettura dello schermo',
      icon: Icons.document_scanner_outlined,
      maxWidth: 900,
      maxHeight: 700,
      child: (_) => ScreenPanel(
        read: () => readScreen(d.pc!.screenshot),
        palette: p,
        notes: d.notes,
        ask: d.ask,
      ),
    );

class ScreenPanel extends StatefulWidget {
  const ScreenPanel({
    super.key,
    required this.read,
    required this.palette,
    this.notes,
    this.ask,
  });
  final Future<ScreenText?> Function() read;
  final LookPalette palette;
  final QuickNotes? notes;
  final Future<void> Function(String text)? ask;

  @override
  State<ScreenPanel> createState() => _ScreenPanelState();
}

class _ScreenPanelState extends State<ScreenPanel> {
  ScreenText? _text;
  bool _busy = false;
  String? _note;
  int _wait = 0;

  Future<void> _read({int delay = 0}) async {
    setState(() {
      _busy = true;
      _note = null;
    });
    for (_wait = delay; _wait > 0; _wait--) {
      setState(() {});
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted) return;
    }
    ScreenText? t;
    try {
      t = await widget.read();
    } catch (e) {
      _note = 'Non riesco a leggere lo schermo: $e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _text = t;
      if (t == null && _note == null) {
        _note = 'Lettura non disponibile su questo PC.';
      }
    });
  }

  void _askAbout(String what) {
    final t = _text?.text ?? '';
    if (t.isEmpty || widget.ask == null) return;
    Navigator.of(context).pop();
    unawaited(
      widget.ask!('$what\n\n${t.length > 3000 ? t.substring(0, 3000) : t}'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final t = _text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            FilledButton.icon(
              key: const Key('screen-read'),
              onPressed: _busy ? null : _read,
              icon: const Icon(Icons.document_scanner_outlined, size: 18),
              label: const Text('Leggi lo schermo'),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _read(delay: 3),
              icon: const Icon(Icons.timer_outlined, size: 18),
              label: Text(_wait > 0 ? 'Tra $_wait…' : 'Tra 3 secondi'),
            ),
            const Spacer(),
            if (_busy && _wait == 0)
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Leggo quello che c\'è dietro di me: questa finestra non compare. '
          'Tutto resta sul PC. A voce: "cosa c\'è scritto qui?".',
          style: _muted.copyWith(fontSize: 12),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: glassPlate(p),
            child: t == null || t.text.isEmpty
                ? Center(
                    child: Text(
                      _note ??
                          (t == null
                              ? 'Premi "Leggi lo schermo".'
                              : 'Non vedo testo sullo schermo.'),
                      style: _muted,
                    ),
                  )
                : SingleChildScrollView(
                    child: SelectableText(
                      t.text,
                      key: const Key('screen-text'),
                    ),
                  ),
          ),
        ),
        if (t != null && t.text.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: t.text));
                  setState(() => _note = 'Copiato.');
                },
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('Copia tutto'),
              ),
              if (widget.notes != null)
                OutlinedButton.icon(
                  key: const Key('screen-note'),
                  onPressed: () async {
                    await widget.notes!.add(t.text);
                    if (mounted) setState(() => _note = 'Salvato nelle note.');
                  },
                  icon: const Icon(Icons.sticky_note_2_outlined, size: 18),
                  label: const Text('Salva nelle note'),
                ),
              if (widget.ask != null) ...[
                OutlinedButton.icon(
                  onPressed: () => _askAbout(
                    'Spiegami in breve questo testo che ho sullo schermo:',
                  ),
                  icon: const Icon(Icons.lightbulb_outline, size: 18),
                  label: const Text('Spiegamelo'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _askAbout(
                    'Traduci in italiano questo testo che ho sullo schermo:',
                  ),
                  icon: const Icon(Icons.translate, size: 18),
                  label: const Text('Traducilo'),
                ),
              ],
              if (_note case final n?)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(n, style: _muted),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

// ---- Dictation anywhere ----------------------------------------------------------

Future<void> openDictationPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Dettatura ovunque',
      icon: Icons.keyboard_voice_outlined,
      maxWidth: 860,
      maxHeight: 640,
      child: (_) => DictationPanel(service: d.dictation!, palette: p),
    );

class DictationPanel extends StatefulWidget {
  const DictationPanel({
    super.key,
    required this.service,
    required this.palette,
  });
  final DictationService service;
  final LookPalette palette;

  @override
  State<DictationPanel> createState() => _DictationPanelState();
}

class _DictationPanelState extends State<DictationPanel> {
  bool _on = false;
  String _key = 'rctrl';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final on = await widget.service.enabled, key = await widget.service.key;
    if (mounted) {
      setState(() {
        _on = on;
        _key = key;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final s = widget.service;
    final label = DictationService.keys[_key] ?? _key;
    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const Key('dictation-on'),
          contentPadding: EdgeInsets.zero,
          value: _on,
          onChanged: (v) async {
            await s.configure(on: v);
            await _load();
          },
          title: const Text('Attiva la dettatura'),
          subtitle: Text(
            'Tieni premuto $label in qualsiasi programma, parla, lascia: scrivo io.',
            style: _muted,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'TASTO DA TENERE PREMUTO',
          style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2.2),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final e in DictationService.keys.entries)
              ChoiceChip(
                key: Key('dictation-key-${e.key}'),
                label: Text(e.value),
                selected: _key == e.key,
                onSelected: (_) async {
                  await s.configure(key: e.key);
                  await _load();
                },
              ),
          ],
        ),
        const SizedBox(height: 14),
        ValueListenableBuilder<bool>(
          valueListenable: s.active,
          builder: (context, on, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(14),
            decoration: glassPlate(p, on: on),
            child: Row(
              children: [
                Icon(
                  on ? Icons.mic : Icons.mic_none,
                  color: on ? p.a : Colors.white54,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    on
                        ? 'Ti ascolto… lascia il tasto quando hai finito.'
                        : 'In attesa del tasto.',
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final right = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: glassPlate(p),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Punteggiatura a voce',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              SizedBox(height: 6),
              Text(
                '"virgola"  ,     "punto"  .     "punto interrogativo"  ?\n'
                '"punto esclamativo"  !     "due punti"  :\n'
                '"a capo"  nuova riga     "nuovo paragrafo"\n'
                '"apri/chiudi parentesi"  ( )',
                style: _muted,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'ULTIME DETTATURE',
          style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2.2),
        ),
        Expanded(
          child: ValueListenableBuilder<List<String>>(
            valueListenable: s.written,
            builder: (context, list, _) => list.isEmpty
                ? const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Ancora nessuna.', style: _muted),
                  )
                : ListView(
                    children: [
                      for (final t in list)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            t,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            tooltip: 'Copia',
                            iconSize: 18,
                            onPressed: () =>
                                Clipboard.setData(ClipboardData(text: t)),
                            icon: const Icon(Icons.copy),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 640
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: SingleChildScrollView(child: left)),
                const SizedBox(width: 18),
                Expanded(child: right),
              ],
            )
          : Column(
              children: [
                left,
                const SizedBox(height: 10),
                Expanded(child: right),
              ],
            ),
    );
  }
}

// ---- Live subtitles ----------------------------------------------------

Future<void> openSubtitlesPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Sottotitoli dal vivo',
      icon: Icons.closed_caption_outlined,
      maxWidth: 760,
      child: (_) => SubtitlesPanel(subtitles: d.subtitles!, palette: p),
    );

class SubtitlesPanel extends StatefulWidget {
  const SubtitlesPanel({
    super.key,
    required this.subtitles,
    required this.palette,
  });
  final LiveSubtitles subtitles;
  final LookPalette palette;

  @override
  State<SubtitlesPanel> createState() => _SubtitlesPanelState();
}

class _SubtitlesPanelState extends State<SubtitlesPanel> {
  final _scroll = ScrollController();
  String? _note;

  LiveSubtitles get _s => widget.subtitles;

  @override
  void initState() {
    super.initState();
    _s.lines.addListener(_follow);
  }

  @override
  void dispose() {
    _s.lines.removeListener(_follow);
    _scroll.dispose();
    super.dispose();
  }

  void _follow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _toggle() async {
    if (_s.active.value) {
      await _s.stop();
      setState(() => _note = null);
    } else {
      setState(() => _note = 'Preparo l\'ascolto…');
      final r = await _s.start();
      if (mounted) {
        setState(
          () => _note = r.startsWith('sottotitoli attivi')
              ? 'Fai partire un video: i sottotitoli compaiono in basso.'
              : r,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return ValueListenableBuilder<bool>(
      valueListenable: _s.active,
      builder: (context, on, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              FilledButton.icon(
                key: const Key('subtitles-toggle'),
                onPressed: _toggle,
                icon: Icon(on ? Icons.stop : Icons.closed_caption, size: 18),
                label: Text(on ? 'Ferma' : 'Avvia i sottotitoli'),
              ),
              const SizedBox(width: 12),
              if (on)
                Text('In ascolto', style: TextStyle(color: p.a))
              else
                Text('Spenti', style: _muted),
            ],
          ),
          const SizedBox(height: 14),
          Text('Scrivili in', style: _muted.copyWith(fontSize: 12)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final l in LiveSubtitles.languages)
                ChoiceChip(
                  key: Key('subtitles-lang-$l'),
                  label: Text(l[0].toUpperCase() + l.substring(1)),
                  selected: _s.into == l,
                  onSelected: (_) => setState(() => _s.into = l),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 18,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    value: _s.overlay,
                    onChanged: (v) => setState(() => _s.overlay = v),
                  ),
                  const Text('Sopra tutte le finestre'),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    value: _s.showOriginal,
                    onChanged: (v) => setState(() => _s.showOriginal = v),
                  ),
                  const Text('Mostra anche l\'originale'),
                ],
              ),
            ],
          ),
          if (_note case final n?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(n, style: _muted),
            ),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: glassPlate(p),
              child: ValueListenableBuilder<List<Subtitle>>(
                valueListenable: _s.lines,
                builder: (context, lines, _) => lines.isEmpty
                    ? Center(
                        child: Text(
                          'Qui resta la trascrizione di quello che senti.\n'
                          'L\'audio non esce dal PC: solo il testo va tradotto.',
                          textAlign: TextAlign.center,
                          style: _muted,
                        ),
                      )
                    : ListView.builder(
                        controller: _scroll,
                        itemCount: lines.length,
                        itemBuilder: (context, i) {
                          final l = lines[i];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (l.original != l.text)
                                  Text(
                                    l.original,
                                    style: _muted.copyWith(fontSize: 12),
                                  ),
                                SelectableText(
                                  l.text,
                                  style: const TextStyle(fontSize: 16),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: _s.transcript));
                  if (mounted) setState(() => _note = 'Trascrizione copiata.');
                },
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copia tutto'),
              ),
              TextButton.icon(
                onPressed: () => _s.lines.value = const [],
                icon: const Icon(Icons.clear_all, size: 16),
                label: const Text('Pulisci'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---- Routines ------------------------------------------------------------

Future<void> openRoutinesPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Routine',
      icon: Icons.auto_awesome_motion_outlined,
      maxWidth: 940,
      child: (_) => RoutinesPanel(routines: d.routines!, palette: p),
    );

/// The actions a step can do, with the hint for its value.
const routineActions = <(String, String, String, IconData)>[
  ('apri_app', 'Apri programma', 'es. Outlook', Icons.apps),
  ('apri_sito', 'Apri sito', 'es. github.com', Icons.language),
  ('media', 'Musica', 'play_pausa, avanti, indietro', Icons.music_note),
  ('imposta_volume', 'Volume', '0-100', Icons.volume_up_outlined),
  ('luminosita', 'Luminosità', '0-100', Icons.brightness_6_outlined),
  ('non_disturbare', 'Non disturbare', 'on / off', Icons.do_not_disturb_on),
  ('concentrazione', 'Focus', 'minuti, es. 50', Icons.center_focus_strong),
  ('meteo', 'Meteo', '', Icons.wb_sunny_outlined),
  ('notiziario', 'Notizie', '', Icons.newspaper),
  ('leggi_ad_alta_voce', 'Dimmi', 'una frase da dire', Icons.record_voice_over),
];

class RoutinesPanel extends StatefulWidget {
  const RoutinesPanel({
    super.key,
    required this.routines,
    required this.palette,
  });
  final Routines routines;
  final LookPalette palette;

  @override
  State<RoutinesPanel> createState() => _RoutinesPanelState();
}

class _RoutinesPanelState extends State<RoutinesPanel> {
  List<String> _names = const [];
  String? _open;
  List<(String, TextEditingController)> _steps = [];
  RoutineTime? _when;
  String? _note;
  bool _running = false;

  Routines get _r => widget.routines;

  static const _ideas = {
    'lavoro': [
      'apri_app: Outlook',
      'apri_sito: calendar.google.com',
      'non_disturbare: on',
    ],
    'mattina': ['meteo', 'notiziario', 'imposta_volume: 40'],
    'sera': ['non_disturbare: off', 'luminosita: 40', 'media: play_pausa'],
  };

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    for (final (_, c) in _steps) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _reload() async {
    final n = (await _r.names())..sort();
    if (!mounted) return;
    setState(() => _names = n);
    if (_open == null && n.isNotEmpty) await _select(n.first);
  }

  Future<void> _select(String name) async {
    final s = await _r.steps(name);
    final w = await _r.when(name);
    if (!mounted) return;
    setState(() {
      for (final (_, c) in _steps) {
        c.dispose();
      }
      _open = name;
      _when = w;
      _note = null;
      _steps = [
        for (final step in s)
          () {
            final i = step.indexOf(':');
            return (
              (i < 0 ? step : step.substring(0, i)).trim(),
              TextEditingController(
                text: i < 0 ? '' : step.substring(i + 1).trim(),
              ),
            );
          }(),
      ];
    });
  }

  List<String> get _asText => [
    for (final (a, c) in _steps)
      c.text.trim().isEmpty ? a : '$a: ${c.text.trim()}',
  ];

  Future<void> _save() async {
    final n = _open;
    if (n == null) return;
    if (_steps.isEmpty) {
      setState(() => _note = 'Aggiungi almeno un passo.');
      return;
    }
    await _r.save(n, _asText);
    await _r.setWhen(n, _when);
    if (mounted) setState(() => _note = 'Salvata.');
  }

  Future<void> _new([String? name, List<String>? steps]) async {
    var n = name;
    if (n == null) {
      final ctl = TextEditingController();
      n = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Nuova routine'),
          content: TextField(
            key: const Key('routine-name'),
            controller: ctl,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'es. lavoro, palestra'),
            onSubmitted: (v) => Navigator.pop(c, v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Annulla'),
            ),
            FilledButton(
              key: const Key('routine-name-ok'),
              onPressed: () => Navigator.pop(c, ctl.text),
              child: const Text('Crea'),
            ),
          ],
        ),
      );
      ctl.dispose();
    }
    n = n?.trim().toLowerCase();
    if (n == null || n.isEmpty) return;
    await _r.save(n, steps ?? ['meteo']);
    _open = null;
    await _reload();
    await _select(n);
  }

  Future<void> _runNow() async {
    final n = _open;
    if (n == null) return;
    await _save();
    setState(() => _running = true);
    final r = await _r.run(n);
    if (mounted) {
      setState(() {
        _running = false;
        _note = r;
      });
    }
  }

  Future<void> _delete() async {
    final n = _open;
    if (n == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Cancellare la routine "$n"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Cancella'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _r.remove(n);
    setState(() {
      _open = null;
      _steps = [];
    });
    await _reload();
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: _when == null
          ? const TimeOfDay(hour: 8, minute: 0)
          : TimeOfDay(hour: _when!.hour, minute: _when!.minute),
    );
    if (t == null) return;
    setState(
      () =>
          _when = RoutineTime(t.hour, t.minute, _when?.days ?? {1, 2, 3, 4, 5}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final list = SizedBox(
      width: 220,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.tonalIcon(
            key: const Key('routine-new'),
            onPressed: _new,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Nuova routine'),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView(
              children: [
                for (final n in _names)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: InkWell(
                      key: Key('routine-$n'),
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _select(n),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: glassPlate(p, on: n == _open),
                        child: Text(
                          'Modalità $n',
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                      ),
                    ),
                  ),
                if (_names.isEmpty) ...[
                  Text('Qualche idea per iniziare:', style: _muted),
                  const SizedBox(height: 6),
                  for (final e in _ideas.entries)
                    TextButton(
                      key: Key('routine-idea-${e.key}'),
                      onPressed: () => _new(e.key, e.value),
                      child: Text('Modalità ${e.key}'),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    final open = _open;
    final editor = open == null
        ? Center(
            child: Text(
              'Una routine fa più cose con una frase:\n'
              '"Aura, modalità lavoro".',
              textAlign: TextAlign.center,
              style: _muted,
            ),
          )
        : ListView(
            children: [
              Text(
                'Modalità $open',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                'Dilla così: "Aura, modalità $open".',
                style: _muted.copyWith(fontSize: 12),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < _steps.length; i++) _stepRow(p, i),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('routine-add-step'),
                  onPressed: () => setState(
                    () => _steps.add(('apri_app', TextEditingController())),
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Aggiungi un passo'),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: glassPlate(p),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Switch(
                          key: const Key('routine-auto'),
                          value: _when != null,
                          onChanged: (v) => setState(
                            () => _when = v
                                ? const RoutineTime(8, 0, {1, 2, 3, 4, 5})
                                : null,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Text('Parte da sola'),
                        const Spacer(),
                        if (_when case final w?)
                          TextButton(
                            onPressed: _pickTime,
                            child: Text(
                              '${w.hour.toString().padLeft(2, '0')}:'
                              '${w.minute.toString().padLeft(2, '0')}',
                              style: const TextStyle(fontSize: 18),
                            ),
                          ),
                      ],
                    ),
                    if (_when case final w?)
                      Wrap(
                        spacing: 4,
                        children: [
                          for (var d = 1; d <= 7; d++)
                            FilterChip(
                              label: Text(
                                const [
                                  'lun',
                                  'mar',
                                  'mer',
                                  'gio',
                                  'ven',
                                  'sab',
                                  'dom',
                                ][d - 1],
                              ),
                              selected: w.days.contains(d),
                              onSelected: (on) => setState(
                                () => _when = RoutineTime(w.hour, w.minute, {
                                  ...w.days.where((x) => x != d),
                                  if (on) d,
                                }),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const Key('routine-save'),
                    onPressed: _save,
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('Salva'),
                  ),
                  FilledButton.tonalIcon(
                    key: const Key('routine-run'),
                    onPressed: _running ? null : _runNow,
                    icon: const Icon(Icons.play_arrow, size: 18),
                    label: const Text('Avvia ora'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _delete,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Cancella'),
                  ),
                ],
              ),
              if (_note case final n?)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(n, key: const Key('routine-note'), style: _muted),
                ),
            ],
          );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        list,
        const SizedBox(width: 16),
        Expanded(child: editor),
      ],
    );
  }

  Widget _stepRow(LookPalette p, int i) {
    final (action, ctl) = _steps[i];
    final known = routineActions.where((a) => a.$1 == action).firstOrNull;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
      decoration: glassPlate(p),
      child: Row(
        children: [
          Text('${i + 1}', style: TextStyle(color: p.a)),
          const SizedBox(width: 10),
          DropdownButton<String>(
            value: action,
            underline: const SizedBox(),
            items: [
              for (final (id, label, _, icon) in routineActions)
                DropdownMenuItem(
                  value: id,
                  child: Row(
                    children: [
                      Icon(icon, size: 16),
                      const SizedBox(width: 8),
                      Text(label),
                    ],
                  ),
                ),
              if (known == null)
                DropdownMenuItem(value: action, child: Text(action)),
            ],
            onChanged: (v) => setState(() => _steps[i] = (v ?? action, ctl)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: ctl,
              decoration: InputDecoration(
                hintText: known?.$3 ?? 'valore',
                isDense: true,
                border: InputBorder.none,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Su',
            onPressed: i == 0
                ? null
                : () => setState(() {
                    final s = _steps.removeAt(i);
                    _steps.insert(i - 1, s);
                  }),
            icon: const Icon(Icons.arrow_upward, size: 16),
          ),
          IconButton(
            tooltip: 'Togli',
            onPressed: () => setState(() => _steps.removeAt(i).$2.dispose()),
            icon: const Icon(Icons.close, size: 16),
          ),
        ],
      ),
    );
  }
}

// ---- News ------------------------------------------------------------------

Future<void> openNewsPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Notizie',
      icon: Icons.newspaper,
      maxWidth: 980,
      child: (_) => NewsPanel(
        load: d.pc!.newsItems,
        interests: d.interests,
        setInterests: d.setInterests,
        ask: d.ask,
        palette: p,
      ),
    );

class NewsPanel extends StatefulWidget {
  const NewsPanel({
    super.key,
    required this.load,
    required this.palette,
    this.interests,
    this.setInterests,
    this.ask,
    this.open = openWithWindows,
  });
  final Future<List<NewsItem>> Function(String topic) load;
  final Future<List<String>> Function()? interests;
  final Future<void> Function(List<String> topics)? setInterests;
  final Future<void> Function(String text)? ask;
  final Future<void> Function(String uri) open;
  final LookPalette palette;

  @override
  State<NewsPanel> createState() => _NewsPanelState();
}

class _NewsPanelState extends State<NewsPanel> {
  List<String> _topics = const [];
  String _topic = '';
  List<NewsItem> _items = const [];
  bool _loading = false;
  String? _error;
  final _cache = <String, (DateTime, List<NewsItem>)>{};

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    final t = await widget.interests?.call() ?? const <String>[];
    if (mounted) setState(() => _topics = t);
    await _show('');
  }

  Future<void> _show(String topic) async {
    setState(() {
      _topic = topic;
      _loading = true;
      _error = null;
    });
    final c = _cache[topic];
    if (c != null && DateTime.now().difference(c.$1).inMinutes < 10) {
      setState(() {
        _items = c.$2;
        _loading = false;
      });
      return;
    }
    try {
      final items = await widget.load(topic);
      _cache[topic] = (DateTime.now(), items);
      if (mounted && _topic == topic) {
        setState(() {
          _items = items;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _items = const [];
          _loading = false;
          _error = 'Notizie non raggiungibili ora.';
        });
      }
    }
  }

  Future<void> _addTopic() async {
    final ctl = TextEditingController();
    final t = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Segui un tema'),
        content: TextField(
          key: const Key('news-topic-field'),
          controller: ctl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'es. Inter, intelligenza artificiale, Rimini',
          ),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Annulla'),
          ),
          FilledButton(
            key: const Key('news-topic-ok'),
            onPressed: () => Navigator.pop(c, ctl.text),
            child: const Text('Segui'),
          ),
        ],
      ),
    );
    ctl.dispose();
    final topic = t?.trim() ?? '';
    if (topic.isEmpty || _topics.contains(topic)) return;
    setState(() => _topics = [..._topics, topic]);
    await widget.setInterests?.call(_topics);
    await _show(topic);
  }

  Future<void> _removeTopic(String t) async {
    setState(() => _topics = [..._topics]..remove(t));
    await widget.setInterests?.call(_topics);
    if (_topic == t) await _show('');
  }

  static String _age(DateTime? at) {
    if (at == null) return '';
    final ago = DateTime.now().difference(at);
    if (ago.inMinutes < 60) return '${ago.inMinutes.clamp(1, 59)} min fa';
    if (ago.inHours < 24) return '${ago.inHours} ore fa';
    return '${at.day}/${at.month}';
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              key: const Key('news-main'),
              label: const Text('Principali'),
              selected: _topic.isEmpty,
              onSelected: (_) => _show(''),
            ),
            for (final t in _topics)
              InputChip(
                key: Key('news-topic-$t'),
                label: Text(t),
                selected: _topic == t,
                onPressed: () => _show(t),
                onDeleted: widget.setInterests == null
                    ? null
                    : () => _removeTopic(t),
              ),
            if (widget.setInterests != null)
              ActionChip(
                key: const Key('news-add'),
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('Segui un tema'),
                onPressed: _addTopic,
              ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? Center(child: Text(_error!, style: _muted))
              : _items.isEmpty
              ? Center(child: Text('Nessuna notizia recente.', style: _muted))
              : LayoutBuilder(
                  builder: (context, box) {
                    final cols = box.maxWidth > 760 ? 2 : 1;
                    return GridView.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        mainAxisExtent: 104,
                      ),
                      itemCount: _items.length,
                      itemBuilder: (context, i) {
                        final n = _items[i];
                        return InkWell(
                          key: Key('news-item-$i'),
                          borderRadius: BorderRadius.circular(16),
                          onTap: n.link.isEmpty
                              ? null
                              : () => widget.open(n.link),
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: glassPlate(p, on: i == 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    n.title,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: i == 0 ? 16 : 14.5,
                                      fontWeight: FontWeight.w500,
                                      height: 1.3,
                                    ),
                                  ),
                                ),
                                Text(
                                  [
                                    if (n.source.isNotEmpty) n.source,
                                    _age(n.at),
                                  ].where((s) => s.isNotEmpty).join(' · '),
                                  style: TextStyle(fontSize: 12, color: p.a),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
        if (widget.ask != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              FilledButton.tonalIcon(
                key: const Key('news-brief'),
                onPressed: () {
                  Navigator.of(context).pop();
                  unawaited(
                    widget.ask!(
                      _topic.isEmpty
                          ? 'Fammi il notiziario'
                          : 'Riassumimi le ultime notizie su $_topic',
                    ),
                  );
                },
                icon: const Icon(Icons.record_voice_over, size: 18),
                label: const Text('Raccontamele a voce'),
              ),
              const SizedBox(width: 10),
              Text('Tocca un titolo per leggerlo.', style: _muted),
            ],
          ),
        ],
      ],
    );
  }
}

// ---- Parcels ---------------------------------------------------------------

Future<void> openParcelsPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Pacchi in arrivo',
      icon: Icons.local_shipping_outlined,
      maxWidth: 820,
      child: (_) => ParcelsPanel(life: d.life!, palette: p),
    );

class ParcelsPanel extends StatefulWidget {
  const ParcelsPanel({
    super.key,
    required this.life,
    required this.palette,
    this.open = openWithWindows,
  });
  final LifeKit life;
  final LookPalette palette;
  final Future<void> Function(String uri) open;

  @override
  State<ParcelsPanel> createState() => _ParcelsPanelState();
}

class _ParcelsPanelState extends State<ParcelsPanel> {
  final _code = TextEditingController();
  final _what = TextEditingController();
  List<Map<String, Object?>> _items = const [];

  static const _steps = ['in attesa', 'spedito', 'in consegna', 'consegnato'];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _code.dispose();
    _what.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final l = await widget.life.parcelList();
    if (mounted) setState(() => _items = l.reversed.toList());
  }

  Future<void> _add() async {
    final code = _code.text.trim();
    if (code.isEmpty) return;
    await widget.life.trackParcel(code, _what.text.trim());
    _code.clear();
    _what.clear();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                key: const Key('parcel-code'),
                controller: _code,
                decoration: glassField(
                  'Codice di spedizione',
                  icon: Icons.qr_code_2,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: TextField(
                key: const Key('parcel-what'),
                controller: _what,
                decoration: glassField(
                  'Cos\'è (facoltativo)',
                  icon: Icons.inventory_2_outlined,
                ),
                onSubmitted: (_) => _add(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('parcel-add'),
              onPressed: _add,
              child: const Text('Segui'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: _items.isEmpty
              ? Center(
                  child: Text(
                    'Nessun pacco seguito.\nIncolla un codice, oppure dimmi '
                    '"segui il pacco …".\nLe email dei corrieri aggiornano '
                    'lo stato da sole.',
                    textAlign: TextAlign.center,
                    style: _muted,
                  ),
                )
              : ListView(children: [for (final it in _items) _card(p, it)]),
        ),
      ],
    );
  }

  Widget _card(LookPalette p, Map<String, Object?> it) {
    final code = '${it['code']}';
    final what = '${it['what'] ?? ''}';
    final status = '${it['status']}';
    final step = _steps.indexOf(status).clamp(0, 3);
    final courier = '${it['courier'] ?? ''}';
    final done = step == 3;
    final color = done ? const Color(0xFF7CFFB2) : p.a;
    return Container(
      key: Key('parcel-$code'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(16, 14, 10, 12),
      decoration: glassPlate(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                done ? Icons.check_circle : Icons.local_shipping_outlined,
                color: color,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      what.isEmpty ? 'Pacco' : what,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SelectableText(
                      [code, if (courier.isNotEmpty) courier].join(' · '),
                      style: _muted.copyWith(fontSize: 12),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () => widget.open(LifeKit.trackingUrl(code)),
                child: const Text('Traccia'),
              ),
              PopupMenuButton<String>(
                tooltip: 'Altro',
                onSelected: (v) async {
                  if (v == 'remove') {
                    await widget.life.parcelDelivered(code);
                  } else {
                    await widget.life.setParcelStatus(code, v);
                  }
                  await _load();
                },
                itemBuilder: (_) => [
                  for (final s in _steps.skip(1))
                    PopupMenuItem(value: s, child: Text('Segna "$s"')),
                  const PopupMenuItem(
                    value: 'remove',
                    child: Text('Non seguire più'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              for (var i = 0; i < _steps.length; i++) ...[
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i <= step ? color : Colors.white12,
                    boxShadow: i == step
                        ? [BoxShadow(color: color, blurRadius: 8)]
                        : null,
                  ),
                ),
                if (i < _steps.length - 1)
                  Expanded(
                    child: Container(
                      height: 2,
                      color: i < step ? color : Colors.white12,
                    ),
                  ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var i = 0; i < _steps.length; i++)
                Text(
                  _steps[i][0].toUpperCase() + _steps[i].substring(1),
                  style: TextStyle(
                    fontSize: 11,
                    color: i == step ? Colors.white : Colors.white38,
                  ),
                ),
            ],
          ),
          if (it['note'] case final String n when n.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(n, style: _muted.copyWith(fontSize: 12)),
            ),
        ],
      ),
    );
  }
}

// ---- Light finances --------------------------------------------------------

Future<void> openFinancesPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Finanze',
      icon: Icons.account_balance_wallet_outlined,
      maxWidth: 1040,
      child: (_) => FinancesPanel(life: d.life!, palette: p),
    );

String _euro(num v) {
  final s = v.toStringAsFixed(2).replaceAll('.', ',');
  return '€ ${s.endsWith(',00') ? s.substring(0, s.length - 3) : s}';
}

String _dmy(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

class FinancesPanel extends StatefulWidget {
  const FinancesPanel({super.key, required this.life, required this.palette});
  final LifeKit life;
  final LookPalette palette;

  @override
  State<FinancesPanel> createState() => _FinancesPanelState();
}

class _FinancesPanelState extends State<FinancesPanel> {
  List<({double amount, String what, String category, DateTime at})> _spent =
      const [];
  List<({String name, double cost, bool yearly, DateTime next})> _subs =
      const [];
  List<({String name, double amount, DateTime due, bool paid})> _bills =
      const [];
  final _amount = TextEditingController();
  final _what = TextEditingController();
  String _category = 'cibo';

  static const _categories = [
    'cibo',
    'casa',
    'auto',
    'svago',
    'salute',
    'vestiti',
    'varie',
  ];
  static const _colors = [
    Color(0xFF5EE7FF),
    Color(0xFFB57CFF),
    Color(0xFFFFB454),
    Color(0xFF7CFFB2),
    Color(0xFFFF5C7A),
    Color(0xFFFFE26B),
    Color(0xFF8FA3C8),
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _amount.dispose();
    _what.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final l = widget.life;
    final e = await l.expenses();
    final s = await l.subscriptions();
    final b = await l.bills();
    if (mounted) {
      setState(() {
        _spent = e;
        _subs = s;
        _bills = b;
      });
    }
  }

  static double? _parse(String s) =>
      double.tryParse(s.trim().replaceAll('€', '').replaceAll(',', '.'));

  Future<void> _addExpense() async {
    final v = _parse(_amount.text);
    if (v == null || v <= 0) return;
    await widget.life.addExpense(
      v,
      _what.text.trim().isEmpty ? _category : _what.text.trim(),
      _category,
    );
    _amount.clear();
    _what.clear();
    await _load();
  }

  Future<void> _addDialog({required bool bill}) async {
    final name = TextEditingController(), cost = TextEditingController();
    var day = DateTime.now().add(Duration(days: bill ? 10 : 30));
    var yearly = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(bill ? 'Nuova bolletta' : 'Nuovo abbonamento'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('fin-name'),
                controller: name,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: bill ? 'es. Luce, Affitto' : 'es. Netflix',
                ),
              ),
              TextField(
                key: const Key('fin-cost'),
                controller: cost,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(hintText: 'Importo in euro'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(bill ? 'Scade il' : 'Prossimo rinnovo'),
                  const Spacer(),
                  TextButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: c,
                        initialDate: day,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100),
                      );
                      if (d != null) set(() => day = d);
                    },
                    child: Text(_dmy(day)),
                  ),
                ],
              ),
              if (!bill)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Annuale'),
                  value: yearly,
                  onChanged: (v) => set(() => yearly = v),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Annulla'),
            ),
            FilledButton(
              key: const Key('fin-ok'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Salva'),
            ),
          ],
        ),
      ),
    );
    final v = _parse(cost.text);
    final n = name.text.trim();
    name.dispose();
    cost.dispose();
    if (ok != true || v == null || n.isEmpty) return;
    if (bill) {
      await widget.life.addBill(n, v, day);
    } else {
      await widget.life.addSubscription(n, v, day, yearly);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final total = _spent.fold(0.0, (a, e) => a + e.amount);
    final monthlySubs = _subs.fold(
      0.0,
      (a, s) => a + (s.yearly ? s.cost / 12 : s.cost),
    );
    final byCat = <String, double>{};
    for (final e in _spent) {
      byCat.update(e.category, (x) => x + e.amount, ifAbsent: () => e.amount);
    }
    final cats = byCat.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    Color colorOf(String c) {
      final i = _categories.indexOf(c);
      return _colors[(i < 0 ? c.hashCode : i) % _colors.length];
    }

    final toPay = _bills.where((b) => !b.paid).toList();
    final now = DateTime.now();
    const months = [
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

    final summary = Container(
      padding: const EdgeInsets.all(16),
      decoration: glassPlate(p),
      child: Row(
        children: [
          SizedBox(
            width: 120,
            height: 120,
            child: CustomPaint(
              painter: _DonutPainter([
                for (final c in cats) (c.value, colorOf(c.key)),
              ]),
              child: Center(
                child: Text(
                  _euro(total),
                  key: const Key('fin-total'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'SPESE DI ${months[now.month - 1].toUpperCase()}',
                  style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2),
                ),
                const SizedBox(height: 6),
                if (cats.isEmpty)
                  Text('Ancora niente questo mese.', style: _muted)
                else
                  for (final c in cats.take(5))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Row(
                        children: [
                          Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: colorOf(c.key),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: Text(c.key)),
                          Text(_euro(c.value)),
                        ],
                      ),
                    ),
                const SizedBox(height: 6),
                Text(
                  'Abbonamenti: ${_euro(monthlySubs)} al mese',
                  style: TextStyle(color: p.a, fontSize: 12.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final add = Container(
      padding: const EdgeInsets.all(12),
      decoration: glassPlate(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 110,
                child: TextField(
                  key: const Key('fin-amount'),
                  controller: _amount,
                  keyboardType: TextInputType.number,
                  decoration: glassField('€', icon: Icons.euro),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const Key('fin-what'),
                  controller: _what,
                  decoration: glassField('Per cosa'),
                  onSubmitted: (_) => _addExpense(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('fin-add'),
                onPressed: _addExpense,
                child: const Text('Segna'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final c in _categories)
                ChoiceChip(
                  label: Text(c),
                  selected: _category == c,
                  onSelected: (_) => setState(() => _category = c),
                ),
            ],
          ),
        ],
      ),
    );

    Widget section(String title, VoidCallback onAdd, Key key) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Row(
        children: [
          Text(title, style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2)),
          const Spacer(),
          IconButton(
            key: key,
            tooltip: 'Aggiungi',
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 18),
          ),
        ],
      ),
    );

    final right = ListView(
      children: [
        section(
          'BOLLETTE DA PAGARE',
          () => _addDialog(bill: true),
          const Key('fin-add-bill'),
        ),
        if (toPay.isEmpty) Text('Nessuna in sospeso.', style: _muted),
        for (final b in toPay)
          _row(
            p,
            icon: Icons.receipt_long_outlined,
            title: b.name,
            sub: 'scade il ${_dmy(b.due)}',
            amount: b.amount,
            warn: b.due.difference(now).inDays < 3,
            trailing: TextButton(
              onPressed: () async {
                await widget.life.payBill(b.name, due: b.due);
                await _load();
              },
              child: const Text('Pagata'),
            ),
            onRemove: () async {
              await widget.life.removeBill(b.name, b.due);
              await _load();
            },
          ),
        section(
          'ABBONAMENTI',
          () => _addDialog(bill: false),
          const Key('fin-add-sub'),
        ),
        if (_subs.isEmpty) Text('Nessun abbonamento segnato.', style: _muted),
        for (final s in _subs)
          _row(
            p,
            icon: Icons.autorenew,
            title: s.name,
            sub:
                '${s.yearly ? 'annuale' : 'mensile'} · rinnovo il ${_dmy(s.next)}',
            amount: s.cost,
            warn: s.next.difference(now).inDays < 3,
            onRemove: () async {
              await widget.life.removeSubscription(s.name);
              await _load();
            },
          ),
      ],
    );

    final left = ListView(
      children: [
        summary,
        const SizedBox(height: 10),
        add,
        const SizedBox(height: 10),
        for (final e in _spent)
          _row(
            p,
            icon: Icons.shopping_bag_outlined,
            title: e.what,
            sub: '${e.category} · ${_dmy(e.at)}',
            amount: e.amount,
            dot: colorOf(e.category),
            onRemove: () async {
              await widget.life.removeExpense(e.at);
              await _load();
            },
          ),
      ],
    );

    return LayoutBuilder(
      builder: (context, box) => box.maxWidth > 760
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 3, child: left),
                const SizedBox(width: 16),
                Expanded(flex: 2, child: right),
              ],
            )
          : ListView(
              children: [
                SizedBox(height: 520, child: left),
                SizedBox(height: 420, child: right),
              ],
            ),
    );
  }

  Widget _row(
    LookPalette p, {
    required IconData icon,
    required String title,
    required String sub,
    required double amount,
    required Future<void> Function() onRemove,
    Widget? trailing,
    bool warn = false,
    Color? dot,
  }) => Container(
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
    decoration: glassPlate(p),
    child: Row(
      children: [
        Icon(
          icon,
          size: 18,
          color: warn ? const Color(0xFFFFB454) : (dot ?? p.a),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                sub,
                style: TextStyle(
                  fontSize: 11.5,
                  color: warn ? const Color(0xFFFFB454) : Colors.white54,
                ),
              ),
            ],
          ),
        ),
        Text(
          _euro(amount),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        ?trailing,
        IconButton(
          tooltip: 'Togli',
          onPressed: onRemove,
          icon: const Icon(Icons.close, size: 16),
        ),
      ],
    ),
  );
}

/// Slices of a ring, one per category.
class _DonutPainter extends CustomPainter {
  _DonutPainter(this.parts);
  final List<(double, Color)> parts;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(8);
    final total = parts.fold(0.0, (a, p) => a + p.$1);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..color = Colors.white10;
    canvas.drawArc(rect, 0, 2 * math.pi, false, base);
    if (total <= 0) return;
    var start = -math.pi / 2;
    for (final (v, c) in parts) {
      final sweep = v / total * 2 * math.pi;
      canvas.drawArc(
        rect,
        start + 0.03,
        math.max(0.01, sweep - 0.06),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 12
          ..strokeCap = StrokeCap.round
          ..color = c
          ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 3),
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => true;
}

// ---- Wellbeing -------------------------------------------------------------

Future<void> openWellbeingPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Benessere',
      icon: Icons.spa_outlined,
      maxWidth: 900,
      child: (_) => WellbeingPanel(wellbeing: d.wellbeing!, palette: p),
    );

class WellbeingPanel extends StatefulWidget {
  const WellbeingPanel({
    super.key,
    required this.wellbeing,
    required this.palette,
  });
  final Wellbeing wellbeing;
  final LookPalette palette;

  @override
  State<WellbeingPanel> createState() => _WellbeingPanelState();
}

class _WellbeingPanelState extends State<WellbeingPanel> {
  int _glasses = 0, _screen = 0;
  int? _break; // seconds left of the guided eye break
  Timer? _breakTimer;

  Wellbeing get _w => widget.wellbeing;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _breakTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final g = await _w.glasses();
    final s = await _w.screenMinutes();
    if (mounted) {
      setState(() {
        _glasses = g;
        _screen = s;
      });
    }
  }

  Future<void> _drink(int n) async {
    final g = await _w.drink(n);
    if (mounted) setState(() => _glasses = g);
  }

  Future<void> _set(WellbeingSettings s) async {
    await _w.save(s);
    if (mounted) setState(() {});
  }

  void _startBreak() {
    _breakTimer?.cancel();
    setState(() => _break = 20);
    _breakTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _break = _break! - 1);
      if (_break! <= 0) {
        t.cancel();
        setState(() => _break = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final s = _w.settings;
    const water = Color(0xFF5EE7FF);
    final goal = s.glassesGoal;
    final waterCard = Container(
      padding: const EdgeInsets.all(16),
      decoration: glassPlate(p),
      child: Column(
        children: [
          Text(
            'ACQUA DI OGGI',
            style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: 140,
            height: 140,
            child: CustomPaint(
              painter: _RingPainter((_glasses / goal).clamp(0, 1), water),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$_glasses',
                      key: const Key('wb-glasses'),
                      style: const TextStyle(
                        fontSize: 40,
                        fontWeight: FontWeight.w200,
                      ),
                    ),
                    Text('su $goal bicchieri', style: _muted),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Uno in meno',
                onPressed: _glasses == 0 ? null : () => _drink(-1),
                icon: const Icon(Icons.remove),
              ),
              FilledButton.icon(
                key: const Key('wb-drink'),
                onPressed: () => _drink(1),
                icon: const Icon(Icons.water_drop_outlined, size: 18),
                label: const Text('Ho bevuto'),
              ),
            ],
          ),
        ],
      ),
    );
    final screenCard = Container(
      padding: const EdgeInsets.all(16),
      decoration: glassPlate(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'SCHERMO OGGI',
            style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2),
          ),
          const SizedBox(height: 6),
          Text(
            '${_screen ~/ 60} h ${_screen % 60} min',
            style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w200),
          ),
          Text('di uso attivo del PC', style: _muted.copyWith(fontSize: 12)),
          const SizedBox(height: 14),
          if (_break case final b?)
            Row(
              children: [
                SizedBox(
                  width: 54,
                  height: 54,
                  child: CustomPaint(
                    painter: _RingPainter(b / 20, p.a),
                    child: Center(child: Text('$b')),
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Guarda qualcosa lontano almeno sei metri e sbatti le '
                    'palpebre.',
                  ),
                ),
              ],
            )
          else
            FilledButton.tonalIcon(
              key: const Key('wb-break'),
              onPressed: _startBreak,
              icon: const Icon(Icons.visibility_outlined, size: 18),
              label: const Text('Pausa occhi di 20 secondi'),
            ),
        ],
      ),
    );
    Widget reminder({
      required String title,
      required String text,
      required IconData icon,
      required bool on,
      required int every,
      required List<int> choices,
      required WellbeingSettings Function(bool on, int every) change,
      required Key key,
    }) => Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: glassPlate(p, on: on),
      child: Row(
        children: [
          Icon(icon, color: on ? p.a : Colors.white38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(text, style: _muted.copyWith(fontSize: 12)),
              ],
            ),
          ),
          DropdownButton<int>(
            value: choices.contains(every) ? every : choices.first,
            underline: const SizedBox(),
            items: [
              for (final c in choices)
                DropdownMenuItem(value: c, child: Text('ogni $c min')),
            ],
            onChanged: on ? (v) => _set(change(on, v ?? every)) : null,
          ),
          Switch(key: key, value: on, onChanged: (v) => _set(change(v, every))),
        ],
      ),
    );
    return ListView(
      children: [
        LayoutBuilder(
          builder: (context, box) => box.maxWidth > 640
              ? IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: waterCard),
                      const SizedBox(width: 12),
                      Expanded(child: screenCard),
                    ],
                  ),
                )
              : Column(
                  children: [waterCard, const SizedBox(height: 12), screenCard],
                ),
        ),
        const SizedBox(height: 14),
        Text(
          'Ti ricordo solo mentre usi il PC, mai durante giochi, Focus o '
          'chiamate.',
          style: _muted.copyWith(fontSize: 12),
        ),
        const SizedBox(height: 8),
        reminder(
          title: 'Occhi',
          text: 'Venti secondi lontano dallo schermo',
          icon: Icons.visibility_outlined,
          on: s.eyes,
          every: s.eyesEvery,
          choices: const [20, 30, 40, 60],
          change: (on, e) => s.copyWith(eyes: on, eyesEvery: e),
          key: const Key('wb-eyes'),
        ),
        reminder(
          title: 'Acqua',
          text: 'Dalle 9 alle 21, finché non arrivi all\'obiettivo',
          icon: Icons.water_drop_outlined,
          on: s.water,
          every: s.waterEvery,
          choices: const [45, 60, 75, 90, 120],
          change: (on, e) => s.copyWith(water: on, waterEvery: e),
          key: const Key('wb-water'),
        ),
        reminder(
          title: 'Postura',
          text: 'Schiena, spalle, alzarsi un attimo',
          icon: Icons.accessibility_new,
          on: s.posture,
          every: s.postureEvery,
          choices: const [30, 45, 50, 60, 90],
          change: (on, e) => s.copyWith(posture: on, postureEvery: e),
          key: const Key('wb-posture'),
        ),
      ],
    );
  }
}

// ---- Backup ------------------------------------------------------------------

Future<void> openBackupPanel(BuildContext c, Dashboard d, LookPalette p) =>
    openGlassPanel(
      c,
      palette: p,
      title: 'Backup della memoria',
      icon: Icons.shield_outlined,
      maxWidth: 760,
      child: (_) => BackupPanel(backup: d.backup!, palette: p),
    );

class BackupPanel extends StatefulWidget {
  const BackupPanel({super.key, required this.backup, required this.palette});
  final AutoBackup backup;
  final LookPalette palette;

  @override
  State<BackupPanel> createState() => _BackupPanelState();
}

class _BackupPanelState extends State<BackupPanel> {
  bool _hasPw = false, _auto = true, _busy = false;
  int _every = 7;
  DateTime? _last;
  List<File> _files = const [];
  String? _msg;

  AutoBackup get _b => widget.backup;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final pw = await _b.hasPassword().catchError((Object _) => false);
    final auto = await _b.auto();
    final every = await _b.every();
    final last = await _b.last();
    final files = await _b.list();
    if (!mounted) return;
    setState(() {
      _hasPw = pw;
      _auto = auto;
      _every = every;
      _last = last;
      _files = files;
    });
  }

  Future<String?> _askPassword(String title, {bool twice = false}) =>
      showDialog<String>(
        context: context,
        builder: (_) => _PasswordDialog(title: title, twice: twice),
      );

  Future<void> _do(Future<String> Function() job) async {
    setState(() => _busy = true);
    String msg;
    try {
      msg = await job();
    } catch (e) {
      msg = 'Non riesco: ${e is FormatException ? e.message : e}.';
    }
    await _load();
    if (mounted) {
      setState(() {
        _busy = false;
        _msg = msg;
      });
    }
  }

  Future<void> _setPassword() async {
    final pw = await _askPassword('Password dei backup', twice: true);
    if (pw == null) return;
    await _do(() async {
      await _b.setPassword(pw);
      return 'Password salvata in modo sicuro su questo dispositivo. '
          'Scrivila anche da qualche parte: senza, i backup non si aprono.';
    });
  }

  Future<void> _restore(File f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rimettere questo backup?'),
        content: Text(
          'Le voci con lo stesso nome tornano come nel backup del '
          '${_dmyFile(f)}; le altre restano.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Rimetti'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _do(() async {
      try {
        return 'Rimesse ${await _b.restore(f)} voci.';
      } on FormatException {
        if (!mounted) rethrow;
        final pw = await _askPassword('Password di quel backup');
        if (pw == null) return 'Lasciato com\'era.';
        return 'Rimesse ${await _b.restore(f, password: pw)} voci.';
      }
    });
  }

  static String _dmyFile(File f) {
    final t = f.lastModifiedSync();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.day)}/${two(t.month)}/${t.year} alle '
        '${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final last = _last;
    final days = last == null ? null : DateTime.now().difference(last).inDays;
    final ok = days != null && days <= _every;
    return ListView(
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: glassPlate(p, on: ok),
          child: Row(
            children: [
              Icon(
                ok ? Icons.verified_user_outlined : Icons.shield_moon_outlined,
                size: 42,
                color: ok ? p.a : Colors.amberAccent,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      last == null
                          ? 'Nessun backup ancora'
                          : days == 0
                          ? 'Ultimo backup: oggi'
                          : 'Ultimo backup: $days giorni fa',
                      key: const Key('backup-status'),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w300,
                      ),
                    ),
                    Text(
                      'Cifrato con la tua password (AES-256). Nella '
                      'cartella Documenti › AuraOS.',
                      style: _muted.copyWith(fontSize: 12),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                key: const Key('backup-now'),
                onPressed: _busy
                    ? null
                    : _hasPw
                    ? () => _do(() async {
                        final f = await _b.runNow();
                        return 'Fatto: ${f.uri.pathSegments.last}';
                      })
                    : _setPassword,
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.backup_outlined, size: 18),
                label: Text(_hasPw ? 'Fai ora' : 'Imposta password'),
              ),
            ],
          ),
        ),
        if (_msg case final m?)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(m, key: const Key('backup-msg')),
          ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 6, 8, 10),
          decoration: glassPlate(p, on: _auto && _hasPw),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Backup automatico',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Switch(
                    key: const Key('backup-auto'),
                    value: _auto && _hasPw,
                    onChanged: _hasPw
                        ? (v) async {
                            await _b.setAuto(v);
                            await _load();
                          }
                        : null,
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final (n, label) in const [
                    (1, 'Ogni giorno'),
                    (7, 'Ogni settimana'),
                    (30, 'Ogni mese'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: _every == n,
                      onSelected: _hasPw && _auto
                          ? (_) async {
                              await _b.setEvery(n);
                              await _load();
                            }
                          : null,
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _hasPw
                    ? 'Tengo gli ultimi ${AutoBackup.keep} automatici; i tuoi '
                          'restano tutti.'
                    : 'Prima scegli una password: resta solo su questo '
                          'dispositivo, nel suo archivio sicuro.',
                style: _muted.copyWith(fontSize: 12),
              ),
              if (_hasPw)
                TextButton(
                  onPressed: _setPassword,
                  child: const Text('Cambia password'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'BACKUP NELLA CARTELLA',
          style: _muted.copyWith(fontSize: 10.5, letterSpacing: 2),
        ),
        const SizedBox(height: 6),
        if (_files.isEmpty)
          Text('Ancora nessuno.', style: _muted)
        else
          for (final f in _files.take(12))
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
              decoration: glassPlate(p),
              child: Row(
                children: [
                  Icon(
                    f.path.contains('aura-backup-auto-')
                        ? Icons.schedule
                        : Icons.person_outline,
                    size: 18,
                    color: Colors.white54,
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(_dmyFile(f))),
                  Text(
                    '${(f.lengthSync() / 1024).ceil()} KB',
                    style: _muted.copyWith(fontSize: 12),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _restore(f),
                    child: const Text('Rimetti'),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

/// Asks a password (twice to set one); owns its fields, so they live as
/// long as the dialog's closing animation.
class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.title, this.twice = false});
  final String title;
  final bool twice;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _a = TextEditingController(), _b = TextEditingController();
  String? _err;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  void _ok() {
    if (_a.text.length < 6) {
      setState(() => _err = 'Almeno 6 caratteri.');
    } else if (widget.twice && _a.text != _b.text) {
      setState(() => _err = 'Le due password non coincidono.');
    } else {
      Navigator.pop(context, _a.text);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: const Key('backup-pw'),
          controller: _a,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Password'),
        ),
        if (widget.twice)
          TextField(
            key: const Key('backup-pw2'),
            controller: _b,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Ripetila'),
          ),
        if (_err case final e?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(e, style: const TextStyle(color: Colors.redAccent)),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annulla'),
      ),
      FilledButton(
        key: const Key('backup-pw-ok'),
        onPressed: _ok,
        child: const Text('OK'),
      ),
    ],
  );
}
