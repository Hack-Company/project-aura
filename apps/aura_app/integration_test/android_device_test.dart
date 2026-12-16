// Everything that only a real Android build can prove, on an emulator, with
// the real models downloaded by the app itself like a user would:
//   flutter drive --profile --driver=test_driver/integration_test.dart \
//     --target=integration_test/android_device_test.dart
// 1. Aura's own voice: synthesis and playback through the app's player.
// 2. The Italian wake word, through the onnxruntime bundled in the APK,
//    must fire when Aura's voice says "Aura" and stay quiet otherwise.
// 3. Offline listening understands Aura's voice.
// 4. The light on-device brain answers in Italian, the full phone one too.
// 5. Voice training: the takes set a threshold that hears "Aura" only.
// ignore_for_file: avoid_print
import 'dart:typed_data';

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:aura_app/main.dart';
import 'package:aura_app/src/adapters/aura_wake_word.dart';
import 'package:aura_app/src/adapters/home_link_net.dart';
import 'package:aura_app/src/adapters/kokoro_tts.dart';
import 'package:aura_app/src/adapters/local_llm.dart';
import 'package:aura_app/src/adapters/model_store.dart';
import 'package:aura_app/src/adapters/offline_stt.dart';
import 'package:aura_app/src/adapters/ort_lite.dart';
import 'package:aura_app/src/diagnostics_page.dart';
import 'package:aura_app/src/services.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<void> _ensure(ModelStore models, SpeechModel m) async {
  if (await models.isReady(m)) return;
  final w = Stopwatch()..start();
  await models.install(m).drain<void>();
  print('${m.id}: scaricato e installato in ${w.elapsed.inSeconds} s');
}

