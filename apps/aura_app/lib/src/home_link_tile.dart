import 'package:material_ui/material_ui.dart';

import 'adapters/home_link_net.dart';

/// Settings › Cervello: the PC lends its brain to the phone (PC side), or
/// the phone pairs with the PC at home (phone side).
class HomeLinkTile extends StatefulWidget {
  const HomeLinkTile({super.key, required this.control});
  final HomeLinkControl control;

  @override
  State<HomeLinkTile> createState() => _HomeLinkTileState();
}

class _HomeLinkTileState extends State<HomeLinkTile> {
  bool _on = false;
  String? _code;
  String? _status;
  bool _busy = false;
  final _field = TextEditingController();

  static const _muted = TextStyle(color: Colors.white60, height: 1.4);

  @override
  void initState() {
    super.initState();
    HomeLinkNet.saved().then((v) {
      if (!mounted) return;
      setState(() {
        _on = v?['on'] == 'true';
        _code = v?['code'];
      });
    });
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      // Port taken (Windows 10048, Linux 98, macOS 48): almost always
      // another Aura still open, perhaps hidden by the clock.
      final busy = RegExp(
        r'errno = (10048|98|48)\b|address already in use',
        caseSensitive: false,
      ).hasMatch('$e');
      _status = busy
          ? 'Non riuscito: la porta ${HomeLinkNet.port} è già usata da '
                'un\'altra Aura aperta (anche vicino all\'orologio). '
                'Chiudila con clic destro › Esci e riprova.'
          : 'Non riuscito: ${'$e'.replaceFirst(RegExp(r'^\w+(Exception|Error): '), '')}';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Fuori casa: the PC's Tailscale address (shown in the PC's settings),
  /// tried first. Empty clears it.
  Future<void> _askAddress() async {
    final saved = await HomeLinkNet.saved() ?? {};
    if (!mounted) return;
    final field = TextEditingController(text: saved['manual'] ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Indirizzo del PC'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Di solito non serve: il telefono lo impara da solo a casa. '
              'Per Tailscale scrivi l\'indirizzo 100.x.x.x che il PC mostra '
              'in Impostazioni › Cervello.',
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('homelink-address-field'),
              controller: field,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(hintText: '100.101.102.103'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, field.text.trim()),
            child: const Text('Salva e prova'),
          ),
        ],
      ),
    );
    field.dispose();
    if (value == null) return;
    await HomeLinkNet.save({...saved, 'manual': value});
    await _run(() async {
      final name = await widget.control.probe!();
      _status = 'Collegata a $name.';
    });
  }

  @override
  Widget build(BuildContext context) =>
      widget.control.isPc ? _pc(context) : _phone(context);

  Widget _pc(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SwitchListTile(
        key: const Key('homelink-pc'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Cervello per il telefono'),
        subtitle: const Text(
          'Il telefono pensa con il cervello di questo PC: a casa sulla '
          'stessa Wi-Fi, fuori casa con Tailscale installato su PC e '
          'telefono. Tutto viaggia cifrato col codice di abbinamento.',
          style: _muted,
        ),
        value: _on,
        onChanged: _busy
            ? null
            : (v) => _run(() async {
                final code = await widget.control.enable!(v);
                setState(() {
                  _on = v;
                  _code = code;
                  _status = null;
                });
              }),
      ),
      if (_on && _code != null) ...[
        const SizedBox(height: 6),
        SelectableText(
          _code!.replaceAllMapped(RegExp(r'.{5}'), (m) => '${m[0]} ').trim(),
          key: const Key('homelink-code'),
          style: const TextStyle(fontSize: 26, letterSpacing: 4),
        ),
        const Text(
          'Sul telefono: Impostazioni › Cervello › PC di casa, e scrivi '
          'questo codice. Se Windows chiede il permesso da amministratore, '
          'accetta: apre la porta di Aura solo per casa e per Tailscale.',
          style: _muted,
        ),
        FutureBuilder<List<String>>(
          future: HomeLinkNet.addresses(),
          builder: (context, snap) {
            final a = snap.data ?? const <String>[];
            if (a.isEmpty) return const SizedBox.shrink();
            return SelectableText(
              'Indirizzi di questo PC: ${[for (final x in a) HomeLinkNet.isTailnet(x) ? '$x (Tailscale)' : x].join(', ')}',
              key: const Key('homelink-addrs'),
              style: _muted,
            );
          },
        ),
      ],
      if (_status != null) Text(_status!, style: _muted),
    ],
  );

  Widget _phone(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('PC di casa'),
      const SizedBox(height: 4),
      Text(
        _code == null
            ? 'Sul PC: Impostazioni › Cervello › "Cervello per il telefono", '
                  'poi scrivi qui il codice che compare. A casa il telefono '
                  'pensa col PC (rapido e gratis). Fuori casa lo raggiunge con '
                  'Tailscale attivo su PC e telefono; se non può, usa gli altri '
                  'cervelli.'
            : 'Abbinato. Penso col PC a casa e, con Tailscale attivo, anche '
                  'fuori casa; se il PC è spento uso gli altri cervelli.',
        style: _muted,
      ),
      const SizedBox(height: 8),
      if (_code == null)
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('homelink-field'),
                controller: _field,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  hintText: 'Codice del PC',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('homelink-pair'),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final c = _field.text.trim();
                      if (c.length < 8) {
                        _status = 'Il codice ha 10 caratteri.';
                        return;
                      }
                      await widget.control.pair!(c);
                      _code = c;
                      _status = 'Codice salvato: provo il collegamento…';
                      setState(() {});
                      final name = await widget.control.probe!();
                      _status = 'Collegata a $name.';
                    }),
              child: const Text('Abbina'),
            ),
          ],
        )
      else
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              key: const Key('homelink-probe'),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final name = await widget.control.probe!();
                      _status = 'Collegata a $name.';
                    }),
              child: const Text('Prova'),
            ),
            TextButton(
              key: const Key('homelink-address'),
              onPressed: _busy ? null : _askAddress,
              child: const Text('Indirizzo del PC'),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      await widget.control.pair!(null);
                      _code = null;
                      _status = null;
                    }),
              child: const Text('Dimentica il PC'),
            ),
          ],
        ),
      if (_status != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(_status!, style: _muted),
        ),
    ],
  );
}
