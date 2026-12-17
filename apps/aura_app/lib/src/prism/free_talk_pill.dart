/// While a free conversation runs: a small pill at the top, to see that
/// the microphone stays open and to close it with a tap.
library;

import 'package:aura_core/aura_core.dart';
import 'package:material_ui/material_ui.dart';

import 'look_palette.dart';

class FreeTalkPill extends StatelessWidget {
  const FreeTalkPill({super.key, required this.voice, required this.palette});
  final VoiceController voice;
  final LookPalette palette;

  @override
  Widget build(BuildContext context) => StreamBuilder<bool>(
    stream: voice.freeTalkChanges,
    initialData: voice.freeTalk,
    builder: (context, snap) => AnimatedPositioned(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      top: snap.data == true ? 14 : -60,
      left: 0,
      right: 0,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const Key('free-talk-pill'),
            borderRadius: BorderRadius.circular(20),
            onTap: () => voice.endFreeTalk(),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: palette.panel,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: palette.a.withValues(alpha: 0.6)),
                boxShadow: [
                  BoxShadow(
                    color: palette.a.withValues(alpha: 0.3),
                    blurRadius: 18,
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.forum_outlined, size: 16, color: palette.a),
                  const SizedBox(width: 8),
                  const Text('Chiacchierata in corso · tocca per chiudere'),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
