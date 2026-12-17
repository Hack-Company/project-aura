import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'adapters/app_lock.dart';
import 'chat_panel.dart' show hasAuraFolder, openAuraFolder;
import 'version.dart';

/// "I miei dati": everything Aura remembers, with delete, export, erase.
class PrivacyPage extends StatefulWidget {
  const PrivacyPage({super.key, required this.store, this.brain});
  final MemoryStore store;

  /// Told when the memory changes here, so Aura stops using what was
  /// deleted at once.
  final AuraBrain? brain;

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
    await widget.brain?.reloadMemory();
    await _reload();
  }

  Future<void> _allow(String stem) async {
    await widget.brain?.allowTopic(stem);
    await _reload();
  }

  void _tell(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<String?> _password(String title, {bool twice = false}) async {
    final a = TextEditingController(), b = TextEditingController();
    String? error;
    final out = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setState) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: a,
                obscureText: true,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Password'),
              ),
              if (twice)
                TextField(
                  controller: b,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'Ripeti la password',
                    errorText: error,
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Annulla'),
            ),
            FilledButton(
              onPressed: () {
                if (a.text.length < 6) {
                  setState(() => error = 'Almeno 6 caratteri.');
                } else if (twice && a.text != b.text) {
                  setState(() => error = 'Le due password non coincidono.');
                } else {
                  Navigator.pop(c, a.text);
                }
              },
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    );
    // After the dialog's closing animation, which still shows the fields.
    unawaited(
      Future<void>.delayed(const Duration(seconds: 1), () {
        a.dispose();
        b.dispose();
      }),
    );
    return out;
  }

  Future<Directory> _backupDir() async {
    final d = Directory(
      '${(await getApplicationDocumentsDirectory()).path}'
      '${Platform.pathSeparator}AuraOS',
    );
    if (!d.existsSync()) await d.create(recursive: true);
    return d;
  }

  Future<void> _backup() async {
    final pw = await _password('Password del backup', twice: true);
    if (pw == null) return;
    final now = DateTime.now().toIso8601String().substring(0, 10);
    final f = File(
      '${(await _backupDir()).path}${Platform.pathSeparator}'
      'aura-backup-$now.aura',
    );
    await f.writeAsString(await MemoryBackup.export(widget.store, pw));
    _tell('Backup cifrato salvato in ${f.path}');
  }

  Future<void> _restore() async {
    final files =
        (await _backupDir())
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.aura'))
            .toList()
          ..sort((a, b) => b.path.compareTo(a.path));
    if (!mounted) return;
    if (files.isEmpty) {
      _tell('Nessun backup in Documenti › AuraOS.');
      return;
    }
    final pick = await showDialog<File>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Quale backup?'),
        children: [
          for (final f in files)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, f),
              child: Text(f.uri.pathSegments.last),
            ),
        ],
      ),
    );
    if (pick == null) return;
    final pw = await _password('Password del backup');
    if (pw == null) return;
    try {
      final n = await MemoryBackup.restore(
        widget.store,
        await pick.readAsString(),
        pw,
      );
      await widget.brain?.reloadMemory();
      await _reload();
      _tell('Ripristinate $n voci.');
    } on FormatException catch (e) {
      _tell('Non riesco: ${e.message}.');
    }
  }

  /// GDPR: every piece of data in one readable file. On a computer it
  /// goes to Documenti/AuraOS; on a phone the share sheet saves or sends it.
  Future<void> _export() async {
    if (!await AppLock.instance.guardMemory(widget.store)) return;
    final now = DateTime.now();
    final text = DataExport.build(
      await widget.store.all(),
      version: '$auraVersion "$auraCodename"',
      at: now,
    );
    try {
      final mobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
      final base = mobile
          ? (await getTemporaryDirectory()).path
          : '${(await getApplicationDocumentsDirectory()).path}'
                '${Platform.pathSeparator}AuraOS';
      await Directory(base).create(recursive: true);
      final f = File(
        '$base${Platform.pathSeparator}${DataExport.fileName(now)}',
      );
      await f.writeAsString(text);
      if (mobile) {
        await SharePlus.instance.share(
          ShareParams(files: [XFile(f.path)], subject: 'I miei dati di Aura'),
        );
        return;
      }
      _tell('Dati salvati in ${f.path}');
    } catch (_) {
      // No file system (web): the clipboard still works.
      await Clipboard.setData(ClipboardData(text: text));
      _tell('Dati copiati negli appunti (JSON).');
    }
  }

  Future<void> _eraseAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cancellare tutto?'),
        content: const Text(
          'Aura dimenticherà tutto quello che sa di te, poi si ripresenterà e ti farà qualche domanda per conoscerti da capo. Non si può annullare.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Cancella'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.store.eraseAll();
      await _reload();
      // From scratch: she introduces herself and gets to know the user.
      final brain = widget.brain;
      if (brain != null) {
        if (mounted) Navigator.of(context).pop();
        unawaited(brain.resetEverything());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final facts =
        _data.entries
            .where((e) => e.key.startsWith(AuraBrain.factPrefix))
            .toList()
          ..sort((a, b) => b.key.compareTo(a.key));
    final avoided = (_data[AuraBrain.avoidKey] ?? '')
        .split('\n')
        .where((t) => t.trim().isNotEmpty)
        .toList();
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
          Text(
            'Cose che ricordo (${facts.length})',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (facts.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Niente. Di\' "Aura, ricordati che..." per insegnarmi qualcosa.',
              ),
            ),
          for (final f in facts)
            ListTile(
              title: Text(f.value),
              trailing: IconButton(
                tooltip: 'Dimentica',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _delete(f.key),
              ),
            ),
          if (avoided.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'Argomenti di cui non parlo',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final t in avoided)
              ListTile(
                title: Text(t),
                trailing: IconButton(
                  tooltip: 'Puoi riparlarne',
                  icon: const Icon(Icons.undo),
                  onPressed: () => _allow(t),
                ),
              ),
          ],
          const Divider(height: 32),
          if (!kIsWeb) ...[
            OutlinedButton.icon(
              key: const Key('backup'),
              onPressed: _backup,
              icon: const Icon(Icons.lock_outline),
              label: const Text('Backup cifrato della memoria'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('restore'),
              onPressed: _restore,
              icon: const Icon(Icons.settings_backup_restore),
              label: const Text('Ripristina da un backup'),
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton.icon(
            key: const Key('export'),
            onPressed: _export,
            icon: const Icon(Icons.download_outlined),
            label: const Text('Esporta i miei dati'),
          ),
          const SizedBox(height: 8),
          if (hasAuraFolder) ...[
            OutlinedButton.icon(
              key: const Key('open-folder'),
              onPressed: () async => _tell(await openAuraFolder()),
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Apri cartella esportazioni e log'),
            ),
            const SizedBox(height: 8),
          ],
          FilledButton.icon(
            key: const Key('erase'),
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: _eraseAll,
            icon: const Icon(Icons.delete_forever),
            label: const Text('Reset completo: cancella tutto e ripresentati'),
          ),
        ],
      ),
    );
  }
}
