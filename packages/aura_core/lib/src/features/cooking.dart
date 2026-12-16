/// Hands-free cooking: the model writes the recipe in steps once, then
/// "avanti", "ripeti", "indietro", "ingredienti" are answered on the spot
/// (no model, no wait, wet hands welcome), with timers from the steps.
library;

import '../ports.dart';

class CookingMode {
  CookingMode({this.startTimer});

  /// Starts a timer of [minutes] named [label] (the brain's reminders).
  Future<void> Function(int minutes, String label)? startTimer;

  String? dish;
  List<String> steps = const [];
  List<String> ingredients = const [];
  int step = -1;

  bool get active => dish != null;

  static final _next = RegExp(
    r'^(ok\s+)?(avanti|prossimo|successivo|vai avanti|fatto|e poi|poi)\b',
    caseSensitive: false,
  );
  static final _repeat = RegExp(
    r'^(ripeti|di nuovo|come\??$|cosa hai detto)',
    caseSensitive: false,
  );
  static final _back = RegExp(
    r'^(indietro|torna indietro|passo prima|precedente)',
    caseSensitive: false,
  );
  static final _ingredients = RegExp(r'ingredient', caseSensitive: false);
  static final _stop = RegExp(
    r'^(basta( cucinare)?|fine ricetta|ho finito|stop ricetta|esci dalla '
    r'ricetta)',
    caseSensitive: false,
  );
  static final _minutes = RegExp(
    r'(\d{1,3})\s*(?:-\s*\d{1,3}\s*)?min',
    caseSensitive: false,
  );

  /// An answer for [text] while cooking, or null to let the model answer.
  Future<String?> handle(String text) async {
    if (!active) return null;
    final t = text.trim().replaceAll(
      RegExp(r'^aura[,\s]+', caseSensitive: false),
      '',
    );
    if (_stop.hasMatch(t)) {
      final d = dish;
      dish = null;
      return 'Fine ricetta. Buon appetito con $d!';
    }
    if (_ingredients.hasMatch(t) && t.split(' ').length <= 6) {
      return ingredients.isEmpty
          ? 'Non mi hai dato gli ingredienti.'
          : 'Ingredienti: ${ingredients.join(', ')}.';
    }
    if (_repeat.hasMatch(t)) return _say(step < 0 ? 0 : step);
    if (_back.hasMatch(t)) return _say((step - 1).clamp(0, steps.length - 1));
    if (_next.hasMatch(t)) {
      if (step + 1 >= steps.length) {
        dish = null;
        return 'Era l\'ultimo passo: hai finito. Buon appetito!';
      }
      return _say(step + 1, timer: true);
    }
    return null;
  }

  Future<String> _say(int i, {bool timer = false}) async {
    step = i;
    final s = steps[i];
    var out = 'Passo ${i + 1} di ${steps.length}: $s';
    final m = _minutes.firstMatch(s);
    if (timer && m != null && startTimer != null) {
      final min = int.parse(m[1]!);
      if (min > 0 && min <= 240) {
        await startTimer!(min, '$dish, passo ${i + 1}');
        out += ' Timer di $min minuti partito.';
      }
    }
    return out;
  }

  late final AuraTool tool = FunctionTool(
    name: 'cucina',
    description:
        'Modalità cucina a mani libere: quando l\'utente vuole '
        'cucinare qualcosa ("cuciniamo la carbonara", "guidami nella '
        'ricetta del tiramisù"). Scrivi tu la ricetta: ingredienti con le '
        'dosi e passi brevi, uno per azione, con i minuti quando servono. '
        'Poi l\'utente dice "avanti", "ripeti", "indietro", "ingredienti".',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'piatto': {'type': 'string'},
        'persone': {'type': 'integer'},
        'ingredienti': {
          'type': 'array',
          'items': {'type': 'string'},
        },
        'passi': {
          'type': 'array',
          'items': {'type': 'string'},
        },
      },
      'required': ['piatto', 'passi'],
    },
    run: (i) async {
      final ps = [
        for (final p in (i['passi'] as List? ?? const []))
          if ('$p'.trim().isNotEmpty) '$p'.trim(),
      ];
      if (ps.isEmpty) return 'mancano i passi della ricetta';
      dish = '${i['piatto'] ?? 'la ricetta'}';
      steps = ps;
      ingredients = [
        for (final p in (i['ingredienti'] as List? ?? const [])) '$p',
      ];
      step = -1;
      return 'modalità cucina pronta: ${ps.length} passi. Di\' in una frase '
          'gli ingredienti principali e che quando è pronto basta dire '
          '"avanti".';
    },
  );
}
