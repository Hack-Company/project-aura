import 'package:aura_cloud/aura_cloud.dart';
import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

import 'adapters/claude_key.dart';

/// Settings: the user's own Anthropic API key, kept encrypted on the phone.
/// With it Aura thinks with Claude, acts and searches the web.
class ClaudeKeyTile extends StatefulWidget {
  const ClaudeKeyTile({super.key, required this.onChanged});

  /// Re-applies the engines after the key changes.
  final Future<void> Function() onChanged;

  @override
  State<ClaudeKeyTile> createState() => _ClaudeKeyTileState();
}

class _ClaudeKeyTileState extends State<ClaudeKeyTile> {
  final _field = TextEditingController();
  bool? _has;
  String? _status;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ClaudeKey.read().then((k) {
      if (mounted) setState(() => _has = k != null);
    });
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final k = _field.text.trim();
    if (k.isEmpty) return;
    setState(() => _busy = true);
    await ClaudeKey.write(k);
    _field.clear();
    await widget.onChanged();
    if (!mounted) return;
    setState(() {
      _has = true;
      _busy = false;
    });
    await _test();
  }

  Future<void> _remove() async {
    await ClaudeKey.write(null);
    await widget.onChanged();
    if (mounted) {
      setState(() {
        _has = false;
        _status = 'Chiave rimossa.';
      });
    }
  }

  /// A tiny real request: says at once if the key or the credit is wrong.
  Future<void> _test() async {
    setState(() {
      _busy = true;
      _status = 'Provo a parlare con Claude…';
    });
    final client = ClaudeLlmClient(apiKey: ClaudeKey.read, webSearch: false);
    String status;
    try {
      final reply = await client
          .stream(
            LlmRequest(
              system: 'Rispondi con una sola parola.',
              turns: [Turn(TurnRole.user, 'Di\' "pronta".', at: DateTime.now())],
              maxTokens: 16,
            ),
          )
          .map((d) => d.text)
          .join()
          .timeout(const Duration(seconds: 20));
      status = 'Collegata a Claude: "${reply.trim()}".';
    } catch (e) {
      status = 'Non funziona: $e';
    } finally {
      client.close();
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _status = status;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final has = _has;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          has == null
              ? '…'
              : has
              ? 'Penso con Claude: risposte vere, azioni sul telefono e '
                    'ricerche sul web. La chiave resta cifrata qui.'
              : 'Incolla la tua chiave API Anthropic: resta cifrata sul '
                    'telefono e non passa da nessun altro.',
          style: const TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 8),
        if (has == false) ...[
          TextField(
            key: const Key('claude-key'),
            controller: _field,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Chiave API (sk-ant-…)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('claude-key-save'),
            onPressed: _busy ? null : _save,
            child: const Text('Collega'),
          ),
        ],
        if (has == true)
          Row(
            children: [
              FilledButton.tonal(
                onPressed: _busy ? null : _test,
                child: const Text('Prova'),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _busy ? null : _remove,
                child: const Text('Rimuovi chiave'),
              ),
            ],
          ),
        if (_status != null) ...[
          const SizedBox(height: 4),
          Text(_status!, key: const Key('claude-status')),
        ],
      ],
    );
  }
}
