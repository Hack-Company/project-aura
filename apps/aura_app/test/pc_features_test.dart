import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:aura_app/src/features/doc_index_job.dart';
import 'package:aura_app/src/features/doc_reader.dart';
import 'package:aura_app/src/features/pc_features.dart';
import 'package:aura_app/src/features/pc_guard.dart';
import 'package:aura_app/src/features/tidy_files.dart';
import 'package:aura_app/src/features/window_commands.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('aura'));
  tearDown(() => tmp.deleteSync(recursive: true));

  File put(String name, String text, {DateTime? at}) {
    final f = File('${tmp.path}/$name')..writeAsStringSync(text);
    f.setLastModifiedSync(at ?? DateTime(2026, 12, 1));
    return f;
  }

  test('tidy: analyze, sort by kind, set duplicates aside, undo', () async {
    put('relazione.pdf', 'pdf');
    put('foto.jpg', 'uguale');
    put('foto (1).jpg', 'uguale', at: DateTime(2026, 12, 2));
    put('setup.exe', 'exe');
    put('scaricando.crdownload', 'x');
    put('nuovo.txt', 'appena', at: DateTime.now());
    final t = TidyFiles(folders: {'download': tmp});
    final a = await t.analyze('download');
    expect(a, contains('4 file sparsi'));
    expect(a, contains('1 gruppi di doppioni'));
    expect(await t.setAsideDuplicates('download'), startsWith('1 file'));
    expect(File('${tmp.path}/Doppioni/foto (1).jpg').existsSync(), isTrue);
    expect(await t.tidy('download'), startsWith('3 file'));
    expect(File('${tmp.path}/Documenti/relazione.pdf').existsSync(), isTrue);
    expect(File('${tmp.path}/Programmi/setup.exe').existsSync(), isTrue);
    expect(File('${tmp.path}/nuovo.txt').existsSync(), isTrue);
    expect(File('${tmp.path}/scaricando.crdownload').existsSync(), isTrue);
    expect(await t.undo('download'), '3 file rimessi al loro posto');
    expect(File('${tmp.path}/relazione.pdf').existsSync(), isTrue);
    expect(await t.undo('download'), '1 file rimessi al loro posto');
    expect(File('${tmp.path}/foto (1).jpg').existsSync(), isTrue);
  });

  test('documents: Word, PowerPoint and text PDFs become text', () {
    final docx = Archive()
      ..add(
        ArchiveFile.string(
          'word/document.xml',
          '<w:document><w:body><w:p><w:r><w:t>Canone &amp; affitto</w:t>'
              '</w:r></w:p><w:p><w:r><w:t>800 euro</w:t></w:r></w:p>'
              '</w:body></w:document>',
        ),
      );
    final bytes = Uint8List.fromList(ZipEncoder().encode(docx));
    expect(DocReader.fromBytes('a.docx', bytes), 'Canone & affitto\n800 euro');
    final content =
        'BT /F1 12 Tf (Contratto di affitto) Tj T* '
        '[(Durata) -200 ( quattro anni)] TJ ET';
    final z = ZLibCodec().encode(latin1.encode(content));
    final pdf = BytesBuilder()
      ..add(
        latin1.encode(
          '%PDF-1.4\n1 0 obj\n<< /Length ${z.length} '
          '/Filter /FlateDecode >>\nstream\n',
        ),
      )
      ..add(z)
      ..add(latin1.encode('\nendstream\nendobj\n%%EOF'));
    expect(
      DocReader.fromBytes('a.pdf', pdf.toBytes()),
      'Contratto di affitto\nDurata quattro anni',
    );
  });

  test(
    'document job indexes changed files only and stops when asked',
    () async {
      put('note.md', 'La chiave del garage è nel cassetto blu.');
      put('lista.txt', 'Comprare latte e pane.');
      final job = DocIndexJob(
        folders: [tmp],
        indexFile: () async => File('${tmp.path}/.idx/doc-index.json'),
      );
      expect(await job.run(WorkToken()), {'Documenti letti': 2});
      expect(job.index!.search('garage').first.path, endsWith('note.md'));
      expect(await job.run(WorkToken()), isEmpty);
      final again = DocIndexJob(
        folders: [tmp],
        indexFile: () async => File('${tmp.path}/.idx/doc-index.json'),
      );
      expect((await again.load()).fileCount, 2);
    },
  );

  test('PC guard reads the signs and warns once', () async {
    final store = InMemoryStore();
    var startup = ['OneDrive', 'Teams'];
    final guard = PcGuard(
      store,
      powerShell: (s, {arg = ''}) async => jsonEncode({
        'startup': startup,
        'disks': [
          {'n': 'C:', 'free': 4.2, 'size': 475.0},
        ],
        'reboot': true,
        'lastUpdate': '2026-12-01',
        'av': true,
        'rt': true,
        'sigAge': 1,
        'docs': r'C:\Users\u\OneDrive\Documenti',
      }),
    );
    final first = await guard.news();
    expect(first.join(' '), contains('disco C: è quasi pieno'));
    expect(first.join(' '), contains('riavvio'));
    startup = ['OneDrive', 'Teams', 'StranoUpdater'];
    final second = await guard.news();
    expect(second.single, contains('StranoUpdater'));
    final r = PcGuard.evaluate({
      'docs': r'C:\Users\u\Documents',
      'av': false,
      'rt': false,
    }, now: DateTime(2026, 12, 13));
    expect(r.text, contains('NON hanno un backup'));
    expect(r.alerts, contains('la protezione antivirus di Windows è spenta'));
  });

  test('window commands pass the request as data, never as script', () async {
    String? got;
    final w = WindowCommands(
      powerShell: (s, {arg = ''}) async {
        got = arg;
        return 'affiancate: Word | Chrome';
      },
    );
    final out = await w.tools.single.run({
      'azione': 'affianca',
      'app': 'Word"; Remove-Item',
      'app2': 'Chrome',
    });
    expect(out, startsWith('affiancate'));
    expect(jsonDecode(got!)['app'], 'Word"; Remove-Item');
  });

  test('web results from the DuckDuckGo page', () {
    const html =
        '<a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg='
        'https%3A%2F%2Fwww.esempio.it%2Fbatterie&amp;rut=x">Batterie <b>al '
        'sodio</b></a>';
    final hits = PcFeatures.parseDuckDuckGo(html);
    expect(hits.single.url, 'https://www.esempio.it/batterie');
    expect(hits.single.title, 'Batterie al sodio');
  });

  test('web results from the Bing page, redirects unwrapped', () {
    final target = base64Url
        .encode(utf8.encode('https://www.esempio.it/sodio'))
        .replaceAll('=', '');
    final html =
        '<li class="b_algo" data-id=""><div><h2 class="x"><a target="_blank" '
        'href="https://www.bing.com/ck/a?!&amp;&amp;p=abc&amp;u=a1$target&amp;ntb=1">'
        'Batterie al <strong>sodio</strong></a></h2></div></li>';
    final hits = PcFeatures.parseBing(html);
    expect(hits.single.url, 'https://www.esempio.it/sodio');
    expect(hits.single.title, 'Batterie al sodio');
  });
}
