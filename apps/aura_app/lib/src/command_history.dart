// The user's recent requests, typed or spoken, to repeat with one click.

import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

import 'prism/glass.dart';
import 'prism/look_palette.dart';

class CommandHistory {
  CommandHistory(this._mem);
  final MemoryStore? _mem;
  static const key = 'history:commands';
  static const max = 30;

  final items = ValueNotifier<List<String>>(const []);
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await _mem?.recall(key);
      if (raw != null) {
        items.value = [for (final s in jsonDecode(raw) as List) '$s'];
      }
    } catch (_) {}
  }

  /// Newest first, no duplicates (a repeat moves to the top), no fillers.
  Future<void> add(String text) async {
    final t = text.trim();
    if (t.length < 3 || AuraBrain.isFiller(t)) return;
    await load();
    final next = [
      t,
      for (final s in items.value)
        if (s.toLowerCase() != t.toLowerCase()) s,
    ].take(max).toList();
    items.value = next;
    await _mem?.remember(key, jsonEncode(next));
  }

  Future<void> clear() async {
    items.value = const [];
    await _mem?.forget(key);
  }
}

/// Glass sheet with the recent requests: a tap asks again.
Future<void> showCommandHistory(
  BuildContext context, {
  required CommandHistory history,
  required LookPalette palette,
  required void Function(String text) onPick,
}) async {
  await history.load();
  if (!context.mounted) return;
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Chiudi',
    barrierColor: const Color(0x66000000),
    pageBuilder: (ctx, _, _) => BackdropGroup(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
          child: Material(
            type: MaterialType.transparency,
            child: Glass(
              key: const Key('history-panel'),
              palette: palette,
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
              child: ValueListenableBuilder(
                valueListenable: history.items,
                builder: (ctx, list, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Richieste recenti',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (list.isNotEmpty)
                          TextButton(
                            key: const Key('history-clear'),
                            onPressed: history.clear,
                            child: const Text('Svuota'),
                          ),
                        IconButton(
                          tooltip: 'Chiudi',
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                    if (list.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(
                          'Ancora niente: quello che chiedi ad Aura, a voce o '
                          'scritto, compare qui per rifarlo con un clic.',
                          style: TextStyle(color: Colors.white70),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            for (final (i, t) in list.indexed)
                              ListTile(
                                key: Key('history-$i'),
                                dense: true,
                                leading: const Icon(Icons.replay, size: 18),
                                title: Text(
                                  t,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: () {
                                  Navigator.of(ctx).pop();
                                  onPick(t);
                                },
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
