import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'prism/glass.dart';
import 'prism/look_palette.dart';

/// The chat as a text file: "Tu" and "Aura" lines, oldest first.
String chatAsText(List<AuraOutput> log, {DateTime? now}) {
  final t = now ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final b = StringBuffer(
    '# Conversazione con Aura\n\n'
    '${two(t.day)}/${two(t.month)}/${t.year} ${two(t.hour)}:${two(t.minute)}\n\n',
  );
  for (final o in log) {
    final mine = o.text.startsWith('› ');
    b.write(
      mine ? '**Tu:** ${o.text.substring(2)}\n\n' : '**Aura:** ${o.text}\n\n',
    );
  }
  return b.toString();
}

/// Saves [text] where the user finds it: Documents/AuraOS/Chat on a PC,
/// the share sheet on a phone, the clipboard on the web. Returns what
/// happened, to show.
Future<String> exportChat(String text, {DateTime? now}) async {
  final t = now ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final name =
      'chat-aura-${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}.md';
  if (kIsWeb) {
    await Clipboard.setData(ClipboardData(text: text));
    return 'Chat copiata negli appunti.';
  }
  final mobile = Platform.isAndroid || Platform.isIOS;
  final s = Platform.pathSeparator;
  final base = mobile
      ? (await getTemporaryDirectory()).path
      : '${(await getApplicationDocumentsDirectory()).path}${s}AuraOS${s}Chat';
  await Directory(base).create(recursive: true);
  final f = File('$base$s$name');
  await f.writeAsString(text);
  if (mobile) {
    await SharePlus.instance.share(
      ShareParams(files: [XFile(f.path)], subject: 'Conversazione con Aura'),
    );
    return 'Chat pronta da condividere.';
  }
  return 'Chat salvata in ${f.path}';
}

/// The whole conversation in a glass panel over everything: text that can
/// be selected and copied, and exported whole or just the selection.
Future<void> openChatPanel(
  BuildContext context, {
  required List<AuraOutput> log,
  required LookPalette palette,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Chiudi la chat',
    barrierColor: const Color(0x66000000),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, _, _) => BackdropGroup(
      child: _ChatPanel(log: log, palette: palette),
    ),
    transitionBuilder: (context, a, _, child) => FadeTransition(
      opacity: a,
      child: ScaleTransition(
        scale: Tween(begin: 0.97, end: 1.0).animate(a),
        child: child,
      ),
    ),
  );
}

class _ChatPanel extends StatefulWidget {
  const _ChatPanel({required this.log, required this.palette});
  final List<AuraOutput> log;
  final LookPalette palette;

  @override
  State<_ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<_ChatPanel> {
  String _selected = '';
  String? _status;

  Future<void> _export(String text) async {
    try {
      final r = await exportChat(text);
      if (mounted) setState(() => _status = r);
    } catch (e) {
      if (mounted) setState(() => _status = 'Non riuscito: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final size = MediaQuery.sizeOf(context);
    return SafeArea(
      child: Center(
        child: Material(
          type: MaterialType.transparency,
          child: Glass(
            key: const Key('chat-panel'),
            palette: p,
            width: size.width < 940 ? size.width - 24 : 900,
            height: size.height * 0.86,
            radius: 24,
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'CONVERSAZIONE',
                        style: TextStyle(
                          fontSize: 12,
                          letterSpacing: 3,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      key: const Key('chat-export-selection'),
                      onPressed: _selected.trim().isEmpty
                          ? null
                          : () => _export(_selected),
                      icon: const Icon(Icons.text_snippet_outlined, size: 18),
                      label: const Text('Esporta selezione'),
                    ),
                    TextButton.icon(
                      key: const Key('chat-export-all'),
                      onPressed: () => _export(chatAsText(widget.log)),
                      icon: const Icon(Icons.ios_share, size: 18),
                      label: const Text('Esporta tutto'),
                    ),
                    IconButton(
                      key: const Key('chat-close'),
                      tooltip: 'Chiudi',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                if (_status != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: SelectableText(
                      _status!,
                      style: const TextStyle(color: Colors.white60),
                    ),
                  ),
                Expanded(
                  child: SelectionArea(
                    onSelectionChanged: (c) =>
                        setState(() => _selected = c?.plainText ?? ''),
                    child: ListView.builder(
                      padding: const EdgeInsets.only(right: 8, bottom: 8),
                      itemCount: widget.log.length,
                      itemBuilder: (_, i) =>
                          ChatBubble(output: widget.log[i], palette: p),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One line of the chat (the user's on the right, Aura's on the left).
class ChatBubble extends StatelessWidget {
  const ChatBubble({super.key, required this.output, required this.palette});
  final AuraOutput output;
  final LookPalette palette;

  @override
  Widget build(BuildContext context) {
    final o = output;
    final mine = o.text.startsWith('› ');
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 5),
          padding: const EdgeInsets.fromLTRB(16, 11, 16, 12),
          decoration: BoxDecoration(
            color: mine ? Colors.white.withValues(alpha: 0.08) : palette.panel,
            border: Border.all(
              color: mine ? Colors.white.withValues(alpha: 0.14) : palette.edge,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!mine && o.proactive)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    'DI MIA INIZIATIVA',
                    style: TextStyle(
                      color: palette.a,
                      fontSize: 10,
                      letterSpacing: 2.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Text(
                mine ? o.text.substring(2) : o.text,
                style: const TextStyle(height: 1.4, fontSize: 15),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
