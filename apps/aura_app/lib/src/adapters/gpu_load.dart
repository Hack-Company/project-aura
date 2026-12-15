/// Load of each graphics card on Windows, as Task Manager shows it: names
/// from DXGI, use from the "GPU Engine" performance counters, temperature
/// of NVIDIA cards from nvidia-smi. Cheap enough to read every few seconds;
/// anything that fails just means no reading.
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

class GpuReading {
  const GpuReading({
    required this.name,
    required this.load,
    this.tempC,
    this.dedicated = false,
  });

  final String name;

  /// 0-100, the busiest kind of engine (3D, copy, video...).
  final double load;
  final int? tempC;

  /// A dedicated card (its own video memory), not the integrated one.
  final bool dedicated;

  /// "NVIDIA GeForce RTX 3050 Laptop GPU" -> "RTX 3050 Laptop".
  String get shortName => name
      .replaceAll(RegExp(r'\(R\)|\(TM\)|NVIDIA|GeForce|AMD|Radeon\(TM\)'), '')
      .replaceAll(RegExp(r'\bGPU\b'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

typedef _CreateFactoryN = Int32 Function(Pointer<Uint8>, Pointer<Pointer>);
typedef _CreateFactory = int Function(Pointer<Uint8>, Pointer<Pointer>);
typedef _EnumN = Int32 Function(Pointer, Uint32, Pointer<Pointer>);
typedef _Enum = int Function(Pointer, int, Pointer<Pointer>);
typedef _DescN = Int32 Function(Pointer, Pointer<Uint8>);
typedef _Desc = int Function(Pointer, Pointer<Uint8>);
typedef _ReleaseN = Uint32 Function(Pointer);
typedef _Release = int Function(Pointer);

typedef _OpenQueryN = Int32 Function(Pointer, IntPtr, Pointer<IntPtr>);
typedef _OpenQuery = int Function(Pointer, int, Pointer<IntPtr>);
typedef _AddCounterN =
    Int32 Function(IntPtr, Pointer<Utf16>, IntPtr, Pointer<IntPtr>);
typedef _AddCounter = int Function(int, Pointer<Utf16>, int, Pointer<IntPtr>);
typedef _CollectN = Int32 Function(IntPtr);
typedef _Collect = int Function(int);
typedef _ArrayN =
    Int32 Function(
      IntPtr,
      Uint32,
      Pointer<Uint32>,
      Pointer<Uint32>,
      Pointer<Uint8>,
    );
typedef _Array =
    int Function(int, int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint8>);

class GpuLoad {
  GpuLoad._();
  static final GpuLoad instance = GpuLoad._();

  bool _bound = false;
  bool _failed = false;

  /// LUID ("high_low" in hex, as the counters name it) -> name, dedicated.
  final _adapters = <String, (String, bool)>{};
  final _dedicated = <String, int>{};

  /// Each card's own video memory in MB, as Windows reports it. Vulkan
  /// adds the shared system memory on some laptops, which made a 4 GB
  /// card look like 12 GB.
  Map<String, int> dedicatedMb() {
    _bind();
    return Map.unmodifiable(_dedicated);
  }

  _Collect? _collect;
  _Array? _array;
  int _counter = 0;

  String? _smi;
  DateTime _tempAt = DateTime(2000);
  final _temps = <String, int>{};

  void _bind() {
    if (_bound) return;
    _bound = true;
    if (!Platform.isWindows) {
      _failed = true;
      return;
    }
    try {
      _readAdapters();
      final pdh = DynamicLibrary.open('pdh.dll');
      final open = pdh.lookupFunction<_OpenQueryN, _OpenQuery>('PdhOpenQueryW');
      final add = pdh.lookupFunction<_AddCounterN, _AddCounter>(
        'PdhAddEnglishCounterW',
      );
      _collect = pdh.lookupFunction<_CollectN, _Collect>('PdhCollectQueryData');
      _array = pdh.lookupFunction<_ArrayN, _Array>(
        'PdhGetFormattedCounterArrayW',
      );
      using((a) {
        final q = a<IntPtr>(), c = a<IntPtr>();
        if (open(nullptr, 0, q) != 0) throw StateError('pdh');
        final path = r'\GPU Engine(*)\Utilization Percentage'.toNativeUtf16(
          allocator: a,
        );
        if (add(q.value, path, 0, c) != 0) throw StateError('counter');
        _query = q.value;
        _counter = c.value;
      });
      _collect!(_query);
      const smi = r'C:\Windows\System32\nvidia-smi.exe';
      if (File(smi).existsSync()) _smi = smi;
    } catch (_) {
      _failed = true;
    }
  }

  int _query = 0;

  /// Calls slot [index] of a COM object's table.
  static Pointer<NativeFunction<T>> _slot<T extends Function>(
    Pointer obj,
    int index,
  ) => (obj.cast<Pointer<Pointer>>().value + index).value.cast();

  void _readAdapters() {
    final dxgi = DynamicLibrary.open('dxgi.dll');
    final create = dxgi.lookupFunction<_CreateFactoryN, _CreateFactory>(
      'CreateDXGIFactory1',
    );
    using((a) {
      // IID_IDXGIFactory1 {770aae78-f26f-4dba-a829-253c83d1b387}
      final iid = a<Uint8>(16);
      const bytes = [
        0x78, 0xae, 0x0a, 0x77, 0x6f, 0xf2, 0xba, 0x4d, //
        0xa8, 0x29, 0x25, 0x3c, 0x83, 0xd1, 0xb3, 0x87,
      ];
      for (var i = 0; i < 16; i++) {
        iid[i] = bytes[i];
      }
      final factory = a<Pointer>();
      if (create(iid, factory) != 0) return;
      final f = factory.value;
      final enumAdapters = _slot<_EnumN>(f, 12).asFunction<_Enum>();
      for (var i = 0; i < 8; i++) {
        final adapter = a<Pointer>();
        if (enumAdapters(f, i, adapter) != 0) break;
        final ad = adapter.value;
        final desc = a<Uint8>(320);
        if (_slot<_DescN>(ad, 10).asFunction<_Desc>()(ad, desc) == 0) {
          final name = desc.cast<Utf16>().toDartString();
          final view = desc.cast<Uint8>();
          int u32(int o) =>
              view[o] |
              view[o + 1] << 8 |
              view[o + 2] << 16 |
              view[o + 3] << 24;
          final dedicatedMb = (u32(272) | u32(276) << 32) ~/ (1024 * 1024);
          final low = u32(296), high = u32(300);
          final flags = u32(304);
          const software = 2; // DXGI_ADAPTER_FLAG_SOFTWARE
          if (flags & software == 0) {
            final luid =
                '${high.toRadixString(16).padLeft(8, '0')}_'
                '${low.toRadixString(16).padLeft(8, '0')}';
            _adapters[luid] = (name.trim(), dedicatedMb >= 1024);
            _dedicated[name.trim()] = dedicatedMb;
          }
        }
        _slot<_ReleaseN>(ad, 2).asFunction<_Release>()(ad);
      }
      _slot<_ReleaseN>(f, 2).asFunction<_Release>()(f);
    });
  }

  /// One reading per card, dedicated first; empty where unknown.
  List<GpuReading> sample() {
    _bind();
    if (_failed || _adapters.isEmpty) return const [];
    final perLuid = <String, Map<String, double>>{};
    try {
      _collect!(_query);
      using((a) {
        final size = a<Uint32>(), count = a<Uint32>();
        const fmtDouble = 0x00000200;
        _array!(_counter, fmtDouble, size, count, nullptr);
        if (size.value == 0) return;
        final buf = a<Uint8>(size.value);
        if (_array!(_counter, fmtDouble, size, count, buf) != 0) return;
        // PDH_FMT_COUNTERVALUE_ITEM_W: name pointer, status, pad, double.
        for (var i = 0; i < count.value; i++) {
          final item = buf + i * 24;
          final name = item.cast<Pointer<Utf16>>().value.toDartString();
          final value = (item + 16).cast<Double>().value;
          final m = RegExp(
            r'luid_0x([0-9a-fA-F]+)_0x([0-9a-fA-F]+).*engtype_(\w+)',
          ).firstMatch(name);
          if (m == null) continue;
          final luid =
              '${m.group(1)!.toLowerCase().padLeft(8, '0')}_'
              '${m.group(2)!.toLowerCase().padLeft(8, '0')}';
          final engines = perLuid.putIfAbsent(luid, () => {});
          engines[m.group(3)!] = (engines[m.group(3)!] ?? 0) + value;
        }
      });
    } catch (_) {
      return const [];
    }
    _readTemps();
    final out = [
      for (final MapEntry(key: luid, value: (name, dedicated))
          in _adapters.entries)
        GpuReading(
          name: name,
          dedicated: dedicated,
          load:
              (perLuid[luid]?.values.fold<double>(0, (a, b) => a > b ? a : b) ??
                      0)
                  .clamp(0, 100)
                  .toDouble(),
          tempC: _tempFor(name),
        ),
    ]..sort((a, b) => (b.dedicated ? 1 : 0) - (a.dedicated ? 1 : 0));
    return out;
  }

  int? _tempFor(String name) {
    for (final e in _temps.entries) {
      if (name.contains(e.key) || e.key.contains(name)) return e.value;
    }
    return null;
  }

  /// nvidia-smi at most every 10 s, in the background.
  void _readTemps() {
    final smi = _smi;
    if (smi == null) return;
    final now = DateTime.now();
    if (now.difference(_tempAt) < const Duration(seconds: 10)) return;
    _tempAt = now;
    Process.run(smi, [
          '--query-gpu=name,temperature.gpu',
          '--format=csv,noheader,nounits',
        ])
        .then((r) {
          for (final line in '${r.stdout}'.split('\n')) {
            final parts = line.split(',');
            if (parts.length < 2) continue;
            final t = int.tryParse(parts.last.trim());
            if (t != null) _temps[parts.first.trim()] = t;
          }
        })
        .catchError((_) {});
  }
}
