import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

import 'home_widgets.dart';

/// Menu "Widget": each one on or off, left or right, in the order chosen
/// by dragging. Changes show on the home right away.
class WidgetsPage extends StatefulWidget {
  const WidgetsPage({
    super.key,
    required this.store,
    required this.specs,
    required this.layout,
  });

  final MemoryStore store;
  final List<AuraWidgetSpec> specs;
  final ValueNotifier<WidgetLayout> layout;

  @override
  State<WidgetsPage> createState() => _WidgetsPageState();
}

class _WidgetsPageState extends State<WidgetsPage> {
  WidgetLayout get _l => widget.layout.value;

  Future<void> _change(void Function(WidgetLayout l) f) async {
    final l = _l;
    final next = WidgetLayout(
      order: [...l.order],
      off: {...l.off},
      side: {...l.side},
    );
    f(next);
    widget.layout.value = next;
    setState(() {});
    await next.save(widget.store);
  }

  @override
  Widget build(BuildContext context) {
    final byId = {for (final s in widget.specs) s.id: s};
    final ids = [
      for (final id in _l.order)
        if (byId.containsKey(id)) id,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Widget')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Accendi i widget che vuoi in home, scegli il lato e trascinali '
            'per cambiare l\'ordine.',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 12),
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: true,
            onReorderItem: (from, to) => _change((l) {
              final moved = [...ids];
              moved.insert(to, moved.removeAt(from));
              l.order
                ..removeWhere(moved.contains)
                ..insertAll(0, moved);
            }),
            children: [
              for (final id in ids)
                Card(
                  key: ValueKey(id),
                  color: const Color(0xFF0E1424),
                  child: ListTile(
                    leading: Icon(byId[id]!.icon),
                    title: Text(byId[id]!.title),
                    subtitle: Text(
                      byId[id]!.description,
                      style: const TextStyle(color: Colors.white60),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SegmentedButton<WidgetSide>(
                          key: Key('widget-side-$id'),
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: WidgetSide.left,
                              label: Text('Sx'),
                            ),
                            ButtonSegment(
                              value: WidgetSide.right,
                              label: Text('Dx'),
                            ),
                          ],
                          selected: {_l.side[id] ?? byId[id]!.side},
                          onSelectionChanged: (v) =>
                              _change((l) => l.side[id] = v.first),
                        ),
                        const SizedBox(width: 8),
                        Switch(
                          key: Key('widget-$id'),
                          value: _l.isOn(id),
                          onChanged: (on) => _change(
                            (l) => on ? l.off.remove(id) : l.off.add(id),
                          ),
                        ),
                        const SizedBox(width: 28),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          const ListTile(
            leading: Icon(Icons.storefront_outlined),
            title: Text('Altri widget'),
            subtitle: Text(
              'Arriveranno nello Store di AuraOS: quelli acquistati '
              'compariranno qui, da accendere come gli altri.',
              style: TextStyle(color: Colors.white60),
            ),
          ),
        ],
      ),
    );
  }
}
