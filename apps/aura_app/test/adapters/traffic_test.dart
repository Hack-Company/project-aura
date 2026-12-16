import 'package:aura_app/src/adapters/connections.dart';
import 'package:aura_app/src/adapters/traffic.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  tearDown(() => Connections.override = null);

  test('spoken travel time', () {
    expect(
      Traffic.spoken(travel: 1500, delay: 420, meters: 18200),
      '25 minuti per 18 km, di cui 7 di coda.',
    );
    expect(
      Traffic.spoken(travel: 4000, delay: 30, meters: 5400),
      '1 ora e 7 per 5.4 km, traffico scorrevole.',
    );
  });

  test('without a key it says so, with a key it asks TomTom', () async {
    Connections.override = {};
    final client = MockClient((r) async {
      if (r.url.host == 'nominatim.openstreetmap.org') {
        return http.Response(
          '[{"display_name":"X","lat":"45","lon":"9"}]',
          200,
        );
      }
      expect(r.url.queryParameters['traffic'], 'true');
      return http.Response(
        '{"routes":[{"summary":{"travelTimeInSeconds":900,'
        '"trafficDelayInSeconds":0,"lengthInMeters":12000}}]}',
        200,
      );
    });
    final tool = Traffic(client: client).tools.single;
    expect(await tool.run({'a': 'Bergamo'}), contains('chiave gratuita'));
    Connections.override = {
      'traffico': {'key': 'k'},
    };
    expect(
      await tool.run({'da': 'Milano', 'a': 'Bergamo'}),
      '15 minuti per 12 km, traffico scorrevole.',
    );
  });
}