/// Naive 24 kHz -> 16 kHz.
Float32List _to16k(Float32List x) {
  final n = x.length * 2 ~/ 3;
  return Float32List.fromList(List.generate(n, (i) => x[i * 3 ~/ 2]));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final models = ModelStore();
  const voice = SpeechModel.auraVoice;

  Future<KokoroWorker> kokoro() async => KokoroWorker.spawn(
    model: await models.path(voice, 'model.onnx'),
    voices: await ensureBlendedVoices(await models.path(voice, 'voices.bin')),
    tokens: await models.path(voice, 'tokens.txt'),
  );

  Future<Float32List> say(KokoroWorker k, String text) async {
    final ipa = const ItalianG2p().toIpa(text);
    final a = await k.generate(ipa.runes.toList(), 1.0);
    expect(a.sampleRate, 24000);
    return _to16k(a.samples);
  }

  testWidgets('Aura speaks with her own voice', (_) async {
    await _ensure(models, voice);
    final tts = KokoroTextToSpeech(models);
    final w = Stopwatch()..start();
    await tts.warmUp();
    print('Voce di Aura caricata in ${w.elapsedMilliseconds} ms');
    w.reset();
    await tts
        .speak(
          'Ciao, sono Aura. Ti sento benissimo.',
          channel: OutputChannel.earbuds,
        )
        .timeout(const Duration(seconds: 90));
    print('Frase sintetizzata e riprodotta in ${w.elapsedMilliseconds} ms');
    await tts.dispose();
  }, timeout: const Timeout(Duration(minutes: 20)));

  testWidgets('several sentences play without pauses between them', (_) async {
    await _ensure(models, voice);
    final tts = KokoroTextToSpeech(models);
    await tts.warmUp();
    voiceTrace.start('prova');
    await tts.speak(
      'Il mio cervello in cloud non è ancora collegato. Scarica il mio '
      'cervello offline dalle impostazioni e ti rispondo davvero. A dopo.',
      channel: OutputChannel.earbuds,
    );
    final marks = voiceTrace.marks;
    for (final (label, at) in marks) {
      print('${at.inMilliseconds} ms  $label');
    }
    final starts = [
      for (final m in marks)
        if (m.$1 == 'audio parte') m.$2,
    ];
    final ends = [
      for (final m in marks)
        if (m.$1 == 'audio finito') m.$2,
    ];
    expect(starts, hasLength(3));
    for (var i = 1; i < starts.length; i++) {
      final gap = starts[i] - ends[i - 1];
      print('Pausa tra la frase $i e la ${i + 1}: ${gap.inMilliseconds} ms');
      expect(gap, lessThan(const Duration(milliseconds: 700)));
    }
    await tts.dispose();
  }, timeout: const Timeout(Duration(minutes: 20)));

  testWidgets('the Italian wake word hears "Aura" on Android', (_) async {
    await _ensure(models, voice);
    final k = await kokoro();
    Future<Uint8List> asset(String n) async =>
        (await rootBundle.load('assets/wake/$n')).buffer.asUint8List();
    final d = AuraWakeDetector.load(
      OrtLite.open(),
      await asset('melspectrogram.onnx'),
      await asset('embedding_model.onnx'),
      await asset('aura_it.onnx'),
    );
    Future<double> best(String text) async {
      final pcm = await say(k, text);
      final audio = Float32List(24000 + pcm.length + 8000)
        ..setRange(24000, 24000 + pcm.length, pcm);
      d.reset();
      var top = 0.0;
      for (var i = 0; i < audio.length; i += 1600) {
        final end = (i + 1600).clamp(0, audio.length);
        for (final s in d.accept(Float32List.sublistView(audio, i, end))) {
          if (s > top) top = s;
        }
      }
      print('"$text": punteggio massimo ${top.toStringAsFixed(3)}');
      return top;
    }

    expect(await best('Aura.'), greaterThan(0.9));
    expect(await best('Ehi Aura, che ore sono?'), greaterThan(0.9));
    expect(await best('Oggi piove e fa freddo.'), lessThan(0.5));
    k.close();
  }, timeout: const Timeout(Duration(minutes: 10)));

  testWidgets('voice training: takes set a personal threshold', (_) async {
    await _ensure(models, voice);
    final k = await kokoro();
    Future<Uint8List> asset(String n) async =>
        (await rootBundle.load('assets/wake/$n')).buffer.asUint8List();
    final d = AuraWakeDetector.load(
      OrtLite.open(),
      await asset('melspectrogram.onnx'),
      await asset('embedding_model.onnx'),
      await asset('aura_it.onnx'),
    );
    // Scores of [text], step by step, as the app's worker sees them.
    Future<List<double>> scores(String text, double speed) async {
      final ipa = const ItalianG2p().toIpa(text);
      final pcm = _to16k((await k.generate(ipa.runes.toList(), speed)).samples);
      final audio = Float32List(24000 + pcm.length + 8000)
        ..setRange(24000, 24000 + pcm.length, pcm);
      d.reset();
      return [
        for (var i = 0; i < audio.length; i += 1600)
          ...d.accept(
            Float32List.sublistView(
              audio,
              i,
              (i + 1600).clamp(0, audio.length),
            ),
          ),
      ];
    }

    bool fires(List<double> s, double t) {
      for (var i = 1; i < s.length; i++) {
        if (s[i] >= t && s[i - 1] >= t) return true;
      }
      return false;
    }

    // Five takes, keeping the best moment of each, like capture().
    final takes = [
      for (final speed in [0.9, 0.95, 1.0, 1.05, 1.1])
        (await scores('Aura.', speed)).reduce(max),
    ];
    final wake = AuraWakeWord();
    final t = await wake.saveVoice(takes);
    print('Prese: ${takes.map((e) => e.toStringAsFixed(2))}, tacca $t');
    expect(await wake.loadVoice(), t);
    expect(fires(await scores('Ehi Aura, che ore sono?', 1.0), t), isTrue);
    expect(fires(await scores('Oggi piove e fa freddo.', 1.0), t), isFalse);
    expect(await wake.saveVoice(const []), wake.threshold);
    expect(await wake.loadVoice(), isNull);
    k.close();
  }, timeout: const Timeout(Duration(minutes: 10)));

  testWidgets('offline listening understands what Aura says', (_) async {
    await _ensure(models, voice);
    await _ensure(models, SpeechModel.offlineListening);
    final k = await kokoro();
    final pcm = [...await say(k, 'Che tempo fa domani a Milano?')];
    k.close();
    pcm.addAll(List.filled(16000, 0.0));
    const m = SpeechModel.offlineListening;
    final stt = await OfflineSttWorker.spawn([
      for (final f in [
        'silero_vad.onnx',
        'encoder.int8.onnx',
        'decoder.int8.onnx',
        'joiner.int8.onnx',
        'tokens.txt',
      ])
        await models.path(m, f),
    ]);
    stt.reset();
    for (var i = 0; i < pcm.length; i += 1600) {
      stt.feed(
        Float32List.fromList(pcm.sublist(i, (i + 1600).clamp(0, pcm.length))),
      );
    }
    stt.flush();
    final text = (await stt.result).toLowerCase();
    stt.close();
    print('Trascritto: "$text"');
    expect(text, contains('tempo'));
    expect(text, contains('milano'));
  }, timeout: const Timeout(Duration(minutes: 20)));

  testWidgets('the light brain answers on the phone', (_) async {
    const m = SpeechModel.offlineBrainLite;
    await _ensure(models, m);
    final llm = LocalLlmClient(models, model: m, mobile: true);
    final w = Stopwatch()..start();
    await llm.warmUp();
    print('Cervello leggero caricato in ${w.elapsedMilliseconds} ms');
    final brain = AuraBrain(llm: llm, tts: RecordingTts());
    w.reset();
    await brain.handleUtterance('Ciao Aura, come stai?');
    print(
      'Risposta in ${w.elapsedMilliseconds} ms: ${brain.history.last.text}',
    );
    expect(llm.lastError, isNull, reason: '${llm.lastError}');
    expect(brain.history.last.text, isNotEmpty);
    await llm.dispose();
  }, timeout: const Timeout(Duration(minutes: 20)));

  testWidgets('the full phone brain (2B Q4_0) answers without stalling', (
    _,
  ) async {
    const m = SpeechModel.offlineBrainPhone;
    await _ensure(models, m);
    final heat = await thermalStatus();
    print('Stato termico: $heat');
    final llm = LocalLlmClient(
      models,
      model: m,
      mobile: true,
      thermal: thermalStatus,
    );
    final w = Stopwatch()..start();
    await llm.warmUp();
    print('Cervello completo caricato in ${w.elapsedMilliseconds} ms');
    final brain = AuraBrain(llm: llm, tts: RecordingTts());
    w.reset();
    await brain.handleUtterance('Quanto fa 17 per 23?');
    print(
      'Risposta in ${w.elapsedMilliseconds} ms: ${brain.history.last.text}',
    );
    expect(llm.lastError, isNull, reason: '${llm.lastError}');
    expect(brain.history.last.text, isNotEmpty);
    await llm.dispose();
    await models.delete(m);
  }, timeout: const Timeout(Duration(minutes: 30)));

  // The whole app as the user runs it: real services, light brain, Aura's
  // voice, encrypted memory. Answers must be real (no error lines), the
  // memory must be used, and the UI thread must stay responsive.
  testWidgets('Lumen: widgets, smooth scene, brain of the PC at home', (
    t,
  ) async {
    final services = await AuraServices.forPlatform();
    final memory = services.memory;
    await memory.eraseAll();
    final settings = (await AuraSettings.load(
      memory,
    )).copyWith(onboarded: true, permissionsAsked: true, batteryAsked: true);
    await settings.save(memory);
    settings.applyTo(services.brain);
    await services.brain.init();
    await t.pumpWidget(AuraApp(services: services));
    await t.pump(const Duration(seconds: 1));
    // The widgets, in a strip under the core on a phone.
    for (final id in ['ora', 'meteo', 'oggi']) {
      expect(find.byKey(Key('home-widget-$id')), findsOneWidget, reason: id);
    }

    // The photoreal scene while listening: longest gap between frames.
    services.brain.setListening(true);
    var last = DateTime.now();
    var worst = Duration.zero;
    final probe = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final now = DateTime.now();
      if (now.difference(last) > worst) worst = now.difference(last);
      last = now;
    });
    for (var i = 0; i < 180; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    probe.cancel();
    services.brain.setListening(false);
    print('Scena sul telefono: pausa più lunga ${worst.inMilliseconds} ms');
    expect(worst, lessThan(const Duration(milliseconds: 250)));

    // The PC at home (here a server inside the same phone, on loopback):
    // paired with the code, the phone's brain answers through it, and the
    // phone's own actions still run on the phone.
    final code = LinkCipher.newCode();
    var timerRan = false;
    final server = HomeLinkServer(
      HomeLinkHost(
        brain: () => _HomeBrain(() => timerRan = true),
        name: 'PC-DI-PROVA',
      ),
    );
    await server.start(code);
    await HomeLinkNet.save({'code': code, 'host': '127.0.0.1'});
    final control = services.homeLink!;
    expect(control.isPc, isFalse);
    expect(await control.probe!(), 'PC-DI-PROVA');
    await services.applyVoice(await AuraSettings.load(memory));
    final said = <String>[];
    final sub = services.brain.outputs.listen((o) => said.add(o.text));
    final turn = services.brain.handleUtterance('metti un timer di un minuto');
    while (!(await turn
        .then((_) => true)
        .timeout(const Duration(milliseconds: 50), onTimeout: () => false))) {
      await t.pump(const Duration(milliseconds: 16));
    }
    print('Risposta via PC di casa: ${said.join(' ')}');
    expect(said.join(' '), contains('Ci penso io dal PC'));
    expect(timerRan, isTrue, reason: 'il timer deve partire sul telefono');
    await sub.cancel();
    await control.pair!(null);
    await server.stop();
    await memory.eraseAll();
  });

  testWidgets('the real app: memory, offline answers, smooth UI', (t) async {
    await _ensure(models, voice);
    await _ensure(models, SpeechModel.offlineBrainLite);
    final services = await AuraServices.forPlatform();
    final memory = services.memory;
    await memory.eraseAll();
    final settings = (await AuraSettings.load(memory)).copyWith(
      onboarded: true,
      permissionsAsked: true,
      brain: BrainEngine.deviceLite,
      voice: VoiceEngine.aura,
      listen: ListenEngine.offline,
      batteryAsked: true,
    );
    await settings.save(memory);
    settings.applyTo(services.brain);
    await services.brain.init();
    await services.applyVoice(settings);
    final brain = services.brain
      ..estimator.set(const UserState(earbudsConnected: true));
    final said = <String>[];
    final sub = brain.outputs.listen((o) => said.add(o.text));
    await t.pumpWidget(AuraApp(services: services));

    Future<String> ask(String q) async {
      final w = Stopwatch()..start();
      final from = said.length;
      voiceTrace.start(q);
      final turn = brain.handleUtterance(q);
      while (!(await turn
          .then((_) => true)
          .timeout(const Duration(milliseconds: 50), onTimeout: () => false))) {
        await t.pump(const Duration(milliseconds: 16));
      }
      final answer = said.skip(from).join(' ');
      print('D: $q\nR: $answer (${w.elapsedMilliseconds} ms)');
      expect(answer, isNot(contains('incartata')));
      expect(answer, isNot(contains('Niente rete')));
      expect(answer, isNot(contains('non è riuscito')));
      return answer;
    }

    // Hands-free loop as on the phone: wake word on a shared microphone,
    // kept alive by the screen-off service.
    await (services.stt!.current as OfflineSpeechToText).warmUp();
    await services.voice!.start();
    expect(services.wake!.running, isTrue, reason: 'microfono non aperto');
    expect(
      await const MethodChannel('aura/listen').invokeMethod<bool>('start'),
      isTrue,
    );
    final turn = services.voice!.activate(ActivationSource.wakeWord);
    while (!(await turn
        .then((_) => true)
        .timeout(const Duration(milliseconds: 50), onTimeout: () => false))) {
      await t.pump(const Duration(milliseconds: 16));
    }
    final marks = {for (final (l, at) in voiceTrace.marks) l: at};
    for (final (l, at) in voiceTrace.marks) {
      print('${at.inMilliseconds} ms  $l');
    }
    expect(
      marks["primo segnale dall'ascolto"],
      lessThan(const Duration(milliseconds: 400)),
    );
    expect(
      marks['parola chiave di nuovo attiva']! - marks['conversazione finita']!,
      lessThan(const Duration(milliseconds: 300)),
    );

    // Main-thread probe during the conversation (start-up, with models
    // loading, is a one-off): the longest gap between 16 ms ticks.
    var last = DateTime.now();
    var worst = Duration.zero;
    var worstWhen = '';
    final probe = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final now = DateTime.now();
      final gap = now.difference(last);
      if (gap > worst) {
        worst = gap;
        final m = voiceTrace.marks;
        worstWhen = m.isEmpty
            ? ''
            : '${m.first.$1} -> ${m.last.$1} (${m.last.$2.inMilliseconds} ms)';
      }
      last = now;
    });

    await ask('ricordami che oggi devo scrivere al medico');
    expect(await ask('cosa devo fare oggi?'), contains('scrivere al medico'));
    await ask('Ciao Aura, come stai?');
    final who = await ask('A chi devo scrivere oggi?');
    expect(who.toLowerCase(), contains('medic'));
    probe.cancel();
    print(
      'Pausa più lunga del thread grafico: ${worst.inMilliseconds} ms, '
      'durante: $worstWhen',
    );
    expect(worst, lessThan(const Duration(milliseconds: 250)));

    // After Aura has spoken, the wake word microphone still delivers audio.
    var chunks = 0;
    final mic = services.wake!.audio.listen((_) => chunks++);
    await Future<void>.delayed(const Duration(seconds: 1));
    await mic.cancel();
    print('Microfono dopo le risposte: $chunks blocchi in 1 s');
    expect(chunks, greaterThan(3));

    // At rest, waiting for "Aura": the app must stay light.
    final cpu = CpuSampler()..sample();
    await Future<void>.delayed(const Duration(seconds: 10));
    final idle = cpu.sample()!;
    print(
      'A riposo: ${idle.total.toStringAsFixed(0)}% di un core, '
      '${(ProcessInfo.currentRss / 1048576).round()} MB; '
      '${idle.top.map((e) => '${e.$1} ${e.$2.toStringAsFixed(0)}%').join(', ')}',
    );
    expect(idle.total, lessThan(35));
    // A timer set as the model would: Aura says it when due.
    final timer = brain.reminders!.tools.firstWhere((x) => x.name == 'timer');
    expect(
      await timer.run({'secondi': 1, 'etichetta': 'di prova'}),
      startsWith('fatto: timer'),
    );
    await Future<void>.delayed(const Duration(seconds: 2));
    final before = said.length;
    await brain.tick();
    expect(said.skip(before).join(' '), contains('timer di prova'));

    // Phone actions answer through the Android side.
    final open = brain.tools.firstWhere((x) => x.name == 'apri_app');
    final opened = await open.run({'nome': 'Settings'});
    print('apri_app: $opened');
    expect(opened, startsWith('apro'));

    await services.voice!.stop();
    await const MethodChannel('aura/listen').invokeMethod<bool>('stop');
    await sub.cancel();
    await memory.eraseAll();
  }, timeout: const Timeout(Duration(minutes: 20)));
}

/// The PC's brain in the home-link test: starts the phone's timer through
/// the link, then answers.
class _HomeBrain implements LlmClient {
  _HomeBrain(this.onTimer);
  final void Function() onTimer;
  @override
  Stream<LlmDelta> stream(LlmRequest r) async* {
    final timer = r.tools.where((t) => t.name == 'timer').firstOrNull;
    if (timer != null) {
      final out = await timer.run({'secondi': 60, 'etichetta': 'prova'});
      if (out.startsWith('fatto: timer')) onTimer();
    }
    yield const LlmDelta('Ci penso io dal PC: timer avviato. ');
  }
}
