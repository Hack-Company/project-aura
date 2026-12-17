/// A short guided tour of Aura, shown after a full reset (the memory is
/// empty again, so is what the user knew of her) and from the palette.
library;

import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'look_palette.dart';

class TourStep {
  const TourStep(this.icon, this.title, this.text);
  final IconData icon;
  final String title, text;
}

List<TourStep> tourSteps({required bool desktop}) => [
  const TourStep(
    Icons.waving_hand_outlined,
    'Ripartiamo da zero',
    'Ho dimenticato tutto, come mi hai chiesto. In un minuto ti rifaccio '
        'vedere cosa so fare; poi mi dici come ti chiami.',
  ),
  const TourStep(
    Icons.graphic_eq,
    'Parlami',
    'Di\' "Aura" e poi quello che ti serve, oppure scrivilo nella chat. Ti '
        'rispondo negli auricolari, o qui se sei al computer.',
  ),
  if (desktop)
    const TourStep(
      Icons.keyboard_command_key,
      'Ctrl + Spazio',
      'La tavolozza dei comandi: ogni pannello e ogni azione, cercando '
          'per parola. Calendario, lettore, note, finanze, monitor del PC...',
    ),
  if (desktop)
    const TourStep(
      Icons.volume_off_outlined,
      'Esc',
      'Mi zittisce subito quando parlo troppo. Non me la prendo. Quasi.',
    ),
  const TourStep(
    Icons.notifications_active_outlined,
    'Promemoria e routine',
    '"Ricordami alle 18 di chiamare Marco", "timer di 10 minuti", "avvia la '
        'routine lavoro": li tengo io e te li dico al momento giusto.',
  ),
  const TourStep(
    Icons.record_voice_over_outlined,
    'Solo la tua voce',
    'In Impostazioni registra la tua impronta vocale: così ignoro la TV e '
        'le altre persone, anche sul telefono.',
  ),
  const TourStep(
    Icons.shield_outlined,
    'I tuoi dati restano tuoi',
    'La mia memoria è cifrata su questo dispositivo. Dal pannello Backup '
        'puoi farne una copia cifrata, anche automatica.',
  ),
];

/// Shows the tour; true when the user saw it to the end.
Future<bool> openGuidedTour(
  BuildContext context,
  LookPalette p, {
  required bool desktop,
}) async =>
    await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, _, _) => GuidedTour(
        steps: tourSteps(desktop: desktop),
        palette: p,
      ),
      transitionBuilder: (_, a, _, child) => FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween(begin: 0.96, end: 1.0).animate(a),
          child: child,
        ),
      ),
    ) ??
    false;

class GuidedTour extends StatefulWidget {
  const GuidedTour({super.key, required this.steps, required this.palette});
  final List<TourStep> steps;
  final LookPalette palette;

  @override
  State<GuidedTour> createState() => _GuidedTourState();
}

class _GuidedTourState extends State<GuidedTour> {
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final s = widget.steps[_i];
    final lastStep = _i == widget.steps.length - 1;
    return Center(
      child: Material(
        type: MaterialType.transparency,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              width: 460,
              padding: const EdgeInsets.fromLTRB(28, 28, 28, 18),
              decoration: BoxDecoration(
                color: p.panel,
                borderRadius: BorderRadius.circular(26),
                border: Border.all(color: p.edge),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: Column(
                      key: ValueKey(_i),
                      children: [
                        Container(
                          width: 76,
                          height: 76,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: p.gradient,
                            boxShadow: [
                              BoxShadow(
                                color: p.a.withValues(alpha: 0.45),
                                blurRadius: 28,
                              ),
                            ],
                          ),
                          child: Icon(s.icon, size: 36, color: Colors.white),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          s.title,
                          key: const Key('tour-title'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w300,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          s.text,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white70,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var k = 0; k < widget.steps.length; k++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: k == _i ? 18 : 6,
                          height: 6,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: k == _i ? p.a : Colors.white24,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      TextButton(
                        key: const Key('tour-skip'),
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Salta'),
                      ),
                      const Spacer(),
                      if (_i > 0)
                        TextButton(
                          onPressed: () => setState(() => _i--),
                          child: const Text('Indietro'),
                        ),
                      FilledButton(
                        key: const Key('tour-next'),
                        onPressed: lastStep
                            ? () => Navigator.pop(context, true)
                            : () => setState(() => _i++),
                        child: Text(lastStep ? 'Iniziamo' : 'Avanti'),
                      ),
                    ],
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
