/// Feeds travel mode: the device's time zone every 15 minutes, and today's
/// exchange rates from the European Central Bank (Frankfurter, free, no
/// key).
library;

import 'dart:async';
import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:http/http.dart' as http;

class TravelWatch {
  TravelWatch(this.brain);
  final AuraBrain brain;
  Timer? _timer;
  final _rates = <String, (DateTime, double)>{};

  void start() {
    brain.travel?.rate = rate;
    unawaited(_check());
    _timer = Timer.periodic(const Duration(minutes: 15), (_) => _check());
  }

  Future<void> _check() async {
    try {
      final tz = await FlutterTimezone.getLocalTimezone();
      await brain.travelUpdate(tz.identifier, DateTime.now().timeZoneOffset);
    } catch (_) {}
  }

  /// One rate per currency pair, kept for 6 hours.
  Future<double?> rate(String from, String to) async {
    final key = '$from>$to';
    final hit = _rates[key];
    if (hit != null && DateTime.now().difference(hit.$1).inHours < 6) {
      return hit.$2;
    }
    try {
      final r = await http
          .get(
            Uri.https('api.frankfurter.dev', '/v1/latest', {
              'base': from,
              'symbols': to,
            }),
          )
          .timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return null;
      final v = (jsonDecode(r.body)['rates'] as Map?)?[to];
      if (v is! num) return null;
      _rates[key] = (DateTime.now(), v.toDouble());
      return v.toDouble();
    } catch (_) {
      return null;
    }
  }

  void dispose() => _timer?.cancel();
}
