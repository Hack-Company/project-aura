import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Where dictated documents end up: Documents/AuraOS/Documenti on the PC
/// (opened in the usual editor), the app's documents on the phone (handed
/// to the share sheet, so the user can keep them in Drive, Files, email).
VoiceDocs voiceDocsFor(
  MemoryStore store, {
  Future<String> Function(String path)? openOnPc,
}) {
  final mobile = Platform.isAndroid || Platform.isIOS;
  return VoiceDocs(
    store,
    save: (name, content) async {
      final s = Platform.pathSeparator;
      final base = (await getApplicationDocumentsDirectory()).path;
      final dir = Directory('$base${s}AuraOS${s}Documenti');
      await dir.create(recursive: true);
      var f = File('${dir.path}$s$name');
      // Never overwrite an earlier document with the same title.
      for (var n = 2; await f.exists(); n++) {
        final dot = name.lastIndexOf('.');
        f = File(
          '${dir.path}$s${name.substring(0, dot)} ($n)${name.substring(dot)}',
        );
      }
      await f.writeAsString(content);
      return f.path;
    },
    open:
        openOnPc ??
        (mobile
            ? (path) async {
                await SharePlus.instance.share(
                  ShareParams(files: [XFile(path)]),
                );
                return 'condivisione aperta';
              }
            : null),
  );
}
