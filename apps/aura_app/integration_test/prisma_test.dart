// 0.8.0 "Prisma" inside the real Windows app (CI: windows-latest):
//   flutter test integration_test/prisma_test.dart -d windows
// The four looks render with the real shaders, and every new PC function
// runs for real: windows, tidy files, PC guard, clipboard history, front
// window, documents (Word file read and searched), read aloud, deep
// research on the web, pomodoro, diary, context reminders, the idle gate.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:aura_app/main.dart';
import 'package:aura_app/src/adapters/home_link_net.dart';
import 'package:aura_app/src/adapters/sys_load.dart';
import 'package:aura_app/src/improve/pc_idle_gate.dart';
import 'package:aura_app/src/services.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Prisma: looks and every new PC function for real', (t) async {
    if (!Platform.isWindows) return;
    AuraServices.autoInstall = false;
    final services = await AuraServices.forPlatform();
    final memory = services.memory;
    await memory.eraseAll();
    final settings = (await AuraSettings.load(
      memory,
    )).copyWith(onboarded: true, permissionsAsked: true);
    await settings.save(memory);
    await t.pumpWidget(AuraApp(services: services));
    await t.pump(const Duration(seconds: 2));
    final brain = services.brain;
    // The watchers (clipboard, front window, PC guard) of services.start().
    await services.features!.start();
    // The diary and the 0.9.2 helpers live in the brain, on every device.
    final tools = {
      for (final x in [
        ...brain.tools,
        ...?brain.diary?.tools,
        ...?brain.life?.tools,
      ])
        x.name: x,
    };
    Future<String> run(String name, [Map<String, Object?> i = const {}]) async {
      final out = await tools[name]!.run(i);
      print(
        '$name ${jsonEncode(i)} -> '
        '${out.length > 400 ? '${out.substring(0, 400)}…' : out}',
      );
      return out;
    }

    expect(
      tools.keys,
      containsAll([
        'cerca_nei_documenti', 'appunti_riunione', 'traduzione_dal_vivo', //
        'cronologia_appunti', 'promemoria_contesto', 'pomodoro',
        'ricerca_approfondita', 'riordina_file', 'bozza_messaggio',
        'leggi_ad_alta_voce', 'diario', 'controllo_pc', 'gestisci_finestre',
        'lista_aggiungi', 'registra_spesa', 'abbonamento', 'abitudine',
        'cerca_ricordi', 'modalita_guida', 'concentrazione', 'notiziario',
        'appunti_chiamate',
      ]),
    );

    // --- Home widgets (0.8.1): all on by default, the PC ones included ---
    for (final id in ['ora', 'meteo', 'oggi', 'email', 'computer', 'riposo']) {
      expect(find.byKey(Key('home-widget-$id')), findsOneWidget, reason: id);
    }

    // --- The four looks, with their color turned ---
    for (final look in AuraLook.values) {
      await services.setLook(look, .3);
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(t.takeException(), isNull, reason: look.label);
      print('aspetto ${look.label}: ok');
    }
    await services.setLook(AuraLook.prism, 0);

    // --- Windows by voice ---
    final pad = File('${Directory.systemTemp.path}\\aura_prisma.txt')
      ..writeAsStringSync('prova finestre');
    await Process.start('notepad.exe', [pad.path]);
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(
      await run('gestisci_finestre', {'azione': 'affianca', 'app': 'notepad'}),
      contains('aura_prisma'),
    );
    expect(
      await run('gestisci_finestre', {'azione': 'riporta', 'app': 'notepad'}),
      contains('in primo piano'),
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    final front = SysLoad.instance.foregroundTitle();
    print('finestra davanti: $front');
    expect(front.toLowerCase(), contains('aura_prisma'));
    expect(
      await run('gestisci_finestre', {
        'azione': 'chiudi_tranne',
        'app': 'notepad',
      }),
      isNot(contains('aura_prisma')),
    );
    expect(
      await run('gestisci_finestre', {'azione': 'chiudi', 'app': 'notepad'}),
      contains('chiusa'),
    );
    await Process.run('taskkill', ['/F', '/IM', 'notepad.exe']);

    // --- Context reminder on the front window ---
    await run('promemoria_contesto', {
      'quando': 'aura_prisma',
      'testo': 'controlla il file di prova',
    });
    final said = <String>[];
    final sub = brain.outputs.listen((o) => said.add(o.text));
    await Process.start('notepad.exe', [pad.path]);
    for (var i = 0; i < 40 && said.isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    print('detto: $said');
    expect(said.join(' '), contains('controlla il file di prova'));
    await Process.run('taskkill', ['/F', '/IM', 'notepad.exe']);

    // --- Clipboard history ---
    await Clipboard.setData(
      const ClipboardData(text: 'Indirizzo: via Roma 12, Torino'),
    );
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(
      await run('cronologia_appunti', {'azione': 'elenca'}),
      contains('via Roma 12'),
    );

    // --- Tidy the Downloads folder (then put everything back) ---
    final home = Platform.environment['USERPROFILE']!;
    final dl = Directory('$home\\Downloads')..createSync(recursive: true);
    for (final n in ['prisma_a.pdf', 'prisma_b.jpg', 'prisma_c.jpg']) {
      File('${dl.path}\\$n')
        ..writeAsStringSync(n.endsWith('pdf') ? 'pdf' : 'stessa foto')
        ..setLastModifiedSync(DateTime(2026, 12, 1));
    }
    expect(
      await run('riordina_file', {'azione': 'analizza'}),
      contains('doppioni'),
    );
    expect(
      await run('riordina_file', {'azione': 'riordina'}),
      contains('cartelle per tipo'),
    );
    expect(File('${dl.path}\\Documenti\\prisma_a.pdf').existsSync(), isTrue);
    expect(
      await run('riordina_file', {'azione': 'annulla'}),
      contains('rimessi'),
    );
    expect(File('${dl.path}\\prisma_a.pdf').existsSync(), isTrue);

    // --- PC guard, with the real Windows readings ---
    final guard = await run('controllo_pc');
    expect(guard, contains('programmi all\'avvio'));
    expect(guard, contains('disco C:'));

    // --- Documents: a Word file read, indexed and found ---
    final docs = Directory('$home\\Documents\\aura-prova')
      ..createSync(recursive: true);
    final docx = Archive()
      ..add(
        ArchiveFile.string(
          'word/document.xml',
          '<w:document><w:body><w:p><w:r><w:t>Il canone di affitto del '
              'magazzino è di 950 euro al mese.</w:t></w:r></w:p>'
              '</w:body></w:document>',
        ),
      );
    File(
      '${docs.path}\\contratto-magazzino.docx',
    ).writeAsBytesSync(ZipEncoder().encode(docx));
    final got = await services.features!.docs.run(WorkToken());
    print('indice documenti: $got');
    expect(
      await run('cerca_nei_documenti', {'domanda': 'affitto del magazzino'}),
      contains('[contratto-magazzino.docx]'),
    );
    expect(
      await run('leggi_ad_alta_voce', {'fonte': 'contratto-magazzino'}),
      contains('pronto: leggo contratto-magazzino.docx'),
    );

    // --- Deep research on the real web ---
    final research = await run('ricerca_approfondita', {
      'argomento': 'batterie al sodio',
    });
    expect(research, contains('[1]'));

    // --- Pomodoro, diary, drafts in the user's style ---
    expect(
      await run('pomodoro', {'azione': 'avvia', 'minuti_lavoro': 25}),
      contains('pomodoro avviato'),
    );
    expect(await run('pomodoro', {'azione': 'ferma'}), 'pomodoro fermato');
    await run('diario', {
      'azione': 'scrivi',
      'testo': 'Collaudo della Prisma.',
    });
    expect(await run('diario', {'azione': 'leggi'}), contains('Collaudo'));
    expect(await run('bozza_messaggio', {'a_chi': 'Luca'}), contains('Stile'));

    // --- The idle gate reads the real PC ---
    final gate = PcIdleGate(auraIdle: () => true);
    final free = await gate.free();
    print('PC libero per migliorarsi: $free (${gate.lastReason})');
    expect(free || gate.lastReason != null, isTrue);

    // --- Lumen: this PC as the phone's brain (a client on loopback) ---
    final code = await services.homeLink!.enable!(true);
    expect(code, isNotNull);
    final phone = HomeLinkClient(
      connect: HomeLinkConnector(
        load: () async => {'code': code!, 'host': '127.0.0.1'},
        store: (_) async {},
      ).connect,
      code: () async => code,
    );
    print('Telefono collegato a: ${await phone.probe()}');
    await services.homeLink!.enable!(false);

    await sub.cancel();
    docs.deleteSync(recursive: true);
    pad.deleteSync();
  });
}
