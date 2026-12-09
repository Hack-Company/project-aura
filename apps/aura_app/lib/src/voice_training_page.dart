import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'adapters/aura_wake_word.dart'
    if (dart.library.js_interop) 'adapters/aura_wake_word_web.dart';

/// "Allena la tua voce": the user says "Aura" five times and the wake word
/// learns their own pronunciation. A live bar shows how "Aura"-like the
/// microphone sounds right now.
class VoiceTrainingPage extends StatefulWidget {
  const VoiceTrainingPage({super.key, required this.wake});
  final AuraWakeWord wake;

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
        ],
      ),
    );
  }
}
