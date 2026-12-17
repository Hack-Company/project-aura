import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'prism/glass.dart';
import 'prism/look_palette.dart';

/// When each chat line was said (kept beside the line, not in it).
final chatTime = Expando<DateTime>('chatTime');

/// [o] with its time: [at] when given, else now (unless it has one).
AuraOutput stamped(AuraOutput o, {DateTime? at}) {
  if (at != null) {
    chatTime[o] = at;
  } else {
    chatTime[o] ??= DateTime.now();
  }
  return o;
}

const _proactiveLabel = 'DI MIA INIZIATIVA';

String _two(int n) => n.toString().padLeft(2, '0');

/// The chat as a Markdown file: one block per message, who spoke and
/// when, oldest first.
String chatAsText(List<AuraOutput> log, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final b = StringBuffer(
    '# Conversazione con Aura\n\n'
    'Esportata il ${_two(t.day)}/${_two(t.month)}/${t.year} '
    'alle ${_two(t.hour)}:${_two(t.minute)}\n\n',
  );
  for (final o in log) {
    final mine = o.text.startsWith('› ');
    final when = chatTime[o];
    final who = mine
        ? 'Tu'
        : (o.proactive ? 'Aura (di sua iniziativa)' : 'Aura');
    final stamp = when == null
        ? ''
        : ' · ${_two(when.day)}/${_two(when.month)} '
              '${_two(when.hour)}:${_two(when.minute)}';
    b.write('**$who**$stamp\n\n${mine ? o.text.substring(2) : o.text}\n\n');
  }
  return b.toString();
}

/// The messages a selection in the chat panel covers. The selection's own
/// text runs the messages together with nothing between them, so it is
/// matched back to the messages: whole ones in the middle, the cut first
/// and last ones as selected. Null when it cannot be matched.
List<AuraOutput>? selectedMessages(List<AuraOutput> log, String selected) {
  // As the panel shows it: Aura's own initiatives carry a label first.
  String shown(AuraOutput o) => o.text.startsWith('› ')
      ? o.text.substring(2)
      : '${o.proactive ? _proactiveLabel : ''}${o.text}';
  if (selected.isEmpty) return null;
  for (var i = 0; i < log.length; i++) {
    final first = shown(log[i]);
    for (var j = 0; j < first.length; j++) {
      final head = first.substring(j);
      if (!selected.startsWith(head) && !head.startsWith(selected)) continue;
      if (head.startsWith(selected)) {
        return [_part(log[i], selected)];
      }
      final out = [_part(log[i], head)];
      var pos = head.length;
      var k = i + 1;
      while (pos < selected.length && k < log.length) {
        final s = shown(log[k]);
        final rest = selected.substring(pos);
        if (rest.startsWith(s)) {
          out.add(log[k]);
          pos += s.length;
        } else if (s.startsWith(rest)) {
          out.add(_part(log[k], rest));
          pos = selected.length;
        } else {
          break;
        }
        k++;
      }
      if (pos == selected.length) return out;
    }
  }
  return null;
}

AuraOutput _part(AuraOutput o, String text) {
  final mine = o.text.startsWith('› ');
  if (!mine && text.startsWith(_proactiveLabel)) {
    text = text.substring(_proactiveLabel.length);
  }
  final p = AuraOutput(
    mine ? '› $text' : text,
    o.channel,
    proactive: o.proactive,
  );
  final at = chatTime[o];
  return at == null ? p : stamped(p, at: at);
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

/// Computers only: there is a folder to open.
bool get hasAuraFolder =>
    !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

/// Opens Documents/AuraOS (exported chats in Chat, data exports, backups,
/// aura-log.txt) in the file manager. Returns what happened, to show.
Future<String> openAuraFolder() async {
  final s = Platform.pathSeparator;
  final dir = Directory(
    '${(await getApplicationDocumentsDirectory()).path}${s}AuraOS',
  );
  await dir.create(recursive: true);
  try {
    await Process.start(
      Platform.isWindows
          ? 'explorer.exe'
          : Platform.isMacOS
          ? 'open'
          : 'xdg-open',
      [dir.path],
    );
    return 'Cartella aperta: ${dir.path}';
  } catch (_) {
    return 'La cartella è ${dir.path}';
  }
}

/// The whole conversation in a glass panel over everything: text that can
/// be selected and copied, and exported whole or just the selection.
Future<void> openChatPanel(
  BuildContext context, {
  required List<AuraOutput> log,
  required LookPalette palette,
  VoidCallback? onClear,
  VoidCallback? onNew,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Chiudi la chat',
    barrierColor: const Color(0x66000000),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, _, _) => BackdropGroup(
      child: _ChatPanel(
        log: log,
        palette: palette,
        onClear: onClear,
        onNew: onNew,
      ),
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
  const _ChatPanel({
    required this.log,
    required this.palette,
    this.onClear,
    this.onNew,
  });
  final List<AuraOutput> log;
  final LookPalette palette;

  /// "Svuota chat" and "Nuova conversazione": both close the panel.
  final VoidCallback? onClear;
  final VoidCallback? onNew;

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
                          : () {
                              final picked = selectedMessages(
                                widget.log,
                                _selected,
                              );
                              _export(
                                picked == null ? _selected : chatAsText(picked),
                              );
                            },
                      icon: const Icon(Icons.text_snippet_outlined, size: 18),
                      label: const Text('Esporta selezione'),
                    ),
                    TextButton.icon(
                      key: const Key('chat-export-all'),
                      onPressed: () => _export(chatAsText(widget.log)),
                      icon: const Icon(Icons.ios_share, size: 18),
                      label: const Text('Esporta tutto'),
                    ),
                    if (hasAuraFolder)
                      IconButton(
                        key: const Key('chat-open-folder'),
                        tooltip: 'Apri la cartella con chat esportate e log',
                        onPressed: () async {
                          final r = await openAuraFolder();
                          if (mounted) setState(() => _status = r);
                        },
                        icon: const Icon(Icons.folder_open_outlined),
                      ),
                    if (widget.onClear != null)
                      IconButton(
                        key: const Key('chat-clear'),
                        tooltip: 'Svuota chat (Aura ricorda il discorso)',
                        onPressed: () {
                          widget.onClear!();
                          Navigator.of(context).pop();
                        },
                        icon: const Icon(Icons.delete_sweep_outlined),
                      ),
                    if (widget.onNew != null)
                      IconButton(
                        key: const Key('chat-new-panel'),
                        tooltip: 'Nuova conversazione (si riparte da capo)',
                        onPressed: () {
                          widget.onNew!();
                          Navigator.of(context).pop();
                        },
                        icon: const Icon(Icons.add_comment_outlined),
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
                    _proactiveLabel,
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
