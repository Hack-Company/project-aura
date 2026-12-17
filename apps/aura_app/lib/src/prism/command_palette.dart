/// The command palette (Ctrl+Space): type a few letters to find any panel,
/// page or action of Aura and run it; anything else goes to Aura as a
/// question.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'glass.dart';
import 'look_palette.dart';

/// One thing the palette can run.
class PaletteEntry {
  const PaletteEntry({
    required this.title,
    required this.icon,
    required this.run,
    this.subtitle = '',
    this.keywords = '',
    this.group = 'Azioni',
  });
  final String title, subtitle, keywords, group;
  final IconData icon;
  final void Function() run;
}

/// Lower case, no accents: "Città" matches "citta".
String paletteFold(String s) {
  const from = 'àáâäèéêëìíîïòóôöùúûü';
  const to = 'aaaaeeeeiiiioooouuuu';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b.toString();
}

/// The entries that match every word of [query], best first: title
/// starts, then title contains, then keywords.
List<PaletteEntry> paletteFilter(List<PaletteEntry> all, String query) {
  final words = paletteFold(
    query,
  ).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return all;
  final scored = <(int, PaletteEntry)>[];
  for (final e in all) {
    final title = paletteFold(e.title);
    final rest = paletteFold('${e.subtitle} ${e.keywords} ${e.group}');
    var score = 0;
    var ok = true;
    for (final w in words) {
      if (title.startsWith(w) || title.contains(' $w')) {
        score += 3;
      } else if (title.contains(w)) {
        score += 2;
      } else if (rest.contains(w)) {
        score += 1;
      } else {
        ok = false;
        break;
      }
    }
    if (ok) scored.add((score, e));
  }
  scored.sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final s in scored) s.$2];
}

Future<void> showCommandPalette(
  BuildContext context, {
  required LookPalette palette,
  required List<PaletteEntry> entries,
  required void Function(String text) onAsk,
}) => showGeneralDialog<void>(
  context: context,
  barrierDismissible: true,
  barrierLabel: 'Chiudi',
  barrierColor: const Color(0x2A000000),
  transitionDuration: const Duration(milliseconds: 140),
  pageBuilder: (context, _, _) => BackdropGroup(
    child: SafeArea(
      child: Align(
        alignment: const Alignment(0, -0.55),
        child: Material(
          type: MaterialType.transparency,
          child: CommandPalette(
            palette: palette,
            entries: entries,
            onAsk: onAsk,
          ),
        ),
      ),
    ),
  ),
  transitionBuilder: (context, a, _, child) => FadeTransition(
    opacity: a,
    child: SlideTransition(
      position: Tween(
        begin: const Offset(0, -0.02),
        end: Offset.zero,
      ).animate(a),
      child: child,
    ),
  ),
);

class CommandPalette extends StatefulWidget {
  const CommandPalette({
    super.key,
    required this.palette,
    required this.entries,
    required this.onAsk,
  });
  final LookPalette palette;
  final List<PaletteEntry> entries;
  final void Function(String text) onAsk;

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  final _field = TextEditingController();
  final _scroll = ScrollController();
  var _index = 0;
  late List<PaletteEntry> _shown = widget.entries;

  @override
  void dispose() {
    _field.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filter(String q) => setState(() {
    _shown = paletteFilter(widget.entries, q);
    _index = 0;
  });

  /// Rows: the matches, then "ask Aura" when something is typed.
  int get _rows => _shown.length + (_field.text.trim().isEmpty ? 0 : 1);

  void _run(int i) {
    Navigator.of(context).pop();
    if (i < _shown.length) {
      _shown[i].run();
    } else {
      widget.onAsk(_field.text.trim());
    }
  }

  void _move(int d) {
    if (_rows == 0) return;
    setState(() => _index = (_index + d) % _rows);
    // Keep the selection in view (rows are 52 high).
    final y = _index * 52.0;
    if (_scroll.hasClients) {
      final top = _scroll.offset, h = _scroll.position.viewportDimension;
      if (y < top) _scroll.jumpTo(y);
      if (y + 52 > top + h) _scroll.jumpTo(y + 52 - h);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final size = MediaQuery.sizeOf(context);
    final q = _field.text.trim();
    return Glass(
      palette: p,
      width: size.width < 720 ? size.width - 24 : 680,
      radius: 22,
      padding: const EdgeInsets.all(10),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).pop(),
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('palette-field'),
              controller: _field,
              autofocus: true,
              style: const TextStyle(fontSize: 18),
              decoration: InputDecoration(
                hintText: 'Cerca una funzione o chiedi ad Aura…',
                prefixIcon: Icon(Icons.search, color: p.a),
                suffixText: 'Ctrl+Spazio',
                suffixStyle: const TextStyle(
                  fontSize: 11,
                  color: Colors.white38,
                ),
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.06),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: _filter,
              onSubmitted: (_) {
                if (_rows > 0) _run(_index);
              },
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: size.height * 0.5),
              child: ListView.builder(
                controller: _scroll,
                shrinkWrap: true,
                itemCount: _rows,
                itemExtent: 52,
                itemBuilder: (context, i) {
                  final on = i == _index;
                  final ask = i >= _shown.length;
                  final e = ask ? null : _shown[i];
                  return InkWell(
                    key: Key('palette-row-$i'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _run(i),
                    onHover: (h) {
                      if (h) setState(() => _index = i);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: on ? p.a.withValues(alpha: 0.16) : null,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            ask ? Icons.auto_awesome : e!.icon,
                            size: 20,
                            color: on ? p.a : Colors.white70,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ask ? 'Chiedi ad Aura: "$q"' : e!.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (!ask && e!.subtitle.isNotEmpty)
                                  Text(
                                    e.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Colors.white54,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (!ask)
                            Text(
                              e!.group,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.white38,
                              ),
                            ),
                          if (on)
                            const Padding(
                              padding: EdgeInsets.only(left: 8),
                              child: Icon(
                                Icons.keyboard_return,
                                size: 16,
                                color: Colors.white38,
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
