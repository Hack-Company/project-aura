import 'package:aura_app/src/adapters/local_llm.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'the local model does not see the same confirmation again and again',
    () {
      Turn u(String t) => Turn(TurnRole.user, t);
      Turn a(String t) => Turn(TurnRole.aura, t);
      final turns = [
        u('timer 12 minuti'),
        a('Ho impostato il timer di 12 minuti.'),
        u('timer 12 minuti'),
        a('Ho impostato il timer di 12 minuti.'),
        u('timer 12 minuti'),
        a('Ho impostato il timer di 12 minuti.'),
        u('che tempo fa?'),
        a('Sole.'),
        u('notizie?'),
      ];
      final seen = recentForLocal(turns);
      expect(seen.map((t) => t.text), [
        'timer 12 minuti',
        'Ho impostato il timer di 12 minuti.',
        'che tempo fa?',
        'Sole.',
        'notizie?',
      ]);
    },
  );
}
