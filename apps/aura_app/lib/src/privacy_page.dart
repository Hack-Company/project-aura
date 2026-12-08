import 'package:flutter/foundation.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// "I miei dati": everything Aura remembers, with delete, export, erase.
class PrivacyPage extends StatefulWidget {
  const PrivacyPage({super.key, required this.store});
  final MemoryStore store;

  @override
  State<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<PrivacyPage> {
  Map<String, String> _data = const {};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final d = await widget.store.all();
    if (mounted) setState(() => _data = d);
  }

  Future<void> _delete(String key) async {
    await widget.store.forget(key);
    await _reload();
  }

  Future<void> _export() async {
    await Clipboard.setData(ClipboardData(text: await widget.store.exportJson()));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Dati copiati negli appunti (JSON).')));
    }
  }

  Future<void> _eraseAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cancellare tutto?'),
        content: const Text('Aura dimenticherà tutto quello che sa di te. Non si può annullare.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cancella')),
        ],
      ),
    );
    if (ok == true) {
      await widget.store.eraseAll();
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final facts = _data.entries
        .where((e) => e.key.startsWith(AuraBrain.factPrefix))
        .toList()
      ..sort((a, b) => b.key.compareTo(a.key));
    return Scaffold(
      appBar: AppBar(title: const Text('I miei dati')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Tutto quello che Aura ricorda resta su questo dispositivo, cifrato. '
            'Al cloud arrivano solo richieste anonimizzate, mai salute, posizione o messaggi.',
            style: TextStyle(color: Colors.white70),
          ),
          if (kIsWeb)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Nella versione web la voce passa dal riconoscimento del browser: '
                'su Chrome l\'audio viene elaborato da Google. Per la massima '
                'riservatezza usa l\'app su telefono o PC con l\'ascolto offline.',
                style: TextStyle(color: Colors.orangeAccent),
              ),
            ),
          const SizedBox(height: 16),
          Text('Cose che ricordo (${facts.length})',
              style: Theme.of(context).textTheme.titleMedium),
          if (facts.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Niente. Di\' "Aura, ricordati che..." per insegnarmi qualcosa.'),
            ),
          for (final f in facts)
            ListTile(
              title: Text(f.value),
              trailing: IconButton(
                  tooltip: 'Dimentica',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(f.key)),
            ),
          const Divider(height: 32),
          OutlinedButton.icon(
              key: const Key('export'),
              onPressed: _export,
              icon: const Icon(Icons.download_outlined),
              label: const Text('Esporta i miei dati')),
          const SizedBox(height: 8),
          FilledButton.icon(
              key: const Key('erase'),
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              onPressed: _eraseAll,
              icon: const Icon(Icons.delete_forever),
              label: const Text('Cancella tutto')),
        ],
      ),
    );
  }
}
