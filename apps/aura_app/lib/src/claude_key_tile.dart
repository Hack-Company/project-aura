import 'dart:async';
import 'dart:io';

import 'package:aura_cloud/aura_cloud.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'adapters/claude_key.dart';

/// Settings: the user's own online brain. Claude or any service with an
/// OpenAI-compatible API (OpenAI, Gemini, Mistral, OpenRouter, Groq,
/// DeepSeek, a local Ollama, or any address). The key stays encrypted here.
class ClaudeKeyTile extends StatefulWidget {
  const ClaudeKeyTile({super.key, required this.onChanged});

  /// Re-applies the engines after the settings change.
  final Future<void> Function() onChanged;

  @override
  State<ClaudeKeyTile> createState() => _ClaudeKeyTileState();
}

class _ClaudeKeyTileState extends State<ClaudeKeyTile> {
  final _field = TextEditingController();
  final _url = TextEditingController();
  final _fast = TextEditingController();
  final _smart = TextEditingController();
  CloudConfig? _conf;
  bool? _has;
  String? _status;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await ClaudeKey.config();
    final k = await ClaudeKey.read();
    if (!mounted) return;
    setState(() {
      _conf = c;
      _has = k != null;
      _url.text = c.baseUrl;
      _fast.text = c.modelFast;
      _smart.text = c.modelSmart;
    });
  }

  /// A free Google key, as AI Studio shows it.
  static final geminiKey = RegExp(r'AIza[0-9A-Za-z_\-]{35}');
  static const geminiKeyPage = 'https://aistudio.google.com/apikey';
  Timer? _watch;

  /// "Attiva cervello gratuito": Gemini is chosen, the key page opens, and
  /// the key is taken from the clipboard as soon as the user copies it.
  /// The only thing left to the user is signing in and pressing Copy.
  Future<void> _freeBrain() async {
    await ClaudeKey.saveConfig(const CloudConfig(provider: 'gemini'));
    await _load();
    if (!kIsWeb && Platform.isWindows) {
      await Process.start('rundll32', [
        'url.dll,FileProtocolHandler',
        geminiKeyPage,
      ]);
    }
    if (!mounted) return;
    setState(
      () => _status =
          'Si è aperta la pagina di Google: accedi, premi "Create API key" '
          '(o "Crea chiave API") e poi "Copia". Al resto penso io.',
    );
    _watch?.cancel();
    var left = 600;
    _watch = Timer.periodic(const Duration(seconds: 1), (t) async {
      if (--left <= 0) {
        t.cancel();
        if (mounted) {
          setState(
            () => _status =
                'Non ho visto nessuna chiave copiata. Riprova quando vuoi.',
          );
        }
        return;
      }
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      final m = text == null ? null : geminiKey.firstMatch(text);
      if (m == null) return;
      t.cancel();
      await ClaudeKey.write(m.group(0));
      // The key does not stay in the clipboard.
      await Clipboard.setData(const ClipboardData(text: ''));
      await widget.onChanged();
      if (!mounted) return;
      setState(() => _has = true);
      await _test();
    });
  }

  @override
  void dispose() {
    _watch?.cancel();
    _field.dispose();
    _url.dispose();
    _fast.dispose();
    _smart.dispose();
    super.dispose();
  }

  Future<void> _pickProvider(String? id) async {
    if (id == null || id == _conf?.provider) return;
    await ClaudeKey.saveConfig(CloudConfig(provider: id));
    _status = null;
    await _load();
    await widget.onChanged();
  }

  Future<void> _saveDetails() async {
    final c = _conf ?? const CloudConfig();
    await ClaudeKey.saveConfig(
      CloudConfig(
        provider: c.provider,
        baseUrl: _url.text.trim(),
        modelFast: _fast.text.trim(),
        modelSmart: _smart.text.trim(),
      ),
    );
    await _load();
    await widget.onChanged();
  }

  Future<void> _save() async {
    final k = _field.text.trim();
    setState(() => _busy = true);
    await _saveDetails();
    if (k.isNotEmpty) await ClaudeKey.write(k);
    _field.clear();
    await widget.onChanged();
    if (!mounted) return;
    setState(() {
      _has = k.isNotEmpty || _has == true;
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

  /// A tiny real request: says at once if the key, address or credit is
  /// wrong.
  Future<void> _test() async {
    final name = _conf?.info.name ?? 'il servizio';
    setState(() {
      _busy = true;
      _status = 'Provo a parlare con $name…';
    });
    final client = await ClaudeKey.client(webSearch: false);
    String status;
    if (client == null) {
      status = 'Manca qualcosa: controlla chiave, indirizzo e modello.';
    } else {
      try {
        final reply = await client
            .stream(
              LlmRequest(
                system: 'Rispondi con una sola parola.',
                turns: [
                  Turn(TurnRole.user, 'Di\' "pronta".', at: DateTime.now()),
                ],
                maxTokens: 16,
              ),
            )
            .map((d) => d.text)
            .join()
            .timeout(const Duration(seconds: 25));
        status = 'Collegata a $name: "${reply.trim()}".';
      } catch (e) {
        status = 'Non funziona: $e';
      } finally {
        switch (client) {
          case ClaudeLlmClient c:
            c.close();
          case OpenAiCompatLlmClient c:
            c.close();
        }
      }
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
    final c = _conf;
    if (c == null || has == null) return const Text('…');
    final p = c.info;
    final custom = p.id == 'custom';
    final needsKey = p.needsKey || custom;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!(has && p.id == 'gemini')) ...[
          FilledButton.icon(
            key: const Key('free-brain'),
            onPressed: _busy ? null : _freeBrain,
            icon: const Icon(Icons.bolt),
            label: const Text('Attiva cervello gratuito (Google Gemini)'),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 4, 4, 12),
            child: Text(
              'Molto più sveglia del cervello sul PC, gratis con il tuo '
              'account Google. Se il limite giornaliero gratuito finisce o '
              'manca la rete, risponde il cervello del PC. Nel piano '
              'gratuito Google può usare le conversazioni per migliorare i '
              'suoi servizi.',
              style: TextStyle(color: Colors.white60, fontSize: 12.5),
            ),
          ),
        ],
        DropdownButtonFormField<String>(
          key: const Key('cloud-provider'),
          initialValue: p.id,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Servizio',
            border: OutlineInputBorder(),
          ),
          items: [
            for (final x in CloudProvider.all)
              DropdownMenuItem(value: x.id, child: Text(x.name)),
          ],
          onChanged: _busy ? null : _pickProvider,
        ),
        const SizedBox(height: 8),
        Text(
          has || !p.needsKey && !custom
              ? 'Penso con ${p.name}: risposte vere, azioni e ricerche. '
                    'La chiave resta cifrata qui.'
              : 'Incolla la tua chiave API${p.keyHint.isEmpty ? '' : ' (da ${p.keyHint})'}: '
                    'resta cifrata sul dispositivo e non passa da nessun '
                    'altro.',
          style: const TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 8),
        if (custom || p.id == 'ollama') ...[
          TextField(
            key: const Key('cloud-url'),
            controller: _url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Indirizzo API',
              hintText: p.baseUrl.isEmpty ? 'https://…/v1' : p.baseUrl,
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => _saveDetails(),
          ),
          const SizedBox(height: 8),
        ],
        ExpansionTile(
          key: const Key('cloud-models'),
          tilePadding: EdgeInsets.zero,
          initiallyExpanded: custom,
          title: Text('Modelli: ${c.fast.isEmpty ? 'da scegliere' : c.fast}'),
          children: [
            TextField(
              key: const Key('cloud-model-fast'),
              controller: _fast,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Modello veloce',
                hintText: p.modelFast,
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (_) => _saveDetails(),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('cloud-model-smart'),
              controller: _smart,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Modello per le cose difficili',
                hintText: p.modelSmart.isEmpty
                    ? 'come il veloce'
                    : p.modelSmart,
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (_) => _saveDetails(),
            ),
            const SizedBox(height: 8),
          ],
        ),
        if (!has && needsKey) ...[
          TextField(
            key: const Key('claude-key'),
            controller: _field,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: custom ? 'Chiave API (se serve)' : 'Chiave API',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            FilledButton(
              key: const Key('claude-key-save'),
              onPressed: _busy ? null : _save,
              child: const Text('Collega e prova'),
            ),
            if (has)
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
