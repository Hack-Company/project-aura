import 'package:aura_app/src/adapters/trimmed_tools.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';

AuraTool _t(String name, String d) => FunctionTool(
  name: name,
  description: d,
  inputSchema: const {'type': 'object', 'properties': {}},
  run: (_) async => '',
);

void main() {
  test('only the hinted and core tools go to the online brain', () {
    final tools = [
      for (var i = 0; i < 80; i++) _t('strumento_$i', 'qualcosa di inutile $i'),
      _t('meteo', 'Previsioni del tempo'),
      _t('promemoria', 'Ricorda qualcosa'),
      _t('notiziario', 'Le notizie del giorno'),
    ];
    final r = TrimmedToolsLlm.trim(
      LlmRequest(
        system: '',
        turns: const [Turn(TurnRole.user, 'aggiornami con le notizie')],
        tools: tools,
      ),
    );
    final names = r.tools.map((t) => t.name).toSet();
    expect(names, containsAll(['notiziario', 'meteo', 'promemoria']));
    expect(r.tools.length, lessThan(30));
  });
}
