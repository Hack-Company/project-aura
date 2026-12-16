import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import 'adapters/browser_bridge.dart';

/// Settings (PC): the code to paste into the Aura browser extension.
class BrowserTile extends StatefulWidget {
  const BrowserTile({super.key});

  @override
  State<BrowserTile> createState() => _BrowserTileState();
}

class _BrowserTileState extends State<BrowserTile> {
  String? _code;
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    BrowserBridge.token().then((c) {
      if (mounted) setState(() => _code = c);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final code = _code;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Con l\'estensione per Chrome, Edge o Firefox chiedi ad Aura della '
          'pagina che stai guardando: riassunti, spiegazioni, traduzioni. '
          'Parla solo con questo PC. Nell\'estensione incolla questo codice:',
          style: TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                code ?? '…',
                key: const Key('browser-code'),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 15),
              ),
            ),
            TextButton(
              onPressed: code == null
                  ? null
                  : () async {
                      await Clipboard.setData(ClipboardData(text: code));
                      if (mounted) setState(() => _copied = true);
                    },
              child: Text(_copied ? 'Copiato' : 'Copia'),
            ),
          ],
        ),
      ],
    );
  }
}
