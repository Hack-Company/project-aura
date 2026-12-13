import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('context reminders fire once on the matching app or sender', () async {
    final store = InMemoryStore();
    final r = ContextReminders(store);
    await r.add('Excel', 'aggiorna il budget');
    await r.add('Marco Rossi', 'chiedi dei biglietti');
    expect(await r.match('Documento1 - Word'), isEmpty);
    expect(await r.match('budget.xlsx - Excel'), ['aggiorna il budget']);
    expect(await r.match('budget.xlsx - Excel'), isEmpty);
    expect(await r.match('Email da Marco Rossi <m@x.it>: cena'), [
      'chiedi dei biglietti',
    ]);
    expect(await r.any, isFalse);
  });

  test('brain says context reminders on email signals', () async {
    final tts = RecordingTts();
    final brain = AuraBrain(
      llm: FakeLlm(delay: Duration.zero),
      tts: tts,
      memory: InMemoryStore(),
    );
    brain.estimator.set(brain.state.copyWith(speakerAllowed: true));
    brain.contextReminders = ContextReminders(brain.memory!);
    await brain.contextReminders!.add('Giulia', 'restituisci il libro');
    await brain.contextEvent('Email da Giulia: ciao');
    expect(tts.spoken.single.$1, contains('restituisci il libro'));
  });

  test('pomodoro schedules blocks and breaks, and stops', () async {
    final store = InMemoryStore();
    final now = DateTime(2026, 12, 13, 9);
    final p = Pomodoro(Reminders(store), now: () => now);
    final out = await p.start(work: 25, rest: 5, rounds: 2);
    expect(out, contains('fine alle 9:55'));
    final pend = await Reminders(store).pending();
    expect(pend.map((e) => e.at.minute), [25, 30, 55]);
    expect(await p.status(), contains('pausa'));
    expect(await p.stop(), 'pomodoro fermato');
    expect(await Reminders(store).pending(), isEmpty);
  });

  test('diary writes today and reads back', () async {
    final store = InMemoryStore();
    final d = Diary(store, now: () => DateTime(2026, 12, 13, 21, 5));
    final tool = d.tools.single;
    await tool.run({'azione': 'scrivi', 'testo': 'Giornata piena, ok.'});
    expect(
      await tool.run({'azione': 'leggi'}),
      contains('2026-12-13: [21:05] Giornata piena'),
    );
  });

  test('clipboard history keeps texts, skips secrets, copies back', () async {
    final store = InMemoryStore();
    String? copied;
    final h = ClipboardHistory(store, copy: (t) async => copied = t);
    await h.add('https://esempio.it/pagina');
    await h.add('Xk9!pQ2#zL7m');
    await h.add('riunione alle 15 con Anna');
    expect(await h.items(), [
      'riunione alle 15 con Anna',
      'https://esempio.it/pagina',
    ]);
    final tool = h.tools.single;
    expect(await tool.run({'azione': 'elenca'}), contains('2. https'));
    await tool.run({'azione': 'copia', 'cerca': 'esempio'});
    expect(copied, 'https://esempio.it/pagina');
    await tool.run({'azione': 'spegni'});
    await h.add('altro testo');
    expect(await h.items(), isEmpty);
  });

  test('document index finds the right passage and survives JSON', () {
    final idx = DocIndex()
      ..addDocument(
        r'C:\Users\u\Documents\contratto.txt',
        'Il canone di affitto è di 800 euro al mese. Il contratto dura '
            'quattro anni e si rinnova automaticamente.',
      )
      ..addDocument(
        r'C:\Users\u\Documents\ricetta.md',
        'La pasta al pomodoro richiede basilico fresco e olio buono.',
      );
    expect(
      idx.search('quanto pago di affitto?').first.path,
      endsWith('contratto.txt'),
    );
    final back = DocIndex.fromJson(idx.toJson());
    expect(back.fileCount, 2);
    expect(back.search('basilico').first.path, endsWith('ricetta.md'));
    back.remove(r'C:\Users\u\Documents\ricetta.md');
    expect(back.search('basilico'), isEmpty);
  });

  test('document tool cites the file', () async {
    final idx = DocIndex()
      ..addDocument('a/note.txt', 'Password del wifi in cucina.');
    final out = await DocIndex.tool(() => idx).run({'domanda': 'wifi'});
    expect(out, startsWith('[note.txt]'));
  });

  test('deep research reads pages and numbers the sources', () async {
    final r = DeepResearch(
      search: (_) async => [
        (title: 'A', url: 'https://a.it/1'),
        (title: 'A bis', url: 'https://a.it/2'),
        (title: 'B', url: 'https://b.it/x'),
      ],
      read: (u) async => u.contains('a.it')
          ? 'Le batterie al sodio costano meno. Il meteo è bello.'
          : 'Le batterie al sodio hanno densità minore del litio.',
    );
    final out = await r.run('batterie al sodio');
    expect(out, contains('[1] A — https://a.it/1'));
    expect(out, contains('[2] B — https://b.it/x'));
  });

  test('writing style learns from long messages only', () async {
    final s = WritingStyle(InMemoryStore());
    await s.observe('che ore sono');
    await s.observe(
      'Ciao Luca, ti scrivo per dirti che domani non riesco a venire!',
    );
    expect((await s.samples()).length, 1);
    final out = await s.tool.run({'a_chi': 'Luca'});
    expect(out, contains('dà del tu'));
    expect(out, contains('aspetta'));
  });

  test('live translation answers with the translation until stopped', () async {
    final tts = RecordingTts();
    final brain = AuraBrain(
      llm: FakeLlm(
        delay: Duration.zero,
        reply: (r) => r.system.contains('interprete') ? 'Good morning.' : 'Ok.',
      ),
      tts: tts,
      memory: InMemoryStore(),
    );
    brain.estimator.set(brain.state.copyWith(speakerAllowed: true));
    await translationTool(brain).run({'lingua': 'inglese'});
    await brain.handleUtterance('buongiorno');
    expect(tts.spoken.last.$1, 'Good morning.');
    await brain.handleUtterance('basta tradurre');
    expect(brain.translateTo, isNull);
    await brain.handleUtterance('come va');
    expect(tts.spoken.last.$1, 'Ok.');
  });

  test('read aloud speaks a queued text after the answer', () async {
    final tts = RecordingTts();
    late AuraBrain brain;
    brain = AuraBrain(
      llm: FakeLlm(delay: Duration.zero, reply: (_) => 'Ecco.'),
      tts: tts,
      memory: InMemoryStore(),
    );
    brain.estimator.set(brain.state.copyWith(speakerAllowed: true));
    brain.queueReading('Prima frase del testo. Seconda frase del testo.');
    await brain.handleUtterance('leggimi questo articolo');
    final said = tts.spoken.map((e) => e.$1).toList();
    expect(said.first, 'Ecco.');
    expect(said.skip(1).join(' '), contains('Seconda frase'));
  });

  test('meeting notes transcribe until "fine riunione" and save', () async {
    final brain = AuraBrain(
      llm: FakeLlm(delay: Duration.zero),
      tts: RecordingTts(),
      memory: InMemoryStore(),
    );
    final voice = VoiceController(
      brain: brain,
      stt: ScriptedStt([
        'partiamo dal budget del prossimo anno',
        'Anna prepara le slide entro venerdì',
        'Aura fine riunione',
      ]),
    );
    String? saved;
    final notes = MeetingNotes(
      voice: () => voice,
      llm: FakeLlm(
        delay: Duration.zero,
        reply: (_) => '- Budget. - Anna: slide entro venerdì.',
      ),
      save: (title, text) async {
        saved = text;
        return 'Documenti';
      },
    );
    String? done;
    notes.start((d) => done = d);
    for (var i = 0; i < 50 && done == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(done, contains('salvati in Documenti'));
    expect(saved, contains('Anna prepara le slide'));
    expect(saved, contains('## Riassunto'));
    expect(saved, isNot(contains('fine riunione')));
    expect(jsonEncode(saved).isNotEmpty, isTrue);
  });
}
