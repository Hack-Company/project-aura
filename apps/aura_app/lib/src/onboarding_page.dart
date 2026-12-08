import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

import 'aura_orb.dart';

/// First run: who Aura is, what she will ask for and why. The OS permission
/// prompts appear only after the last step, one at a time.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onDone});
  final Future<void> Function() onDone;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _Step {
  const _Step(this.icon, this.title, this.body);
  final IconData icon;
  final String title;
  final String body;
}

const _steps = [
  _Step(Icons.auto_awesome, 'Piacere, sono Aura.',
      'Ti seguo durante la giornata e intervengo solo quando serve. Poche parole, al momento giusto, possibilmente con stile.'),
  _Step(Icons.headphones, 'Ti parlo all\'orecchio.',
      'Con gli auricolari ti parlo direttamente. Senza, ti scrivo in silenzio. Il vivavoce solo se me lo chiedi tu.'),
  _Step(Icons.mic_none, 'Chiamami per nome.',
      'Di\' "Aura", tocca gli auricolari o l\'orologio. La parola di attivazione viene riconosciuta sul telefono: l\'audio non esce mai.'),
  _Step(Icons.event_note, 'Cosa mi serve sapere.',
      'Calendario, posizione, battito e sonno dall\'orologio e, su Android, chi ti scrive. Appena tocchi "Iniziamo" ti chiedo tutti i permessi, uno dopo l\'altro: puoi dire di no a qualsiasi cosa.'),
  _Step(Icons.shield_outlined, 'I tuoi dati restano tuoi.',
      'Quello che ricordo è cifrato sul telefono. Al cloud arrivano solo domande anonimizzate, mai salute, posizione o messaggi. Puoi vedere, esportare e cancellare tutto da "I miei dati".'),
];

class _OnboardingPageState extends State<OnboardingPage> {
  int _i = 0;
  bool _busy = false;

  Future<void> _next() async {
    if (_i < _steps.length - 1) {
      setState(() => _i++);
      return;
    }
    setState(() => _busy = true);
    await widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final s = _steps[_i];
    final last = _i == _steps.length - 1;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520), // tablet / desktop
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const Spacer(),
                  if (_i == 0) const AuraOrb(phase: AuraPhase.idle, size: 140)
                  else Icon(s.icon, size: 72, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(height: 32),
                  Text(s.title,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 16),
                  Text(s.body,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16, color: Colors.white70)),
                  const Spacer(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var k = 0; k < _steps.length; k++)
                        Container(
                          width: 8,
                          height: 8,
                          margin: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: k == _i ? Colors.white : Colors.white24,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const Key('onboarding-next'),
                      onPressed: _busy ? null : _next,
                      child: Text(last ? 'Iniziamo' : 'Avanti'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
