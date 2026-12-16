import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'adapters/aura_wake_word.dart'
    if (dart.library.js_interop) 'adapters/aura_wake_word_web.dart';
import 'adapters/model_store.dart';
import 'adapters/speaker_id.dart';

/// "Allena la tua voce": the user says "Aura" five times and the wake word
/// learns their own pronunciation. A live bar shows how "Aura"-like the
/// microphone sounds right now.
class VoiceTrainingPage extends StatefulWidget {
  const VoiceTrainingPage({
    super.key,
    required this.wake,
    this.models,
    this.onVoicePrint,
  });
  final AuraWakeWord wake;

  /// Where the voice-print model is downloaded; null hides that section.
  final ModelStore? models;

  /// Called after a voice print is saved (the settings switch listening to
  /// the offline recognizer, the only one that can check it).
  final Future<void> Function()? onVoicePrint;

  /// Phrases read aloud to record the voice print: varied sounds, about
  /// four seconds each.
  static const phrases = [
    'Aura, che tempo farà domani pomeriggio a Milano?',
    'Ricordami di chiamare il dentista lunedì mattina alle nove.',
    'Metti un timer di dieci minuti per la pasta, per favore.',
  ];

  static const takes = 5;

  @override
  State<VoiceTrainingPage> createState() => _VoiceTrainingPageState();
}

class _VoiceTrainingPageState extends State<VoiceTrainingPage> {
  final _subs = <StreamSubscription<Object?>>[];
  var _level = 0.0;
  var _heard = false;
  Timer? _heardOff;
  var _enrolled = false;
  var _busy = false;
  var _done = 0;
  var _wasRunning = false;
  double? _threshold;
  String _status =
      'Premi «Inizia» e dimmi «Aura» quando te lo chiedo, '
      'con la voce di tutti i giorni.';

  AuraWakeWord get _wake => widget.wake;

  @override
  void initState() {
    super.initState();
    _wake.training = true;
    _wasRunning = _wake.running;
    _subs
      ..add(_wake.levels.listen((v) => setState(() => _level = v)))
      ..add(
        _wake.detections.listen((_) {
          _heardOff?.cancel();
          setState(() => _heard = true);
          _heardOff = Timer(
            const Duration(milliseconds: 1200),
            () => mounted ? setState(() => _heard = false) : null,
          );
        }),
      );
    _wake.loadVoice().then((v) {
      if (mounted) {
        setState(() {
          _enrolled = v != null;
          _threshold = v ?? _wake.threshold;
        });
      }
    });
    unawaited(_wake.start());
    SpeakerId.loadFamily().then((f) {
      if (mounted) setState(() => _family = f);
    });
    SpeakerId.load().then((p) {
      if (mounted) setState(() => _hasPrint = p != null);
    });
  }

  var _hasPrint = false;
  var _printBusy = false;
  String _printStatus = '';

  /// Records the phrases from the open microphone and saves the voice
  /// print (downloading the small model the first time).
  Future<void> _recordPrint({String? member}) async {
    final models = widget.models;
    if (models == null) return;
    setState(() {
      _printBusy = true;
      _printStatus = 'Preparo il riconoscimento della voce…';
    });
    try {
      if (!await models.isReady(SpeechModel.speakerId)) {
        await models.install(SpeechModel.speakerId).drain<void>();
      }
      final extractor = SpeakerId.extractor(
        await models.path(SpeechModel.speakerId, 'speaker.onnx'),
      );
      await _wake.start();
      final prints = <Float32List>[];
      for (final (i, phrase) in VoiceTrainingPage.phrases.indexed) {
        if (!mounted) return;
        setState(
          () => _printStatus =
              'Leggi ad alta voce (${i + 1} di '
              '${VoiceTrainingPage.phrases.length}):\n«$phrase»',
        );
        final chunks = <double>[];
        final sub = _wake.audio.listen(chunks.addAll);
        await Future<void>.delayed(const Duration(milliseconds: 4500));
        await sub.cancel();
        final p = SpeakerId.embed(extractor, Float32List.fromList(chunks));
        if (p.isNotEmpty) prints.add(p);
      }
      extractor.free();
      if (prints.length < 2) throw StateError('microfono muto');
      if (member != null) {
        await SpeakerId.saveMember(member, prints);
        _family = await SpeakerId.loadFamily();
      } else {
        await SpeakerId.save(prints);
      }
      await widget.onVoicePrint?.call();
      if (!mounted) return;
      setState(() {
        if (member == null) _hasPrint = true;
        _printStatus = member != null
            ? 'Fatto: riconosco $member dalla voce, con i suoi ricordi. '
                  'Le tue cose private restano tue.'
            : 'Fatto: da ora rispondo solo alla tua voce. La TV e le altre '
                  'persone le lascio parlare.';
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => _printStatus =
              'Non sono riuscita a registrarti: controlla il microfono e '
              'riprova.',
        );
      }
    } finally {
      if (mounted) setState(() => _printBusy = false);
    }
  }

  Map<String, SpeakerProfile> _family = const {};

