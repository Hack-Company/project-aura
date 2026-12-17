import 'dart:io';

/// One thermal zone of the PC (ACPI, usually the processor area).
typedef ThermalZone = ({String name, double celsius, int passiveLimit});

/// Heat readings Windows gives without admin rights: the ACPI thermal
/// zones (with how much they slow the processor) and the fans it lists.
class ThermalReading {
  const ThermalReading({this.zones = const [], this.fans = const []});
  final List<ThermalZone> zones;

  /// (name, status, rpm or null when the fan does not say).
  final List<({String name, String status, int? rpm})> fans;

  double? get hottest => zones.isEmpty
      ? null
      : zones.map((z) => z.celsius).reduce((a, b) => a > b ? a : b);

  /// Windows is slowing the processor down to cool it.
  bool get throttling => zones.any((z) => z.passiveLimit < 100);

  static const script =
      r"foreach($x in Get-CimInstance Win32_PerfFormattedData_Counters_ThermalZoneInformation)"
      r"{'Z|'+$x.Name+'|'+$x.HighPrecisionTemperature+'|'+$x.PercentPassiveLimit};"
      r"foreach($f in Get-CimInstance Win32_Fan){'F|'+$f.Name+'|'+$f.Status+'|'+$f.DesiredSpeed}";

  static ThermalReading parse(String out) {
    final zones = <ThermalZone>[];
    final fans = <({String name, String status, int? rpm})>[];
    for (final line in out.split(RegExp(r'\r?\n'))) {
      final f = line.trim().split('|');
      if (f.length < 4) continue;
      if (f[0] == 'Z') {
        final tenthK = double.tryParse(f[2]);
        if (tenthK == null || tenthK <= 0) continue;
        final c = tenthK / 10 - 273.15;
        if (c < 5 || c > 130) continue; // a zone that reports nonsense
        final name = f[1].replaceAll(RegExp(r'^\\?_TZ\.'), '');
        zones.add((
          name: name,
          celsius: c,
          passiveLimit: int.tryParse(f[3]) ?? 100,
        ));
      } else if (f[0] == 'F') {
        final rpm = int.tryParse(f[3]);
        fans.add((name: f[1], status: f[2], rpm: rpm == 0 ? null : rpm));
      }
    }
    return ThermalReading(zones: zones, fans: fans);
  }

  static ThermalReading? _last;
  static DateTime _at = DateTime(2000);

  /// At most once a minute (it starts PowerShell).
  static Future<ThermalReading?> read() async {
    if (!Platform.isWindows) return null;
    final now = DateTime.now();
    if (now.difference(_at).inSeconds < 60) return _last;
    _at = now;
    try {
      final r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ]).timeout(const Duration(seconds: 20));
      _last = parse('${r.stdout}');
    } catch (_) {}
    return _last;
  }
}
