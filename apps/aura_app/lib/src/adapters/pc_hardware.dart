/// What the PC can give Aura's brain: the best graphics card llama.cpp sees
/// through Vulkan, and the system memory. Used to pick the biggest brain
/// that runs smoothly, and shown in the settings.
library;

import 'dart:io';

import 'package:llamadart/llamadart.dart';

import 'crash_guard.dart';
import 'gpu_load_stub.dart' if (dart.library.ffi) 'gpu_load.dart';
import 'model_store.dart';

class PcHardware {
  const PcHardware({
    this.gpuName,
    this.vramBytes = 0,
    this.discrete = false,
    this.ramBytes = 0,
    this.gpuIndex,
    this.gpus = const [],
  });

  /// llama.cpp's index of the best card ([GpuDeviceInfo.mainGpu]): the
  /// brain goes there alone, never split with the integrated graphics.
  final int? gpuIndex;

  /// Every graphics card seen, e.g. "Intel(R) UHD Graphics" and "NVIDIA
  /// GeForce RTX 3050 Laptop GPU", dedicated ones first.
  final List<({String name, bool discrete, int vramBytes})> gpus;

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

  static const probeStep = 'ricerca della scheda video';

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
    var all = <GpuDeviceInfo>[];
    LlamaEngine? probe;
    try {
      // Asking the driver can crash the app on some PCs: guarded, and then
      // skipped (CPU only) from the next start.
      if (await CrashGuard.isOff(probeStep)) throw StateError('spento');
      probe = LlamaEngine(LlamaBackend());
      final engine = probe;
      final devices = await CrashGuard.guard(
        probeStep,
        () => engine.listGpuDevices(probeBackends: const [GpuBackend.vulkan]),
      );
      all = devices;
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
    // Trust Windows for the card's own memory when it knows it.
    int vram(GpuDeviceInfo d) {
      final name = (d.description.isEmpty ? d.name : d.description)
          .toLowerCase();
      try {
        for (final e in GpuLoad.instance.dedicatedMb().entries) {
          final n = e.key.toLowerCase();
          if (e.value > 0 && (n.contains(name) || name.contains(n))) {
            final own = e.value * 1024 * 1024;
            return own < d.memoryTotalBytes ? own : d.memoryTotalBytes;
          }
        }
      } catch (_) {}
      return d.memoryTotalBytes;
    }

    return _cached = PcHardware(
      gpuName: best?.description,
      vramBytes: best == null ? 0 : vram(best),
      discrete: best?.type == GpuDeviceType.discreteGpu,
      ramBytes: ram,
      gpuIndex: best?.mainGpu,
      gpus: [
        for (final d in [
          ...all.where((d) => d.type == GpuDeviceType.discreteGpu),
          ...all.where((d) => d.type != GpuDeviceType.discreteGpu),
        ])
          (
            name: d.description.isEmpty ? d.name : d.description,
            discrete: d.type == GpuDeviceType.discreteGpu,
            vramBytes: vram(d),
          ),
      ],
    );
  }
}
