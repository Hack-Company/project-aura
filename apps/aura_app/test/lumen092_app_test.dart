import 'package:aura_app/src/adapters/weather.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
