/// Web: no graphics card readings.
class GpuReading {
  const GpuReading({
    required this.name,
    required this.load,
    this.tempC,
    this.dedicated = false,
  });
  final String name;
  final double load;
  final int? tempC;
  final bool dedicated;
  String get shortName => name;
}

class GpuLoad {
  GpuLoad._();
  static final GpuLoad instance = GpuLoad._();
  List<GpuReading> sample() => const [];
  Map<String, int> dedicatedMb() => const {};
}
