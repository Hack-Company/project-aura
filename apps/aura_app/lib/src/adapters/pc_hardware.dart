/// What the PC can give Aura's brain: the best graphics card llama.cpp sees
/// through Vulkan, and the system memory. Used to pick the biggest brain
/// that runs smoothly, and shown in the settings.
library;

import 'dart:io';

import 'package:llamadart/llamadart.dart';

import 'model_store.dart';

class PcHardware {
  const PcHardware({
    this.gpuName,
    this.vramBytes = 0,
    this.discrete = false,
    this.ramBytes = 0,
  });

  /// Best graphics card, or null when only the CPU is usable.
  final String? gpuName;
  final int vramBytes;
  final bool discrete;
  final int ramBytes;

  static const _gb = 1024 * 1024 * 1024;

  double get vramGb => vramBytes / _gb;
  double get ramGb => ramBytes / _gb;

  /// A dedicated card with enough memory to hold a whole model.
  bool get usableGpu => gpuName != null && discrete && vramGb >= 3.5;

  /// The biggest brain that fits: 9B on a dedicated card with 8 GB, 4B with
  /// 4 GB of video memory or 16 GB of RAM, otherwise the 2B.
  SpeechModel get recommendedBrain {
    if (usableGpu && vramGb >= 7.5) return SpeechModel.offlineBrainPc9b;
    if (usableGpu || ramGb >= 15) return SpeechModel.offlineBrainPc4b;
    return SpeechModel.offlineBrain;
  }

  String get summary {
    final ram = ramBytes > 0 ? '${ramGb.round()} GB di RAM' : null;
    final gpu = usableGpu
        ? '$gpuName (${vramGb.toStringAsFixed(0)} GB)'
        : 'nessuna scheda video dedicata: uso il processore';
    return [gpu, ?ram].join(' · ');
  }

  static PcHardware? _cached;

  /// Never throws: anything that fails just means "CPU only".
  static Future<PcHardware> detect() async {
    final cached = _cached;
    if (cached != null) return cached;
    var ram = 0;
    try {
      if (Platform.isWindows) {
        final r = await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          '(Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory',
        ]);
        ram = int.tryParse('${r.stdout}'.trim()) ?? 0;
      } else if (Platform.isLinux) {
        final m = RegExp(
          r'MemTotal:\s+(\d+)',
        ).firstMatch(await File('/proc/meminfo').readAsString());
        ram = (int.tryParse(m?.group(1) ?? '') ?? 0) * 1024;
      }
    } catch (_) {}
    GpuDeviceInfo? best;
    LlamaEngine? probe;
    try {
      probe = LlamaEngine(LlamaBackend());
      final devices = await probe.listGpuDevices(
        probeBackends: const [GpuBackend.vulkan],
      );
      for (final d in devices) {
        final better =
            best == null ||
            (d.type == GpuDeviceType.discreteGpu &&
                best.type != GpuDeviceType.discreteGpu) ||
            (d.type == best.type && d.memoryTotalBytes > best.memoryTotalBytes);
        if (better) best = d;
      }
    } catch (_) {
      best = null;
    } finally {
      try {
        await probe?.dispose();
      } catch (_) {}
    }
    return _cached = PcHardware(
      gpuName: best?.description,
      vramBytes: best?.memoryTotalBytes ?? 0,
      discrete: best?.type == GpuDeviceType.discreteGpu,
      ramBytes: ram,
    );
  }
}
