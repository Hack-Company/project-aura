import 'dart:io';

import 'package:aura_app/src/adapters/dictation_key.dart';
import 'package:aura_app/src/adapters/live_subtitles.dart';
import 'package:aura_app/src/features/auto_backup.dart';
import 'package:aura_app/src/features/wellbeing.dart';
import 'package:aura_app/src/adapters/pc_tools.dart';
import 'package:aura_app/src/adapters/routines.dart';
import 'package:aura_app/src/adapters/screen_text.dart';
import 'package:aura_app/src/adapters/sys_load_stub.dart'
    if (dart.library.ffi) 'package:aura_app/src/adapters/sys_load.dart';
import 'package:aura_app/src/adapters/thermal.dart';
import 'package:aura_app/src/adapters/wifi.dart';
import 'package:aura_app/src/prism/dashboard.dart';
import 'package:aura_app/src/prism/look_palette.dart';
import 'package:aura_app/src/prism/more_panels.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _p = LookPalette(
  Color(0xFF5EE7FF),
  Color(0xFFB57CFF),
  Color(0x22FFFFFF),
  Color(0x44FFFFFF),
);

Future<void> _show(WidgetTester t, Widget w) async {
  t.view.physicalSize = const Size(1200, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SizedBox(width: 900, height: 680, child: w)),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('notes: write, search, pin, delete', (t) async {
    final notes = QuickNotes(InMemoryStore());
    await notes.add('Chiamare la banca');
    await _show(t, NotesPanel(notes: notes, palette: _p));
    expect(find.text('Chiamare la banca'), findsOneWidget);
    await t.enterText(
      find.byKey(const Key('notes-write')),
      'Regalo per Giulia',
    );
    await t.tap(find.byKey(const Key('notes-add')));
    await t.pumpAndSettle();
    expect((await notes.all()).first.text, 'Regalo per Giulia');
    await t.enterText(find.byKey(const Key('notes-find')), 'banca');
    await t.pumpAndSettle();
    expect(find.text('Regalo per Giulia'), findsNothing);
    await t.tap(find.byTooltip('Fissa in alto'));
    await t.pumpAndSettle();
    expect((await notes.all()).first.pinned, isTrue);
    await t.tap(find.byTooltip('Elimina'));
    await t.pumpAndSettle();
    expect(await notes.all(), hasLength(1));
  });
  testWidgets('places: tie the Wi-Fi to home, add a reminder', (t) async {
    final m = InMemoryStore();
    final life = LifeKit(m, Reminders(m))
      ..currentWifi = (() async => 'Rete-Casa');
    await _show(t, PlacesPanel(life: life, palette: _p));
    expect(find.text('Rete-Casa'), findsOneWidget);
    await t.tap(find.byKey(const Key('places-tie-casa')));
    await t.pumpAndSettle();
    expect(await life.wifiPlaces(), {'casa': 'Rete-Casa'});
    expect(find.text('Sei a: casa'), findsOneWidget);
    await t.enterText(find.byKey(const Key('places-text')), 'Innaffia');
    await t.tap(find.byKey(const Key('places-add')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('places-item-0')), findsOneWidget);
    expect((await life.placeReminders()).single.place, 'casa');
  });

  test('wifi name from netsh', () {
    expect(
      WifiName.parse(
        '    Nome                   : Wi-Fi\n'
        '    SSID                   : Casa Rossi 5G\n'
        '    BSSID                  : aa:bb:cc:dd:ee:ff\n',
      ),
      'Casa Rossi 5G',
    );
    expect(WifiName.parse('    Stato : disconnesso\n'), isNull);
  });
  testWidgets('focus: start a pomodoro with the shield, then stop', (t) async {
    final m = InMemoryStore();
    final focus = <int>[];
    DateTime? until;
    final d = Dashboard()
      ..pomodoro = Pomodoro(Reminders(m))
      ..setFocus = ((min) async {
        focus.add(min);
        until = min == 0 ? null : DateTime.now();
        return 'ok';
      })
      ..focusUntil = (() => until);
    await _show(t, FocusPanel(dashboard: d, palette: _p));
    expect(find.text('25:00'), findsOneWidget);
    await t.tap(find.text('2'));
    await t.tap(find.byKey(const Key('focus-start')));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(seconds: 1));
    expect(focus, [55]);
    expect(find.text('blocco 1 di 2'), findsOneWidget);
    await t.tap(find.byKey(const Key('focus-stop')));
    await t.pump(const Duration(milliseconds: 50));
    expect(focus, [55, 0]);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('evening: pending things, diary line saved', (t) async {
    final m = InMemoryStore();
    final now = DateTime.now();
    final d = Dashboard()
      ..diary = Diary(m)
      ..pendingReminders = (() async => [
        (
          key: 'k',
          at: now.add(const Duration(minutes: 30)),
          text: 'Chiama mamma',
          timer: false,
        ),
      ]);
    await _show(t, EveningPanel(dashboard: d, palette: _p));
    expect(find.textContaining('Chiama mamma'), findsOneWidget);
    await t.enterText(find.byKey(const Key('evening-diary')), 'Giornata piena');
    await t.tap(find.byKey(const Key('evening-diary-save')));
    await t.pumpAndSettle();
    expect(await Diary(m).read(now), contains('Giornata piena'));
  });
  test('thermal: zones in tenths of kelvin, fans, throttling', () {
    final r = ThermalReading.parse(
      [
        r'Z|\_TZ.THRM|3652|100',
        r'Z|\_TZ.BAD|0|100',
        'F|Ventola|OK|',
        'F|Ventola 2|OK|2400',
      ].join('\r\n'),
    );
    expect(r.zones.single.name, 'THRM');
    expect(r.hottest!.round(), 92);
    expect(r.throttling, isFalse);
    expect(r.fans.map((f) => f.rpm), [null, 2400]);
    expect(ThermalReading.parse(r'Z|_TZ.X|3400|80').throttling, isTrue);
  });

  testWidgets('pc monitor: gauges, heat and battery', (t) async {
    final d = Dashboard()
      ..sys = const SysSample(
        cpu: 42,
        ramUsedGb: 8,
        ramTotalGb: 16,
        idleSeconds: 0,
        onAc: false,
        battery: 64,
      );
    await _show(
      t,
      PcPanel(
        dashboard: d,
        palette: _p,
        readHeat: () async => ThermalReading.parse(r'Z|_TZ.THRM|3332|100'),
      ),
    );
    expect(find.text('42%'), findsOneWidget);
    expect(find.text('64%'), findsOneWidget);
    expect(find.text('60°'), findsOneWidget);
    expect(find.textContaining('Nessun rallentamento'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('clipboard: copy again, pin, search', (t) async {
    final copied = <String>[];
    final h = ClipboardHistory(
      InMemoryStore(),
      copy: (s) async => copied.add(s),
    );
    await h.add('https://esempio.it');
    await h.add('Indirizzo: via Roma 1');
    await _show(t, ClipboardPanel(history: h, palette: _p));
    await t.tap(find.byKey(const Key('clip-item-1')));
    await t.pumpAndSettle();
    expect(copied, ['https://esempio.it']);
    await t.tap(find.byTooltip('Fissa').first);
    await t.pumpAndSettle();
    expect(await h.pinned(), ['Indirizzo: via Roma 1']);
    expect(find.text('FISSATE'), findsOneWidget);
    await t.enterText(find.byKey(const Key('clip-find')), 'esempio');
    await t.pumpAndSettle();
    expect(find.text('Indirizzo: via Roma 1'), findsNothing);
  });
  testWidgets('files: by name with a kind, and inside documents', (t) async {
    final dir = Directory.systemTemp.createTempSync('aura-files');
    addTearDown(() => dir.deleteSync(recursive: true));
    final pdf = File('${dir.path}/Contratto affitto.pdf')
      ..writeAsStringSync('x');
    final asked = <(String, String?)>[];
    final opened = <String>[];
    final idx = DocIndex()
      ..addDocument(pdf.path, 'Il canone di affitto è di 700 euro al mese.');
    await _show(
      t,
      FilesPanel(
        find: (q, {int limit = 8, String? kind, DateTime? since}) async {
          asked.add((q, kind));
          return [pdf];
        },
        open: (p) async {
          opened.add(p);
          return 'ok';
        },
        index: () => idx,
        palette: _p,
      ),
    );
    await t.tap(find.text('PDF'));
    await t.enterText(find.byKey(const Key('files-query')), 'affitto');
    await t.tap(find.byKey(const Key('files-go')));
    await t.pumpAndSettle();
    expect(asked.last, ('affitto', 'pdf'));
    expect(find.text('Contratto affitto.pdf'), findsNWidgets(2));
    expect(find.textContaining('700 euro'), findsOneWidget);
    await t.tap(find.byKey(const Key('file-0')));
    expect(opened, [pdf.path]);
  });
  testWidgets('screen: read, copy to notes', (t) async {
    final notes = QuickNotes(InMemoryStore());
    await _show(
      t,
      ScreenPanel(
        read: () async => ScreenText.fromMap({
          'text': 'Errore 0x80070005\nAccesso negato',
          'lines': [
            {'text': 'Errore 0x80070005', 'x': 1, 'y': 2, 'w': 3, 'h': 4},
          ],
        }),
        palette: _p,
        notes: notes,
      ),
    );
    await t.tap(find.byKey(const Key('screen-read')));
    await t.pumpAndSettle();
    expect(find.textContaining('Accesso negato'), findsOneWidget);
    await t.tap(find.byKey(const Key('screen-note')));
    await t.pumpAndSettle();
    expect((await notes.all()).single.text, contains('0x80070005'));
  });

  test('ocr channel: start then poll the result', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const ch = MethodChannel('aura/ocr-test');
    var polls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (c) async {
          if (c.method == 'start') return 7;
          if (c.method == 'result') {
            return ++polls < 2 ? null : {'text': ' Ciao \n', 'language': 'it'};
          }
          return null;
        });
    final r = await Ocr(channel: ch).read(Uint8List(4));
    expect((r!.text, r.language, polls), ('Ciao', 'it', 2));
  });
  testWidgets('dictation: switch on, pick a key, text typed', (t) async {
    final calls = <MethodCall>[];
    const ch = MethodChannel('aura/dictation-test');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
      calls.add(c);
      return true;
    });
    final typed = <String>[];
    final s = DictationService(
      memory: InMemoryStore(),
      voice: () => null,
      type: (x) async {
        typed.add(x);
        return 'scritto';
      },
      channel: ch,
    );
    await _show(t, DictationPanel(service: s, palette: _p));
    await t.tap(find.byKey(const Key('dictation-on')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('dictation-key-f9')));
    await t.pumpAndSettle();
    expect(calls.last.arguments, {'on': true, 'key': 'f9'});
    await s.simulate(['ciao virgola tutto bene punto interrogativo']);
    await t.pumpAndSettle();
    expect(typed, ['Ciao, tutto bene? ']);
    expect(find.text('Ciao, tutto bene?'), findsOneWidget);
  });

  testWidgets('subtitles panel: says what is missing without the model', (
    t,
  ) async {
    final subs = LiveSubtitles(
      pcm: () async => null,
      stopPcm: () async {},
      spawn: () async => null,
      translate: (s, _) async => s,
    );
    await _show(t, SubtitlesPanel(subtitles: subs, palette: _p));
    expect(find.text('Avvia i sottotitoli'), findsOneWidget);
    await t.tap(find.byKey(const Key('subtitles-lang-inglese')));
    await t.pump();
    expect(subs.into, 'inglese');
    await t.tap(find.byKey(const Key('subtitles-toggle')));
    await t.pump();
    await t.pump();
    expect(find.textContaining('manca il modello'), findsOneWidget);
    expect(subs.active.value, isFalse);
  });

  test('routines: run by themselves at their time, once a minute', () async {
    final ran = <String>[];
    final tool = FunctionTool(
      name: 'imposta_volume',
      description: '',
      inputSchema: const {
        'type': 'object',
        'properties': {
          'livello': {'type': 'integer'},
        },
        'required': ['livello'],
      },
      run: (i) async {
        ran.add('${i['livello']}');
        return 'volume ${i['livello']}';
      },
    );
    final r = Routines(InMemoryStore(), () => [tool]);
    await r.save('mattina', ['imposta_volume: 40']);
    final tools = {for (final t in r.tools) t.name: t};
    expect(
      await tools['orario_routine']!.run({
        'nome': 'mattina',
        'ora': '08:30',
        'giorni': 'feriali',
      }),
      contains('nei giorni feriali'),
    );
    final results = <String>[];
    r.onAutoRun = (n, s) => results.add('$n $s');
    await r.tick(DateTime(2026, 12, 17, 8, 30)); // Thursday
    await r.tick(DateTime(2026, 12, 17, 8, 30, 40)); // same minute
    await r.tick(DateTime(2026, 12, 19, 8, 30)); // Saturday
    expect(ran, ['40']);
    expect(results, ['mattina volume 40']);
    await tools['elimina_routine']!.run({'nome': 'mattina'});
    expect(await r.names(), isEmpty);
  });

  testWidgets('routines panel: idea, edit, save', (t) async {
    final r = Routines(InMemoryStore(), () => const []);
    await _show(t, RoutinesPanel(routines: r, palette: _p));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    await t.tap(find.byKey(const Key('routine-idea-lavoro')));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
    expect(find.text('Modalità lavoro'), findsWidgets);
    await t.tap(find.byKey(const Key('routine-add-step')));
    await t.pump();
    await t.tap(find.byKey(const Key('routine-auto')));
    await t.pump();
    await t.tap(find.byKey(const Key('routine-save')));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
    final steps = await t.runAsync(() => r.steps('lavoro'));
    expect(steps, hasLength(4));
    final w = await t.runAsync(() => r.when('lavoro'));
    expect(w?.hour, 8);
  });

  test('news items: title, source, link and date from the feed', () {
    const xml =
        '<rss><channel><item><title>Grande notizia - La Fonte</title>'
        '<link>https://news.example/a</link>'
        '<pubDate>Thu, 17 Dec 2026 08:00:00 GMT</pubDate>'
        '<source url="x">La Fonte</source></item></channel></rss>';
    final n = PcTools.parseNewsItems(xml).single;
    expect(
      (n.title, n.source, n.link),
      ('Grande notizia', 'La Fonte', 'https://news.example/a'),
    );
    expect(n.at, isNotNull);
  });

  testWidgets('news panel: main news, follow a topic, open a headline', (
    t,
  ) async {
    final opened = <String>[];
    var saved = <String>[];
    await _show(
      t,
      NewsPanel(
        load: (topic) async => [
          NewsItem(
            'Titolo ${topic.isEmpty ? 'principale' : topic}',
            'Fonte',
            'https://n/$topic',
            DateTime.now(),
          ),
        ],
        interests: () async => ['tecnologia'],
        setInterests: (l) async => saved = l,
        open: (u) async => opened.add(u),
        palette: _p,
      ),
    );
    await t.pump();
    await t.pump();
    expect(find.text('Titolo principale'), findsOneWidget);
    await t.tap(find.byKey(const Key('news-topic-tecnologia')));
    await t.pump();
    await t.pump();
    expect(find.text('Titolo tecnologia'), findsOneWidget);
    await t.tap(find.byKey(const Key('news-item-0')));
    expect(opened, ['https://n/tecnologia']);
    await t.tap(find.byKey(const Key('news-add')));
    await t.pump();
    await t.enterText(find.byKey(const Key('news-topic-field')), 'Inter');
    await t.tap(find.byKey(const Key('news-topic-ok')));
    await t.pump();
    await t.pump();
    expect(saved, ['tecnologia', 'Inter']);
  });

  testWidgets('parcels: follow one, a courier email moves it on', (t) async {
    final store = InMemoryStore();
    final life = LifeKit(store, Reminders(store));
    final opened = <String>[];
    await _show(
      t,
      ParcelsPanel(life: life, palette: _p, open: (u) async => opened.add(u)),
    );
    await t.enterText(find.byKey(const Key('parcel-code')), 'RR123456785IT');
    await t.enterText(find.byKey(const Key('parcel-what')), 'Cuffie');
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('parcel-add')));
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await t.pump();
    expect(find.text('Cuffie'), findsOneWidget);
    expect(find.textContaining('Poste Italiane'), findsOneWidget);
    await t.tap(find.text('Traccia'));
    expect(opened.single, contains('RR123456785IT'));
    final updated = await t.runAsync(
      () => life.parcelFromMail(
        'La tua spedizione è in consegna oggi',
        'Codice RR123456785IT',
      ),
    );
    expect(updated, ['RR123456785IT']);
    final list = await t.runAsync(life.parcelList);
    expect(list!.single['status'], 'in consegna');
  });

  testWidgets('finances: write an expense, see the month total', (t) async {
    final store = InMemoryStore();
    final life = LifeKit(store, Reminders(store));
    await t.runAsync(
      () => life.addSubscription(
        'Netflix',
        12,
        DateTime.now().add(const Duration(days: 20)),
        false,
      ),
    );
    await _show(t, FinancesPanel(life: life, palette: _p));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
    expect(find.text('Netflix'), findsOneWidget);
    await t.enterText(find.byKey(const Key('fin-amount')), '12,50');
    await t.enterText(find.byKey(const Key('fin-what')), 'pizza');
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('fin-add')));
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await t.pump();
    expect(find.text('pizza'), findsOneWidget);
    expect(
      (t.widget(find.byKey(const Key('fin-total'))) as Text).data,
      '€ 12,50',
    );
  });

  test('wellbeing: nudges only while at the PC, not when busy', () async {
    final said = <String>[];
    var busy = false;
    final w = Wellbeing(
      InMemoryStore(),
      tell: said.add,
      busy: () => busy,
      now: () => DateTime(2026, 12, 17, 11),
    );
    await w.save(
      const WellbeingSettings(eyesEvery: 20, water: false, posture: false),
    );
    for (var i = 0; i < 39; i++) {
      await w.tick(idleSeconds: 5);
    }
    expect(said, isEmpty);
    busy = true;
    await w.tick(idleSeconds: 5);
    expect(said, isEmpty); // in a game: no nudge
    busy = false;
    await w.tick(idleSeconds: 5);
    expect(said, hasLength(1));
    // A real break resets the count.
    await w.tick(idleSeconds: 400);
    for (var i = 0; i < 30; i++) {
      await w.tick(idleSeconds: 5);
    }
    expect(said, hasLength(1));
    expect(await w.screenMinutes(), 35);
  });

  testWidgets('wellbeing panel: a glass of water, reminders off', (t) async {
    final w = Wellbeing(InMemoryStore(), tell: (_) {}, busy: () => false);
    await _show(t, WellbeingPanel(wellbeing: w, palette: _p));
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('wb-drink')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await t.pump();
    expect((t.widget(find.byKey(const Key('wb-glasses'))) as Text).data, '1');
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('wb-water')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await t.pump();
    expect(w.settings.water, isFalse);
    await t.tap(find.byKey(const Key('wb-break')));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('19'), findsOneWidget);
    await t.pump(const Duration(seconds: 20));
  });

  testWidgets('backup panel: password first, then a backup now', (t) async {
    final dir = Directory.systemTemp.createTempSync('aura_bkp');
    String? pw;
    final b = AutoBackup(
      InMemoryStore(),
      dir: () async => dir,
      readPassword: () async => pw,
      writePassword: (p) async => pw = p,
    );
    await _show(t, BackupPanel(backup: b, palette: _p));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
    expect(find.text('Nessun backup ancora'), findsOneWidget);
    await t.tap(find.byKey(const Key('backup-now')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('backup-pw')), 'segreta1');
    await t.enterText(find.byKey(const Key('backup-pw2')), 'segreta1');
    await t.tap(find.byKey(const Key('backup-pw-ok')));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await t.pumpAndSettle();
    expect(pw, 'segreta1');
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('backup-now')));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await t.pumpAndSettle();
    expect(find.text('Ultimo backup: oggi'), findsOneWidget);
    dir.deleteSync(recursive: true);
  });
}
