import 'package:aura_core/aura_core.dart';

import '../adapters/sys_load_stub.dart'
    if (dart.library.ffi) '../adapters/sys_load.dart';

/// The PC is free for Aura's own work: nobody has touched keyboard or mouse
/// for a few minutes, the processor is mostly idle, memory is not tight,
/// the PC is on mains power, and Aura herself is not busy with the user.
class PcIdleGate implements IdleGate {
  PcIdleGate({
    required this.auraIdle,
    this.awaySeconds = 180,
    this.maxCpu = 30,
    this.maxRam = 85,
    SysSample Function()? sample,
  }) : _sample = sample ?? SysLoad.instance.sample;

  final bool Function() auraIdle;
  final int awaySeconds;
  final double maxCpu;
  final double maxRam;
  final SysSample Function() _sample;
  final _cpu = <double>[];

  /// Why it is not free now (for the diagnostics), or null.
  String? lastReason;

  @override
  Future<bool> free() async {
    final s = _sample();
    _cpu.add(s.cpu);
    if (_cpu.length > 4) _cpu.removeAt(0);
    final cpu = _cpu.reduce((a, b) => a + b) / _cpu.length;
    lastReason = !auraIdle()
        ? 'Aura è impegnata'
        : s.idleSeconds < awaySeconds
        ? 'stai usando il PC'
        : cpu > maxCpu
        ? 'processore occupato (${cpu.round()}%)'
        : s.ramPercent > maxRam
        ? 'memoria quasi piena'
        : !s.onAc
        ? 'a batteria'
        : null;
    return lastReason == null;
  }
}
