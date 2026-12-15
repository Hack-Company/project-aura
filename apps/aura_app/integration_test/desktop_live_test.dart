// The real desktop app (Windows on CI) as the user runs it:
//   flutter test integration_test/desktop_live_test.dart -d windows
// 1. Production services start on the PC and the home screen shows up.
// 2. Aura's own voice synthesizes on the PC (CI runners have no speakers,
//    so only synthesis is checked).
// 3. Timers fire and Aura says them; PC actions open real programs.
// 4. The animated core keeps the UI thread smooth.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_app/main.dart';
import 'package:aura_app/src/adapters/kokoro_tts.dart';
import 'package:aura_app/src/adapters/local_llm.dart';
import 'package:aura_app/src/adapters/model_store.dart';
import 'package:aura_app/src/adapters/calculator.dart';
import 'package:aura_app/src/adapters/connections.dart';
import 'package:aura_app/src/adapters/pc_hardware.dart';
import 'package:aura_app/src/adapters/pc_tools.dart';
import 'package:aura_app/src/adapters/weather.dart';
import 'package:aura_app/src/adapters/speaker_id.dart';
import 'package:aura_app/src/services.dart';
import 'package:aura_app/src/voice_training_page.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/widgets.dart' show Key;
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Aura live on the PC', (t) async {
    final models = ModelStore();
    const voice = SpeechModel.auraVoice;
    if (!await models.isReady(voice)) {
      final w = Stopwatch()..start();
      await models.install(voice).drain<void>();
      print('Voce scaricata in ${w.elapsed.inSeconds} s');
    }
    final k = await KokoroWorker.spawn(
      model: await models.path(voice, 'model.onnx'),
      voices: await ensureBlendedVoices(await models.path(voice, 'voices.bin')),
      tokens: await models.path(voice, 'tokens.txt'),
    );
    final w = Stopwatch()..start();
    final ipa = const ItalianG2p().toIpa('Ciao, sono Aura. Sono sul tuo PC.');
    final audio = await k.generate(ipa.runes.toList(), 1.0);
    print(
      'Voce di Aura sul PC: ${audio.samples.length / audio.sampleRate} s '
      'di audio in ${w.elapsedMilliseconds} ms',
    );
    expect(audio.samples.length, greaterThan(audio.sampleRate));
    k.close();

    // 0.7.1: the neural voice (Supertonic 3), downloaded and spoken here.
    const neural = SpeechModel.neuralVoice;
    if (!await models.isReady(neural)) {
      await models.install(neural).drain<void>();
    }
    final n = await KokoroWorker.spawn(
      model: '',
      voices: '',
      tokens: '',
      supertonicDir: File(await models.path(neural, 'tts.json')).parent.path,
    );
    final wav = '${Directory.systemTemp.path}/aura-neurale.wav';
    w.reset();
    expect(
      await n.generateFile(
        'Ciao, sono Aura: adesso parlo con la mia voce neurale.'.runes.toList(),
        1.0,
        wav,
      ),
      isTrue,
    );
    final secs = (await File(wav).length() - 44) / (44100 * 2);
    print(
      'Voce neurale sul PC: $secs s di audio in ${w.elapsedMilliseconds} ms',
    );
    expect(secs, greaterThan(2));
    expect(w.elapsedMilliseconds, lessThan(secs * 1000), reason: 'tempo reale');
    n.close();

    AuraServices.autoInstall = false; // the test installs what it needs
    final services = await AuraServices.forPlatform();
    final memory = services.memory;
    await memory.eraseAll();
    final settings = (await AuraSettings.load(
      memory,
    )).copyWith(onboarded: true, permissionsAsked: true);
    await settings.save(memory);
    settings.applyTo(services.brain);
    await services.brain.init();
    final brain = services.brain;
    final said = <String>[];
    final sub = brain.outputs.listen((o) => said.add(o.text));
    await t.pumpWidget(AuraApp(services: services));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('AURA'), findsOneWidget);
    // The microphone switch: muted, the wake word is off.
    expect(find.byKey(const Key('mute')), findsOneWidget);
    await services.setMicMuted(true);
    expect(services.wake?.running ?? false, isFalse);
    await services.setMicMuted(false);

    // Timer set as the model would: Aura says it when due.
    final timer = brain.reminders!.tools.firstWhere((x) => x.name == 'timer');
    expect(
      await timer.run({'secondi': 1, 'etichetta': 'di prova'}),
      startsWith('fatto: timer'),
    );
    await Future<void>.delayed(const Duration(seconds: 2));
    final before = said.length;
    await brain.tick();
    expect(said.skip(before).join(' '), contains('timer di prova'));

    // PC actions: the model's tools open real programs.
    final names = brain.tools.map((x) => x.name).toSet();
    print('Strumenti: $names');
    expect(names, containsAll(['apri_app', 'apri_sito', 'naviga']));
    if (Platform.isWindows) {
      final open = brain.tools.firstWhere((x) => x.name == 'apri_app');
      final r = await open.run({'nome': 'Blocco note'});
      print('apri_app: $r');
      expect(r, startsWith('apro'));
      await Future<void>.delayed(const Duration(seconds: 2));
      final tasks = await Process.run('tasklist', [
        '/FI',
        'IMAGENAME eq notepad.exe',
      ]);
      print(tasks.stdout);
      expect('${tasks.stdout}'.toLowerCase(), contains('notepad.exe'));
      await Process.run('taskkill', ['/F', '/IM', 'notepad.exe']);
    }

    // The animated core while listening: the longest gap between frames.
    brain.setListening(true);
    var last = DateTime.now();
    var worst = Duration.zero;
    var worstAt = 0;
    final started = DateTime.now();
    final raster = <int>[];
    void timings(List<FrameTiming> f) =>
        raster.addAll(f.map((x) => x.rasterDuration.inMilliseconds));
    SchedulerBinding.instance.addTimingsCallback(timings);
    final probe = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final now = DateTime.now();
      if (now.difference(last) > worst) {
        worst = now.difference(last);
        worstAt = now.difference(started).inMilliseconds;
      }
      last = now;
    });
    for (var i = 0; i < 180; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    probe.cancel();
    SchedulerBinding.instance.removeTimingsCallback(timings);
    brain.setListening(false);
    print(
      'Pausa più lunga con il nucleo animato: ${worst.inMilliseconds} ms '
      '(a $worstAt ms); disegno dei fotogrammi in ms: $raster',
    );
    expect(worst, lessThan(const Duration(milliseconds: 150)));

    await sub.cancel();
    await services.dispose();
    await memory.eraseAll();
  }, timeout: const Timeout(Duration(minutes: 20)));

  // The PC brain: hardware detected, the biggest model that fits picked,
  // the graphics card tried first and the CPU taken without crashing when
  // there is none (CI runners have no GPU). The answer must know the date.
  testWidgets('the PC brain picks the right model and answers', (_) async {
    final hw = await PcHardware.detect();
    print('Computer: ${hw.summary}; consigliato ${hw.recommendedBrain.id}');
    for (final m in [
      SpeechModel.offlineBrainPc4b,
      SpeechModel.offlineBrainPc9b,
    ]) {
      final r = await http.head(Uri.parse(m.url));
      print('${m.id}: HTTP ${r.statusCode}');
      expect(r.statusCode, 200, reason: m.url);
    }
    final models = ModelStore();
    final m = hw.recommendedBrain;
    if (!await models.isReady(m)) {
      final w = Stopwatch()..start();
      await models.install(m).drain<void>();
      print('${m.id}: scaricato in ${w.elapsed.inSeconds} s');
    }
    // Its eyes too: the vision projector for screenshots.
    final eyes = SpeechModel.visionFor(m);
    if (eyes != null) {
      final r = await http.head(Uri.parse(eyes.url));
      print('${eyes.id}: HTTP ${r.statusCode}');
      expect(r.statusCode, 200, reason: eyes.url);
      if (!await models.isReady(eyes)) await models.install(eyes).drain<void>();
    }
    final llm = LocalLlmClient(models, model: m, gpu: true);
    final w = Stopwatch()..start();
    await llm.warmUp();
    print('Caricato in ${w.elapsedMilliseconds} ms su: ${llm.device}');
    expect(llm.device, isNotEmpty);
    // The local brain has the PC actions too, as in the app.
    final opened = <String>[];
    final used = <String>[];
    AuraTool spy(AuraTool x) => FunctionTool(
      name: x.name,
      description: x.description,
      inputSchema: x.inputSchema,
      run: (i) {
        used.add(x.name);
        return x.run(i);
      },
    );
    if (Platform.isWindows) await Weather().setTown('Milano');
    final brain = AuraBrain(
      llm: llm,
      tts: RecordingTts(),
      memory: InMemoryStore(),
      tools: [
        spy(Calculator.tool),
        if (Platform.isWindows) ...[
          ...Weather().tools.map(spy),
          ...PcTools().tools
              .where(
                (x) =>
                    {'guarda_schermo', 'stato_pc', 'notizie'}.contains(x.name),
              )
              .map(spy),
        ],
        FunctionTool(
          name: 'apri_app',
          description:
              'Apre un programma installato sul computer, dal nome '
              '(es. "Spotify", "Word", "Calcolatrice").',
          inputSchema: const {
            'type': 'object',
            'properties': {
              'nome': {'type': 'string'},
            },
            'required': ['nome'],
          },
          run: (i) async {
            opened.add('${i['nome']}');
            return 'apro ${i['nome']}';
          },
        ),
      ],
    );
    for (final q in ['Che giorno è oggi?', 'Quanto fa 17 per 23?']) {
      w.reset();
      await brain.handleUtterance(q);
      print(
        'D: $q\nR: ${brain.history.last.text} (${w.elapsedMilliseconds} ms)',
      );
      expect(llm.lastError, isNull, reason: '${llm.lastError}');
    }
    final day = dayLabel(DateTime.now()).split(' ').first.toLowerCase();
    expect(
      brain.history[brain.history.length - 3].text.toLowerCase(),
      contains(day),
    );
    expect(brain.history.last.text, contains('391'));
    // Actions with no cloud: the on-device model calls the PC tool.
    w.reset();
    await brain.handleUtterance('Apri la calcolatrice');
    print(
      'Azione locale: $opened, R: ${brain.history.last.text} '
      '(${w.elapsedMilliseconds} ms)',
    );
    expect(llm.lastError, isNull, reason: '${llm.lastError}');
    expect(opened.join(' ').toLowerCase(), contains('calcolatrice'));
    if (Platform.isWindows) {
      // Real tools with no cloud: weather from the internet, eyes on the
      // screen, a morning briefing made by the local model.
      for (final q in [
        'Che tempo fa oggi?',
        'Guarda lo schermo e dimmi in breve cosa vedi.',
        // The user's own words from 0.7.0: real headlines, not invented.
        'cerca le ultime news tech',
      ]) {
        w.reset();
        await brain.handleUtterance(q);
        print(
          'D: $q\nR: ${brain.history.last.text} (${w.elapsedMilliseconds} ms, '
          'strumenti $used)',
        );
        expect(llm.lastError, isNull, reason: '${llm.lastError}');
      }
      expect(used, containsAll(['meteo', 'guarda_schermo', 'notizie']));
      // Who she is and what she can do: straight, from her real actions.
      await brain.handleUtterance('chi sei?');
      expect(brain.history.last.text, startsWith('Sono Aura'));
      await brain.handleUtterance('cosa sei in grado di fare?');
      print('Cosa sai fare: ${brain.history.last.text}');
      expect(brain.history.last.text, contains('notizie'));
      expect(llm.vision, isTrue);
      expect(
        brain.history.last.text.toLowerCase(),
        isNot(contains('non posso vedere')),
      );
      brain.estimator.set(brain.state.copyWith(speakerAllowed: true));
      brain.briefings = true;
      final spoken = <String>[];
      final s = brain.outputs.listen((o) => spoken.add(o.text));
      brain.briefingFacts = () => Weather().forecast();
      await brain.memory!.forget('briefing:mattina');
      w.reset();
      // As at PC start (any hour here): real data in, a summary out.
      final facts = await brain.briefingFacts!();
      await brain.initiative(
        '${AuraBrain.morningTask}\nDati aggiornati da usare (non inventare '
        'altro): meteo: $facts',
      );
      await s.cancel();
      print('Buongiorno: ${spoken.join(' ')} (${w.elapsedMilliseconds} ms)');
      expect(spoken.join(' '), isNotEmpty);
      expect(
        spoken.join(' ').toLowerCase(),
        anyOf(contains('milano'), contains('grad')),
      );
      await Connections.write(Weather.name, null);
    }
    // No GPU mark left behind: the next start is not forced to the CPU.
    final mark = File('${(await models.dirOf(m)).parent.path}/gpu_attempt');
    expect(await mark.exists(), isFalse);
    await llm.dispose();
  }, timeout: const Timeout(Duration(minutes: 45)));

  // "Solo la mia voce": a voice print from three phrases recognises a new
  // phrase of the same voice and scores a different voice lower.
  testWidgets('the voice print tells the user from other voices', (_) async {
    final models = ModelStore();
    for (final m in [SpeechModel.auraVoice, SpeechModel.speakerId]) {
      if (!await models.isReady(m)) await models.install(m).drain<void>();
    }
    final k = await KokoroWorker.spawn(
      model: await models.path(SpeechModel.auraVoice, 'model.onnx'),
      voices: await ensureBlendedVoices(
        await models.path(SpeechModel.auraVoice, 'voices.bin'),
      ),
      tokens: await models.path(SpeechModel.auraVoice, 'tokens.txt'),
    );
    Future<Float32List> say(String text) async {
      final ipa = const ItalianG2p().toIpa(text);
      final a = await k.generate(ipa.runes.toList(), 1.0);
      // 24 kHz -> 16 kHz.
      final n = a.samples.length * 2 ~/ 3;
      return Float32List.fromList(
        List.generate(n, (i) => a.samples[i * 3 ~/ 2]),
      );
    }

    // Another voice: the same audio played lower and slower.
    Float32List deeper(Float32List x) {
      const f = 0.75;
      final n = (x.length / f).floor();
      return Float32List.fromList(List.generate(n, (i) => x[(i * f).floor()]));
    }

    final ex = SpeakerId.extractor(
      await models.path(SpeechModel.speakerId, 'speaker.onnx'),
    );
    final prints = [
      for (final p in VoiceTrainingPage.phrases)
        SpeakerId.embed(ex, await say(p)),
    ];
    final profile = await SpeakerId.save(prints);
    final same = SpeakerId.cosine(
      SpeakerId.embed(
        ex,
        await say('Oggi pomeriggio vado in palestra con Luca.'),
      ),
      profile.print,
    );
    final other = SpeakerId.cosine(
      SpeakerId.embed(
        ex,
        deeper(await say('Oggi pomeriggio vado in palestra con Luca.')),
      ),
      profile.print,
    );
    print(
      'Impronta: soglia ${profile.threshold.toStringAsFixed(2)}, stessa voce '
      '${same.toStringAsFixed(2)}, voce diversa ${other.toStringAsFixed(2)}',
    );
    expect(same, greaterThanOrEqualTo(profile.threshold));
    expect(other, lessThan(same));
    ex.free();
    k.close();
    await SpeakerId.forget();
  }, timeout: const Timeout(Duration(minutes: 20)));
}
