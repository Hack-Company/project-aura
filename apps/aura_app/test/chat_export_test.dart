import 'package:aura_app/src/chat_panel.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final at = DateTime(2026, 12, 16, 23, 55);
  final log = [
    stamped(const AuraOutput('› ciao', OutputChannel.silent), at: at),
    stamped(
      const AuraOutput('Ciao, come posso aiutarti?', OutputChannel.silent),
      at: at,
    ),
    stamped(
      const AuraOutput(
        'Domani alle 11:30 hai un colloquio.',
        OutputChannel.silent,
        proactive: true,
      ),
      at: at.add(const Duration(minutes: 1)),
    ),
    const AuraOutput('› parlami di astrofisica', OutputChannel.silent),
  ];

  test('one block per message, who spoke and when', () {
    final md = chatAsText(log, now: DateTime(2026, 12, 17, 0, 1));
    expect(md, contains('Esportata il 17/12/2026 alle 00:01'));
    expect(md, contains('**Tu** · 16/12 23:55\n\nciao\n\n'));
    expect(md, contains('**Aura** · 16/12 23:55\n\nCiao, come posso'));
    expect(md, contains('**Aura (di sua iniziativa)** · 16/12 23:56'));
    expect(md, contains('**Tu**\n\nparlami di astrofisica'));
  });

  test('a selection across messages is split back into them', () {
    // What the panel's selection gives: texts glued, label included.
    const sel =
        'come posso aiutarti?DI MIA INIZIATIVADomani alle 11:30 hai un '
        'colloquio.parlami';
    final picked = selectedMessages(log, sel)!;
    expect(picked.map((o) => o.text), [
      'come posso aiutarti?',
      'Domani alle 11:30 hai un colloquio.',
      '› parlami',
    ]);
    expect(chatAsText(picked), contains('**Tu**\n\nparlami'));
    expect(selectedMessages(log, 'ao, come')!.single.text, 'ao, come');
    expect(selectedMessages(log, 'non c\'è'), isNull);
  });
}
