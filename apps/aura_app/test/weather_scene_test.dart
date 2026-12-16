import 'package:aura_app/src/prism/weather_scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('reads the summary', () {
    final r = WeatherReading.parse(
      'Roma: ora 12 gradi, poco nuvoloso; oggi tra 8 e 15 gradi, '
      'più tardi pioggia (dati Open-Meteo)',
    )!;
    expect(r.now, 12);
    expect(r.min, 8);
    expect(r.max, 15);
    expect(r.sky, Sky.partly);
    expect(r.later, 'pioggia');
    expect(WeatherReading.skyOf('temporali'), Sky.storm);
    expect(WeatherReading.parse('meteo non disponibile'), isNull);
  });

  test('cold is blue, hot is red', () {
    expect(tempColor(-10).b > tempColor(-10).r, isTrue);
    expect(tempColor(35).r > tempColor(35).b, isTrue);
  });

  testWidgets('every sky paints without errors', (tester) async {
    for (final sky in Sky.values) {
      for (final night in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: WeatherScene(sky: sky, night: night),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('coloured readout', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: WeatherView(
            text: 'Roma: ora 30 gradi, sereno; oggi tra 22 e 33 gradi',
            night: false,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final t = tester.widget<Text>(find.byKey(const Key('weather-now')));
    expect(t.data, '30°');
    expect(t.style!.color, tempColor(30));
    expect(find.text('Sereno'), findsOne);
  });
}
