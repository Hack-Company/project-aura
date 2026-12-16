import 'package:material_ui/material_ui.dart';

import 'adapters/store.dart';

/// Settings: Aura Plus. Until the stores are set up for launch it only
/// says so; everything stays free meanwhile.
class StoreTile extends StatefulWidget {
  const StoreTile({super.key, this.store});

  final AuraStore? store;

  @override
  State<StoreTile> createState() => _StoreTileState();
}

class _StoreTileState extends State<StoreTile> {
  AuraStore get _s => widget.store ?? AuraStore.instance;

  @override
  void initState() {
    super.initState();
    _s.addListener(_changed);
  }

  @override
  void dispose() {
    _s.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(color: Colors.white60);
    final s = _s;
    final subs = [
      for (final p in s.products)
        if (!p.id.startsWith(AuraStore.widgetPrefix)) p,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          s.plus
              ? 'Aura Plus è attivo. Grazie!'
              : 'Aura Plus: cervello online senza chiave tua, widget extra e '
                    'tutte le novità per primo.',
          key: const Key('store-status'),
        ),
        const SizedBox(height: 6),
        if (!s.plus && subs.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final p in subs)
                FilledButton.tonal(
                  onPressed: () => s.buy(p),
                  child: Text(
                    '${p.title.split('(').first.trim()} · ${p.price}',
                  ),
                ),
            ],
          )
        else if (!s.plus)
          const Text(
            'Gli abbonamenti arriveranno con il lancio: per ora è tutto '
            'gratis.',
            style: muted,
          ),
        if (s.available)
          TextButton(
            onPressed: s.restore,
            child: const Text('Ripristina acquisti'),
          ),
        if (s.message != null) Text(s.message!, style: muted),
      ],
    );
  }
}
