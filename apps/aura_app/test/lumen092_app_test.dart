import 'package:aura_app/src/adapters/weather.dart';
import 'package:aura_app/src/prism/panels.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  panelTests();
  test('weather: the second service reads the same way', () {
    final text = Weather.summarizeOpenMeteo('Cattolica', {
      'current': {'temperature_2m': 2, 'weather_code': 0},
      'hourly': {
        'time': ['2026-12-15T00:00', '2026-12-15T23:00'],
        'temperature_2m': [-1.2, 9],
        'weather_code': [0, 61],
      },
    });
    expect(text, startsWith('Cattolica: ora 2 gradi, sereno; oggi tra -1 e 9'));
    expect(text, contains('Open-Meteo'));
  });

  test('weather: WMO codes in Italian', () {
    expect(Weather.wmo(3), 'nuvoloso');
    expect(Weather.wmo(95), 'temporali');
    expect(Weather.wmo(1234), 'variabile');
  });
}

void panelTests() {
  testWidgets('panel rows: the numbers end at the same right edge', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 340,
            child: Column(
              children: [
                PanelRow('Risposte riviste', '75'),
                PanelRow('Ricordi riordinati', '1'),
                PanelRow('Frasi', '5'),
              ],
            ),
          ),
        ),
      ),
    );
    final edges = [
      for (final v in ['75', '1', '5']) t.getBottomRight(find.text(v)).dx,
    ];
    expect(edges.toSet(), hasLength(1));
  });
}
