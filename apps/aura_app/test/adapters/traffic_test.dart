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
    final opened = <Uri>[];
    final traffic = Traffic(
      client: client,
      open: (u) async {
        opened.add(u);
        return true;
      },
    );
    final tool = traffic.tools.first;
    expect(await tool.run({'a': 'Bergamo'}), contains('Google Maps'));
    expect(opened.single.host, 'www.google.com');
    expect(opened.single.queryParameters['destination'], '45.0,9.0');
    Connections.override = {
      'traffico': {'key': 'k'},
    };
    expect(
      await tool.run({'da': 'Milano', 'a': 'Bergamo'}),
      '15 minuti per 12 km, traffico scorrevole.',
    );
    final route = traffic.tools.last;
    expect(await route.run({'a': 'Bergamo', 'app': 'waze'}), contains('Waze'));
    expect(opened.last.toString(), contains('waze.com/ul?ll=45.0%2C9.0'));
  });

  test('a TomTom key is spotted in copied text', () {
    const k = 'Ab3dEf6hIj9kLm2nOp5qRs8tUv1wXy4z';
    expect(Traffic.keyPattern.firstMatch('chiave: $k ')?.group(0), k);
    expect(Traffic.keyPattern.hasMatch('${k}x'), isFalse);
  });
}
