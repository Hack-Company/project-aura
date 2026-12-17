/// The glass panels of the newer features (notes, focus, PC monitor...),
/// opened from the command palette, from a home widget or by Aura.
library;

import 'dart:async';

import 'package:aura_core/aura_core.dart' show QuickNote, QuickNotes;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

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
