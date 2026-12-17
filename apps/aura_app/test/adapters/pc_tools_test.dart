import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_app/src/adapters/calculator.dart';
import 'package:aura_app/src/adapters/local_llm.dart';
import 'package:aura_app/src/adapters/pc_monitor.dart';
import 'package:aura_app/src/adapters/pc_tools.dart';
import 'package:aura_app/src/adapters/routines.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:llamadart/llamadart.dart' show ToolDefinition;

void main() {
  test('model text reaches PowerShell only as a value', () async {
    final calls = <(String, String)>[];
    final pc = PcTools(
      powerShell: (script, {arg = ''}) async {
        calls.add((script, arg));
        return 'notepad: nota.txt - Blocco note';
      },
    );
    final tools = {for (final t in pc.tools) t.name: t};
    await tools['mostra_finestra']!.run({'nome': 'nota"; Remove-Item *'});
    expect(calls.last.$2, 'nota"; Remove-Item *');
    expect(calls.last.$1, isNot(contains('Remove-Item')));
    await tools['scrivi_testo']!.run({'testo': 'Caro Marco, è pronto.'});
    expect(calls.last.$2, 'Caro Marco, è pronto.');
    expect(calls.last.$1, contains('[DllImport("user32.dll")]'));
    await tools['media']!.run({'azione': 'play_pausa'});
    expect(calls.last.$2, '179');
    await tools['imposta_volume']!.run({'percentuale': 30});
    expect(calls.last.$2.split(',').where((k) => k == '175').length, 15);
  });

  test('files: found by name, opened and read only in user folders', () async {
    final root = await Directory.systemTemp.createTemp('aura_files');
    final docs = await Directory('${root.path}/Documents').create();
    await File(
      '${docs.path}/Preventivo Rossi 2026.txt',
    ).writeAsString('Totale 1200 euro');
    await File('${docs.path}/altro.txt').writeAsString('x');
    final opened = <String>[];
    final pc = PcTools(
      folders: [docs],
      open: (p) async {
        opened.add(p);
        return true;
      },
    );
    final tools = {for (final t in pc.tools) t.name: t};
    final found = await tools['cerca_file']!.run({'nome': 'preventivo rossi'});
    expect(found, contains('Preventivo Rossi 2026.txt'));
    expect(
      await tools['leggi_file']!.run({'percorso': found}),
      contains('1200'),
    );
    await tools['apri_file']!.run({'percorso': found});
    expect(opened, [found]);
    final outside = File('${root.path}/segreto.txt')..writeAsStringSync('no');
    expect(
      await tools['leggi_file']!.run({'percorso': outside.path}),
      contains('solo file nelle tue cartelle'),
    );
    await root.delete(recursive: true);
  });

  test('web lookup: Wikipedia summaries', () async {
    final client = MockClient((r) async {
      if (r.url.queryParameters['list'] == 'search') {
        return http.Response(
          '{"query":{"search":[{"title":"Torre di Pisa"}]}}',
          200,
        );
      }
      return http.Response(
        '{"query":{"pages":{"1":{"title":"Torre di Pisa","extract":"Campanile pendente."}}}}',
        200,
      );
    });
    final out = await PcTools(client: client).searchWeb('torre di pisa');
    expect(out, contains('Campanile pendente'));
    expect(
      PcTools.htmlToText('<p>Ciao <b>mondo</b></p><script>x()</script>'),
      'Ciao mondo',
    );
  });

  test('news: real headlines from Google News RSS', () async {
    final now = DateTime.now().toUtc();
    final when = HttpDate.format(now.subtract(const Duration(hours: 2)));
    late Uri asked;
    final client = MockClient((r) async {
      asked = r.url;
      return http.Response.bytes(
        utf8.encode(
          '<rss><channel><item><title>Nuovo chip &amp; IA - Il Sole</title>'
          '<pubDate>$when</pubDate><source url="x">Il Sole</source></item>'
          '<item><title><![CDATA[Seconda notizia]]></title></item>'
          '</channel></rss>',
        ),
        200,
      );
    });
    final out = await PcTools(client: client).news('tech');
    expect(asked.host, 'news.google.com');
    expect(asked.queryParameters['q'], startsWith('tecnologia'));
    expect(out, contains('- Nuovo chip & IA (Il Sole, 2 ore fa)'));
    expect(out, contains('- Seconda notizia'));
    await PcTools(client: client).news('principali');
    expect(asked.path, '/rss');
    final tool = PcTools().tools.firstWhere((t) => t.name == 'notizie');
    expect(clearTool([tool], 'cerca le ultime news tech'), tool);
  });

  test('graphics card: as many layers as fit, then fewer', () async {
    const gb = 1024 * 1024 * 1024;
    // 4B (2.7 GB) on a 4 GB card: all of it, then three quarters, half.
    expect(
      LocalLlmClient.gpuLayerPlan((2.7 * gb).round(), 4 * gb, layers: 32),
      [-1, 24, 16],
    );
    // 9B (5.6 GB) on 4 GB: the share that fits, then less.
    final nine = LocalLlmClient.gpuLayerPlan(
      (5.6 * gb).round(),
      4 * gb,
      layers: 32,
    );
    expect(nine.first, inInclusiveRange(14, 18));
    expect(nine, orderedEquals([...nine]..sort((a, b) => b - a)));
    expect(LocalLlmClient.gpuLayerPlan(6 * gb, gb, layers: 32), isEmpty);
    // 4B plus its eyes (0.7 GB + room to read) on 4 GB: fewer layers, so
    // that everything fits on the card instead of running out of memory.
    final withEyes = LocalLlmClient.gpuLayerPlan(
      (3.9 * gb).round(),
      4 * gb,
      layers: 32,
      weightBytes: (2.7 * gb).round(),
    );
    expect(withEyes.first, inInclusiveRange(16, 22));
    // ...so on a 4 GB card the eyes give way and the 4B goes all on it.
    final eyes = (1.2 * gb).round(), four = (2.74 * gb).round();
    expect(LocalLlmClient.eyesCrowdOut(four, eyes, 4 * gb), isTrue);
    expect(LocalLlmClient.eyesCrowdOut(four, eyes, 8 * gb), isFalse);
    expect(
      LocalLlmClient.eyesCrowdOut((5.6 * gb).round(), eyes, 4 * gb),
      isFalse,
    );

    // Never the whole processor, on any PC.
    for (final cores in [4, 6, 8, 16, 32]) {
      expect(
        LocalLlmClient.pcThreadsFor(cores) + (cores ~/ 4).clamp(1, 3),
        lessThan(cores),
      );
    }

    // The layer count is read from the GGUF header.
    final b = BytesBuilder();
    void u32(int v) => b.add(
      (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List(),
    );
    void u64(int v) => b.add(
      (ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List(),
    );
    void str(String s) {
      u64(s.length);
      b.add(utf8.encode(s));
    }

    b.add(utf8.encode('GGUF'));
    u32(3);
    u64(0);
    u64(3);
    str('general.architecture');
    u32(8);
    str('qwen35');
    str('qwen35.context_length');
    u32(4);
    u32(262144);
    str('qwen35.block_count');
    u32(4);
    u32(32);
    final f = File('${Directory.systemTemp.path}/aura-test.gguf');
    await f.writeAsBytes(b.takeBytes());
    expect(await ggufBlockCount(f.path), 32);
  });

  test('PC status: full disks and frozen programs', () {
    final s = PcStatus.parse(
      'batteria 12% a batteria\ndisco C: libero 3 GB su 237 GB\n'
      'disco D: libero 400 GB su 931 GB\nbloccato: WINWORD',
    );
    expect(s.battery, 12);
    expect(s.charging, isFalse);
    expect(s.lowDisks, ['C:']);
    expect(s.frozen, ['WINWORD']);
  });

  test('calls: another app holding the microphone', () {
    const reg = r'''
HKEY_CURRENT_USER\...\microphone\NonPackaged\C:#Program Files#Zoom#Zoom.exe
    LastUsedTimeStart    REG_QWORD    0x1db4c3a2f1e0000
    LastUsedTimeStop    REG_QWORD    0x0

HKEY_CURRENT_USER\...\microphone\NonPackaged\C:#Aura#aura_app.exe
    LastUsedTimeStart    REG_QWORD    0x1db4c3a2f1e0000
    LastUsedTimeStop    REG_QWORD    0x0

HKEY_CURRENT_USER\...\microphone\NonPackaged\C:#Apps#Teams.exe
    LastUsedTimeStart    REG_QWORD    0x1db4c3a2f1e0000
    LastUsedTimeStop    REG_QWORD    0x1db4c3a2f1e9999
''';
    final using = PcMonitor.appsUsingMic(reg, 'aura_app.exe');
    expect(using.single, endsWith('Zoom.exe'));
  });

  test('monitor: busy changes and warnings once', () async {
    String? busy = 'in chiamata';
    final monitor = PcMonitor(
      busy: () async => busy,
      status: () async =>
          PcStatus.parse('disco C: libero 1 GB su 100 GB\nbloccato: Excel'),
      busyEvery: const Duration(milliseconds: 20),
      statusEvery: const Duration(milliseconds: 20),
    );
    final got = <ContextSignal>[];
    final sub = monitor.signals.listen(got.add);
    await Future<void>.delayed(const Duration(milliseconds: 70));
    busy = null;
    await Future<void>.delayed(const Duration(milliseconds: 70));
    await sub.cancel();
    final texts = got.map((s) => s.summary).toList();
    expect(texts.where((t) => t.contains('quasi pieno')).length, 1);
    expect(texts.where((t) => t.contains('Excel')).length, 1);
    expect(
      got.firstWhere((s) => s.summary.contains('Excel')).data['alertOnly'],
      isTrue,
    );
    expect(got.where((s) => s.data['busy'] == 'in chiamata').length, 1);
  });

  test('monitor: no alerts for system apps or a moment of freeze', () async {
    var round = 0;
    final monitor = PcMonitor(
      busy: () async => null,
      status: () async {
        round++;
        return PcStatus.parse(
          [
            'bloccato: SystemSettings',
            'bloccato: ArmouryCrate',
            if (round == 1) 'bloccato: Teams',
          ].join('\n'),
        );
      },
      busyEvery: const Duration(milliseconds: 20),
      statusEvery: const Duration(milliseconds: 20),
    );
    final got = <ContextSignal>[];
    final sub = monitor.signals.listen(got.add);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await sub.cancel();
    expect(got, isEmpty);
  });

  test('routines run saved steps through the actions', () async {
    final memory = InMemoryStore();
    final ran = <String>[];
    var quiet = false;
    final app = FunctionTool(
      name: 'apri_app',
      description: '',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'nome': {'type': 'string'},
        },
        'required': ['nome'],
      },
      run: (i) async {
        ran.add('${i['nome']}');
        return 'apro ${i['nome']}';
      },
    );
    final r = Routines(memory, () => [app], quiet: (on) async => quiet = on);
    final tools = {for (final t in r.tools) t.name: t};
    await tools['crea_routine']!.run({
      'nome': 'Modalità lavoro',
      'passi': ['apri_app: Outlook', 'apri_app: Teams', 'non_disturbare: on'],
    });
    final out = await tools['avvia_routine']!.run({'nome': 'lavoro'});
    expect(ran, ['Outlook', 'Teams']);
    expect(quiet, isTrue);
    expect(out, contains('non disturbare attivo'));
  });

  test('local brain: changing context stays out of the system prompt', () {
    final (system, context) = splitContext(
      'Sei Aura.\nContesto attuale: ore 10:02',
    );
    expect(system, 'Sei Aura.');
    expect(context, contains('10:02'));
  });

  test('every PC tool converts to the local model\'s parameters', () {
    final all = [
      ...PcTools().tools,
      ...Routines(InMemoryStore(), () => []).tools,
    ];
    for (final t in all) {
      final def = ToolDefinition(
        name: t.name,
        description: t.description,
        parameters: toolParams(t.inputSchema),
      ).toJsonSchema();
      final want = (t.inputSchema['properties'] as Map).keys.toSet();
      expect((def['properties'] as Map).keys.toSet(), want, reason: t.name);
      expect(
        ((def['required'] as List?) ?? const []).toSet(),
        ((t.inputSchema['required'] as List?) ?? const []).toSet(),
        reason: t.name,
      );
    }
  });

  test('on the processor only the hinted tools are described', () {
    final all = [
      ...PcTools().tools,
      ...Routines(InMemoryStore(), () => []).tools,
    ];
    List<String> pick(String q) =>
        pickTools(all, q).map((t) => t.name).toList();
    expect(pick('Alza il volume al 30 per cento'), contains('imposta_volume'));
    expect(pick('Cosa vedi sullo schermo?'), contains('guarda_schermo'));
    expect(pick('Attiva la modalità lavoro'), contains('avvia_routine'));
    expect(pick('Scrivi: ci vediamo domani'), contains('scrivi_testo'));
    expect(
      clearTool([...all, Calculator.tool], 'Quanto fa 17 per 23?')?.name,
      'calcola',
    );
    expect(Calculator.spoken('17*23'), '391');
    expect(Calculator.spoken('(120-15)/4'), '26,25');
    expect(Calculator.spoken('2^10'), '1024');
    expect(Calculator.spoken('17 x 23'), '391');
    expect(Calculator.spoken('rm -rf'), contains('non riesco'));
    expect(
      clearTool(all, 'Guarda lo schermo e dimmi cosa vedi')?.name,
      'guarda_schermo',
    );
    expect(clearTool(all, 'Ciao, come va?'), isNull);
    expect(pick('Metti in pausa la musica').length, lessThanOrEqualTo(6));
  });
}
