import 'package:material_ui/material_ui.dart';

import 'adapters/updater.dart';

/// Settings: the newer version, if any, and the button to install it.
class UpdateTile extends StatefulWidget {
  const UpdateTile({super.key, this.updater});

  final Updater? updater;

  @override
  State<UpdateTile> createState() => _UpdateTileState();
}

class _UpdateTileState extends State<UpdateTile> {
  Updater get _u => widget.updater ?? Updater.instance;
  bool _checking = false;
  String? _note;

  @override
  void initState() {
    super.initState();
    _u.addListener(_changed);
  }

  @override
  void dispose() {
    _u.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _note = null;
    });
    final found = await _u.check(force: true);
    if (!mounted) return;
    setState(() {
      _checking = false;
      _note = found == null ? 'Hai già l\'ultima versione.' : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final info = _u.info;
    final muted = const TextStyle(color: Colors.white60);
    final stage = _u.stage;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (info != null && stage != UpdateStage.none) ...[
          Text(
            'È uscita la versione ${info.version}.',
            key: const Key('update-available'),
          ),
          if (stage == UpdateStage.downloading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: LinearProgressIndicator(
                value: _u.progress > 0 ? _u.progress : null,
              ),
            ),
          if (stage == UpdateStage.ready)
            Text(
              Updater.platform == 'windows'
                  ? 'Scaricata: si installa da sola quando chiudi Aura.'
                  : 'Scaricata e pronta da installare.',
              style: muted,
            ),
          if (stage == UpdateStage.failed)
            Text('Download non riuscito: ${_u.error}', style: muted),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              if (Updater.canInstall &&
                  info.downloadUrl.isNotEmpty &&
                  (stage == UpdateStage.available ||
                      stage == UpdateStage.failed))
                FilledButton.tonal(
                  onPressed: _u.download,
                  child: const Text('Scarica'),
                ),
              if (stage == UpdateStage.ready)
                FilledButton(
                  key: const Key('update-install'),
                  onPressed: () async {
                    final r = await _u.installNow();
                    if (mounted) setState(() => _note = r);
                  },
                  child: const Text('Installa ora'),
                ),
              if (!Updater.canInstall && info.pageUrl.isNotEmpty)
                SelectableText(info.pageUrl, style: muted),
            ],
          ),
        ] else
          TextButton.icon(
            key: const Key('update-check'),
            onPressed: _checking ? null : _check,
            icon: const Icon(Icons.system_update_alt, size: 18),
            label: Text(_checking ? 'Controllo…' : 'Controlla aggiornamenti'),
          ),
        if (_note != null) Text(_note!, style: muted),
      ],
    );
  }
}
