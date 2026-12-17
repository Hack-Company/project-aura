/// "Allenamento colloquio" from the palette: the job and the kind of
/// interview, then Aura plays the interviewer by voice.
library;

import 'package:material_ui/material_ui.dart';

/// (job, kind, questions) or null when cancelled.
Future<(String, String, int)?> askCoachSetup(BuildContext context) =>
    showDialog<(String, String, int)>(
      context: context,
      builder: (_) => const _CoachDialog(),
    );

class _CoachDialog extends StatefulWidget {
  const _CoachDialog();

  @override
  State<_CoachDialog> createState() => _CoachDialogState();
}

class _CoachDialogState extends State<_CoachDialog> {
  final _job = TextEditingController();
  String _kind = 'conoscitivo';
  int _n = 6;

  @override
  void dispose() {
    _job.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Allenamento colloquio'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('coach-job'),
            controller: _job,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Per quale lavoro?',
              hintText: 'es. tecnico IT da Hi-Net Rimini',
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            children: [
              for (final k in const ['conoscitivo', 'tecnico', 'motivazionale'])
                ChoiceChip(
                  label: Text(k),
                  selected: _kind == k,
                  onSelected: (_) => setState(() => _kind = k),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Text('Domande'),
              Expanded(
                child: Slider(
                  value: _n.toDouble(),
                  min: 3,
                  max: 12,
                  divisions: 9,
                  label: '$_n',
                  onChanged: (v) => setState(() => _n = v.round()),
                ),
              ),
              Text('$_n'),
            ],
          ),
          const Text(
            'Ti faccio le domande a voce e commento ogni risposta; alla '
            'fine un voto e cosa migliorare. Rispondi senza dire "Aura".',
            style: TextStyle(color: Colors.white60, fontSize: 12),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annulla'),
      ),
      FilledButton(
        key: const Key('coach-start'),
        onPressed: () => Navigator.pop(context, (_job.text, _kind, _n)),
        child: const Text('Cominciamo'),
      ),
    ],
  );
}
