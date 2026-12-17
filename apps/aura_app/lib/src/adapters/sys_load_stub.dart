/// Web: no machine readings.
class SysSample {
  const SysSample({
    required this.cpu,
    required this.ramUsedGb,
    required this.ramTotalGb,
    required this.idleSeconds,
    required this.onAc,
    this.battery,
  });
  final double cpu;
  final double ramUsedGb;
  final double ramTotalGb;
  final int idleSeconds;
  final bool onAc;

  /// Battery charge 0-100 on a laptop; null without a battery.
  final int? battery;
  double get ramPercent => ramTotalGb == 0 ? 0 : ramUsedGb / ramTotalGb * 100;
}

class SysLoad {
  SysLoad._();
  static final SysLoad instance = SysLoad._();
  String foregroundTitle() => '';
  bool minimizeForeground() => false;
  int clipboardSeq() => 0;
  double? processCpuSeconds() => null;
  List<String> windowTitles() => const [];
  SysSample sample() => const SysSample(
    cpu: 0,
    ramUsedGb: 0,
    ramTotalGb: 0,
    idleSeconds: 0,
    onAc: true,
  );
}