  Future<void> _addMember() async {
    final name = await showDialog<String>(
      context: context,
      builder: (c) {
        final ctl = TextEditingController();
        return AlertDialog(
          title: const Text('Chi aggiungi?'),
          content: TextField(
            key: const Key('family-name'),
            controller: ctl,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Nome, es. Giulia'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Annulla'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, ctl.text.trim()),
              child: const Text('Registra la sua voce'),
            ),
          ],
        );
      },
    );
    if (name == null || name.isEmpty) return;
    await _recordPrint(member: name);
  }

  Future<void> _forgetMember(String name) async {
    await SpeakerId.forgetMember(name);
    _family = await SpeakerId.loadFamily();
    await widget.onVoicePrint?.call();
    if (mounted) setState(() {});
  }

  Future<void> _forgetPrint() async {
    await SpeakerId.forget();
    if (!mounted) return;
    setState(() {
      _hasPrint = false;
      _printStatus = 'Impronta dimenticata: ascolto di nuovo tutti.';
    });
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _heardOff?.cancel();
    _wake.training = false;
    if (!_wasRunning) unawaited(_wake.stop());
    super.dispose();
  }

  Future<void> _train() async {
    setState(() {
      _busy = true;
      _done = 0;
    });
    await _wake.start();
    final takes = <double>[];
    var misses = 0;
    while (takes.length < VoiceTrainingPage.takes && misses < 3 && mounted) {
      setState(
        () => _status =
            'Di\' «Aura» adesso (${takes.length + 1} di '
            '${VoiceTrainingPage.takes})',
      );
      final score = await _wake.capture();
      if (!mounted) return;
      if (score == null) {
        misses++;
        setState(() => _status = 'Non ti ho sentito. Riproviamo.');
      } else {
        misses = 0;
        takes.add(score);
        setState(() {
          _done = takes.length;
          _status = 'Presa.';
        });
      }
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    if (!mounted) return;
    if (takes.length < VoiceTrainingPage.takes) {
      setState(() {
        _busy = false;
        _status =
            'Il microfono non mi arriva. Controlla il permesso del '
            'microfono e riprova.';
      });
      return;
    }
    final t = await _wake.saveVoice(takes);
    if (!mounted) return;
    final weak = takes.where((s) => s < 0.3).length;
    setState(() {
      _busy = false;
      _enrolled = true;
      _threshold = t;
      _status = weak >= 3
          ? 'Fatto, ma ti riconosco a fatica: avvicina il telefono o parla '
                'un po\' più forte e ripeti. Intanto c\'è sempre il tasto '
                'delle cuffie.'
          : 'Fatto, ora conosco la tua voce. Prova a dire «Aura»: '
                'quando la barra passa la tacca compare «Ti ho sentito».';
    });
  }

  Future<void> _forget() async {
    final t = await _wake.saveVoice(const []);
    if (!mounted) return;
    setState(() {
      _enrolled = false;
      _threshold = t;
      _done = 0;
      _status = 'Voce dimenticata. Torno al riconoscimento generico.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Allena la tua voce')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Quanto mi sembra «Aura» quello che sento',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, box) {
              final t = _threshold ?? _wake.threshold;
              return Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      key: const Key('voice-level'),
                      value: _level.clamp(0, 1),
                      minHeight: 16,
                      color: _level >= t ? Colors.greenAccent : scheme.primary,
                    ),
                  ),
                  // The mark Aura must reach to wake up.
                  Positioned(
                    left: box.maxWidth * t - 1,
                    top: 0,
                    bottom: 0,
                    child: Container(width: 2, color: Colors.white),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          AnimatedOpacity(
            opacity: _heard ? 1 : 0,
            duration: const Duration(milliseconds: 150),
            child: const Text(
              'Ti ho sentito!',
              key: Key('voice-heard'),
              style: TextStyle(color: Colors.greenAccent, fontSize: 18),
            ),
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < VoiceTrainingPage.takes; i++)
                Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    i < _done ? Icons.circle : Icons.circle_outlined,
                    size: 16,
                    color: i < _done ? scheme.primary : Colors.white38,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _status,
            key: const Key('voice-train-status'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('voice-train-start'),
            onPressed: _busy ? null : _train,
            child: Text(_enrolled ? 'Ripeti l\'allenamento' : 'Inizia'),
          ),
          if (_enrolled && !_busy)
            TextButton(
              key: const Key('voice-forget'),
              onPressed: _forget,
              child: const Text('Dimentica la mia voce'),
            ),
          const SizedBox(height: 24),
          const Text(
            'Non salvo nessuna registrazione: solo la tacca, cioè quanto '
            'deve somigliare a «Aura» perché io mi svegli.',
            style: TextStyle(color: Colors.white60),
          ),
          if (widget.models != null) ...[
            const SizedBox(height: 32),
            Text(
              'Solo la mia voce',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Leggi tre frasi e imparo la tua impronta vocale: poi ignoro '
              'la TV e le altre persone. Salvo solo l\'impronta, mai la '
              'registrazione.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            if (_printStatus.isNotEmpty)
              Text(
                _printStatus,
                key: const Key('voice-print-status'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            const SizedBox(height: 12),
            FilledButton.tonal(
              key: const Key('voice-print-start'),
              onPressed: _printBusy || _busy ? null : _recordPrint,
              child: Text(
                _hasPrint ? 'Registra di nuovo' : 'Registra la mia voce',
              ),
            ),
            if (_hasPrint && !_printBusy)
              TextButton(
                key: const Key('voice-print-forget'),
                onPressed: _forgetPrint,
                child: const Text('Ascolta di nuovo tutti'),
              ),
            const SizedBox(height: 32),
            Text('Famiglia', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text(
              'Registra la voce di chi vive con te: lo riconosco, lo chiamo '
              'per nome e tengo i suoi ricordi separati dai tuoi. Email, '
              'messaggi, agenda e spese restano solo tuoi.',
              style: TextStyle(color: Colors.white70),
            ),
            for (final name in _family.keys)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.person_outline),
                title: Text(name),
                trailing: IconButton(
                  tooltip: 'Dimentica la voce di $name',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _printBusy ? null : () => _forgetMember(name),
                ),
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('family-add'),
              onPressed: _printBusy || _busy ? null : _addMember,
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Aggiungi un familiare'),
            ),
          ],
        ],
      ),
    );
  }
}
