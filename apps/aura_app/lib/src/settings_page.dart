import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.brain, required this.store});
  final AuraBrain brain;
  final MemoryStore store;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AuraSettings? _s;

  @override
  void initState() {
    super.initState();
    AuraSettings.load(widget.store).then((s) => setState(() => _s = s));
  }

  Future<void> _update(AuraSettings s) async {
    setState(() => _s = s);
    s.applyTo(widget.brain);
    await s.save(widget.store);
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: const Text('Impostazioni')),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Ironia', style: Theme.of(context).textTheme.titleMedium),
                Slider(
                  key: const Key('irony'),
                  value: s.irony,
                  divisions: 4,
                  label: switch (s.irony) {
                    < 0.2 => 'Seria',
                    < 0.5 => 'Garbata',
                    < 0.8 => 'Pungente',
                    _ => 'Senza filtri',
                  },
                  onChanged: (v) => _update(s.copyWith(irony: v)),
                ),
                const SizedBox(height: 16),
                Text('Quanto spesso posso intervenire di mia iniziativa',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                SegmentedButton<Chattiness>(
                  segments: const [
                    ButtonSegment(value: Chattiness.minimal, label: Text('Poco')),
                    ButtonSegment(value: Chattiness.balanced, label: Text('Il giusto')),
                    ButtonSegment(value: Chattiness.talkative, label: Text('Spesso')),
                  ],
                  selected: {s.chattiness},
                  onSelectionChanged: (v) => _update(s.copyWith(chattiness: v.first)),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Le emergenze (chiamate, impegni imminenti) passano sempre, '
                  'anche con "Poco".',
                  style: TextStyle(color: Colors.white60),
                ),
              ],
            ),
    );
  }
}
