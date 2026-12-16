import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart' hide Adaptation;

/// "Cosa ho imparato": the style and lessons Aura learned while talking and
/// resting. Everything visible, everything deletable.
class LearnedPage extends StatefulWidget {
  const LearnedPage({super.key, required this.adapt});

  final Adaptation adapt;

  @override
  State<LearnedPage> createState() => _LearnedPageState();
}

class _LearnedPageState extends State<LearnedPage> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    widget.adapt.load().then((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.adapt;
    const muted = TextStyle(color: Colors.white60);
    final style = a.style.notes();
    final lessons = [...a.lessons.asMap().entries]
      ..sort((x, y) => y.value.weight.compareTo(x.value.weight));
    return Scaffold(
      appBar: AppBar(title: const Text('Cosa ho imparato')),
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Imparo da come mi parli: quando mi correggi, mi dai una '
                  'regola, mi interrompi o mi dici "brava". Le lezioni che '
                  'non servono si spengono da sole. Tutto resta cifrato qui.',
                  style: muted,
                ),
                const SizedBox(height: 16),
                Text('Stile', style: Theme.of(context).textTheme.titleSmall),
                if (style.isEmpty)
                  const Text('Il mio stile di sempre.', style: muted)
                else
                  for (final s in style) Text('• $s'),
                if (style.isNotEmpty)
                  TextButton(
                    key: const Key('learned-reset-style'),
                    onPressed: () async {
                      await a.resetStyle();
                      setState(() {});
                    },
                    child: const Text('Torna allo stile di sempre'),
                  ),
                const SizedBox(height: 16),
                Text(
                  'Lezioni e regole (${a.lessons.length})',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                if (lessons.isEmpty)
                  const Text('Ancora nessuna.', style: muted),
                for (final e in lessons)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(e.value.rule),
                    subtitle: Text(
                      e.value.global
                          ? 'Sempre · forza ${e.value.weight.toStringAsFixed(1)}'
                          : 'Per domande come «${e.value.when}» · forza '
                                '${e.value.weight.toStringAsFixed(1)}',
                      style: muted,
                    ),
                    trailing: IconButton(
                      tooltip: 'Dimentica',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await a.forget(e.key);
                        setState(() {});
                      },
                    ),
                  ),
              ],
            ),
    );
  }
}
