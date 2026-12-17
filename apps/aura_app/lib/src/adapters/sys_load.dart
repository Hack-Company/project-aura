import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// A reading of how busy the computer is, from the OS directly (no
/// PowerShell): cheap enough to take every few seconds.
class SysSample {
  const SysSample({
    required this.cpu,
    required this.ramUsedGb,
    required this.ramTotalGb,
    required this.idleSeconds,
    required this.onAc,
    this.battery,
  });

  /// Whole-machine CPU use since the previous sample, 0-100.
  final double cpu;
  final double ramUsedGb;
  final double ramTotalGb;

  /// Seconds since the last keyboard or mouse input.
  final int idleSeconds;

  /// On mains power (desktops, or a laptop plugged in).
  final bool onAc;

  /// Battery charge 0-100 on a laptop; null without a battery.
  final int? battery;

  double get ramPercent => ramTotalGb == 0 ? 0 : ramUsedGb / ramTotalGb * 100;
}

final class _FileTime extends Struct {
  @Uint32()
  external int low;
  @Uint32()
  external int high;
}

final class _MemStatus extends Struct {
  @Uint32()
  external int length;
  @Uint32()
  external int load;
  @Uint64()
  external int totalPhys;
  @Uint64()
  external int availPhys;
  @Uint64()
  external int totalPage;
  @Uint64()
  external int availPage;
  @Uint64()
  external int totalVirtual;
  @Uint64()
  external int availVirtual;
  @Uint64()
  external int availExtended;
}

final class _LastInput extends Struct {
  @Uint32()
  external int size;
  @Uint32()
  external int time;
}

final class _Power extends Struct {
  @Uint8()
  external int acLine;
  @Uint8()
  external int flag;
  @Uint8()
  external int percent;
  @Uint8()
  external int saver;
  @Uint32()
  external int lifeTime;
  @Uint32()
  external int fullLifeTime;
}

typedef _SysTimesN =
    Int32 Function(Pointer<_FileTime>, Pointer<_FileTime>, Pointer<_FileTime>);
typedef _SysTimes =
    int Function(Pointer<_FileTime>, Pointer<_FileTime>, Pointer<_FileTime>);
typedef _MemN = Int32 Function(Pointer<_MemStatus>);
typedef _Mem = int Function(Pointer<_MemStatus>);
typedef _InputN = Int32 Function(Pointer<_LastInput>);
typedef _Input = int Function(Pointer<_LastInput>);
typedef _TickN = Uint32 Function();
typedef _Tick = int Function();
typedef _PowerN = Int32 Function(Pointer<_Power>);
typedef _PowerF = int Function(Pointer<_Power>);
typedef _HwndN = IntPtr Function();
typedef _Hwnd = int Function();
typedef _TextN = Int32 Function(IntPtr, Pointer<Utf16>, Int32);
typedef _Text = int Function(int, Pointer<Utf16>, int);
typedef _ProcTimesN =
    Int32 Function(
      IntPtr,
      Pointer<_FileTime>,
      Pointer<_FileTime>,
      Pointer<_FileTime>,
      Pointer<_FileTime>,
    );
typedef _ProcTimes =
    int Function(
      int,
      Pointer<_FileTime>,
      Pointer<_FileTime>,
      Pointer<_FileTime>,
      Pointer<_FileTime>,
    );
typedef _CurProcN = IntPtr Function();
typedef _CurProc = int Function();
typedef _EnumProcN = Int32 Function(IntPtr, IntPtr);
typedef _EnumWindowsN =
    Int32 Function(Pointer<NativeFunction<_EnumProcN>>, IntPtr);
typedef _EnumWindows = int Function(Pointer<NativeFunction<_EnumProcN>>, int);
typedef _VisibleN = Int32 Function(IntPtr);
typedef _Visible = int Function(int);
typedef _ShowN = Int32 Function(IntPtr, Int32);
typedef _Show = int Function(int, int);
typedef _SeqN = Uint32 Function();
typedef _Seq = int Function();

/// Samples CPU, RAM, user idle time and power. Windows through kernel32
/// and user32; elsewhere a rough reading (tests, Linux) or nothing.
class SysLoad {
  SysLoad._();
  static final SysLoad instance = SysLoad._();

  int? _lastIdle, _lastTotal;
  _SysTimes? _times;
  _Mem? _mem;
  _Input? _input;
  _Tick? _tick;
  _PowerF? _power;
  _Hwnd? _fg;
  _Text? _title;
  _Seq? _clipSeq;
  _ProcTimes? _procTimes;
  _EnumWindows? _enumWindows;
  _Visible? _visible;
  _Show? _show;
  _CurProc? _curProc;
  bool _bound = false;

  void _bind() {
    if (_bound) return;
    _bound = true;
    if (!Platform.isWindows) return;
    try {
      final k = DynamicLibrary.open('kernel32.dll');
      final u = DynamicLibrary.open('user32.dll');
      _times = k.lookupFunction<_SysTimesN, _SysTimes>('GetSystemTimes');
      _mem = k.lookupFunction<_MemN, _Mem>('GlobalMemoryStatusEx');
      _tick = k.lookupFunction<_TickN, _Tick>('GetTickCount');
      _power = k.lookupFunction<_PowerN, _PowerF>('GetSystemPowerStatus');
      _input = u.lookupFunction<_InputN, _Input>('GetLastInputInfo');
      _fg = u.lookupFunction<_HwndN, _Hwnd>('GetForegroundWindow');
      _title = u.lookupFunction<_TextN, _Text>('GetWindowTextW');
      _clipSeq = u.lookupFunction<_SeqN, _Seq>('GetClipboardSequenceNumber');
      _procTimes = k.lookupFunction<_ProcTimesN, _ProcTimes>('GetProcessTimes');
      _curProc = k.lookupFunction<_CurProcN, _CurProc>('GetCurrentProcess');
      _enumWindows = u.lookupFunction<_EnumWindowsN, _EnumWindows>(
        'EnumWindows',
      );
      _visible = u.lookupFunction<_VisibleN, _Visible>('IsWindowVisible');
      _show = u.lookupFunction<_ShowN, _Show>('ShowWindow');
    } catch (_) {
      _times = null;
    }
  }

  /// Title of the window in front ("budget.xlsx - Excel"), or ''.
  String foregroundTitle() {
    _bind();
    final fg = _fg, title = _title;
    if (fg == null || title == null) return '';
    final h = fg();
    if (h == 0) return '';
    return using((arena) {
      final buf = arena<Uint16>(512).cast<Utf16>();
      final n = title(h, buf, 512);
      return n <= 0 ? '' : buf.toDartString(length: n);
    });
  }

  /// Minimizes the window in front (focus sessions); false if it could
  /// not.
  bool minimizeForeground() {
    _bind();
    final fg = _fg, show = _show;
    if (fg == null || show == null) return false;
    final h = fg();
    if (h == 0) return false;
    const swMinimize = 6;
    show(h, swMinimize);
    return true;
  }

  /// CPU time this app has used so far (all its threads), in seconds;
  /// null where unknown (then read /proc on Linux and Android).
  double? processCpuSeconds() {
    _bind();
    final times = _procTimes, cur = _curProc;
    if (times == null || cur == null) return null;
    return using((arena) {
      final c = arena<_FileTime>(), e = arena<_FileTime>();
      final k = arena<_FileTime>(), u = arena<_FileTime>();
      if (times(cur(), c, e, k, u) == 0) return null;
      int v(_FileTime f) => (f.high << 32) | f.low;
      return (v(k.ref) + v(u.ref)) / 1e7; // 100 ns units
    });
  }

  /// Titles of the visible top-level windows ("Telegram (3)", ...).
  List<String> windowTitles() {
    _bind();
    final enumW = _enumWindows, visible = _visible, title = _title;
    if (enumW == null || visible == null || title == null) return const [];
    final out = <String>[];
    final buf = calloc<Uint16>(512);
    int each(int hwnd, int _) {
      if (visible(hwnd) == 0) return 1;
      final n = title(hwnd, buf.cast(), 512);
      if (n > 0) out.add(buf.cast<Utf16>().toDartString(length: n));
      return 1;
    }

    final cb = NativeCallable<_EnumProcN>.isolateLocal(
      each,
      exceptionalReturn: 0,
    );
    try {
      enumW(cb.nativeFunction, 0);
    } finally {
      cb.close();
      calloc.free(buf);
    }
    return out;
  }

  /// Changes each time something is copied; 0 where unknown.
  int clipboardSeq() {
    _bind();
    return _clipSeq?.call() ?? 0;
  }

  SysSample sample() {
    _bind();
    final times = _times;
    if (times == null) return _fallback();
    return using((arena) {
      final idle = arena<_FileTime>(), kern = arena<_FileTime>();
      final user = arena<_FileTime>();
      var cpu = 0.0;
      if (times(idle, kern, user) != 0) {
        int v(_FileTime f) => (f.high << 32) | f.low;
        final i = v(idle.ref), total = v(kern.ref) + v(user.ref);
        final li = _lastIdle, lt = _lastTotal;
        if (li != null && lt != null && total > lt) {
          cpu = (1 - (i - li) / (total - lt)) * 100;
        }
        _lastIdle = i;
        _lastTotal = total;
      }
      final m = arena<_MemStatus>()..ref.length = sizeOf<_MemStatus>();
      var used = 0.0, totalGb = 0.0;
      if (_mem!(m) != 0) {
        totalGb = m.ref.totalPhys / _gb;
        used = (m.ref.totalPhys - m.ref.availPhys) / _gb;
      }
      final li = arena<_LastInput>()..ref.size = sizeOf<_LastInput>();
      var idleS = 0;
      if (_input!(li) != 0) {
        idleS = (((_tick!() - li.ref.time) & 0xFFFFFFFF) ~/ 1000);
      }
      final p = arena<_Power>();
      final onAc = _power!(p) == 0 || p.ref.acLine != 0;
      // 128 = no battery, 255 = unknown; percent 255 = unknown.
      final hasBattery =
          _power!(p) != 0 && p.ref.flag & 128 == 0 && p.ref.percent <= 100;
      return SysSample(
        cpu: cpu.clamp(0, 100).toDouble(),
        ramUsedGb: used,
        ramTotalGb: totalGb,
        idleSeconds: idleS,
        onAc: onAc,
        battery: hasBattery ? p.ref.percent : null,
      );
    });
  }

  // Linux (CI, tests): /proc/stat and /proc/meminfo; no idle reading.
  SysSample _fallback() {
    var cpu = 0.0, used = 0.0, total = 0.0;
    try {
      final f = File(
        '/proc/stat',
      ).readAsLinesSync().first.split(RegExp(r'\s+'));
      final n = [for (final x in f.skip(1)) int.tryParse(x) ?? 0];
      final idle = n[3] + (n.length > 4 ? n[4] : 0);
      final all = n.fold<int>(0, (a, b) => a + b);
      final li = _lastIdle, lt = _lastTotal;
      if (li != null && lt != null && all > lt) {
        cpu = (1 - (idle - li) / (all - lt)) * 100;
      }
      _lastIdle = idle;
      _lastTotal = all;
      final m = {
        for (final l in File('/proc/meminfo').readAsLinesSync())
          l.split(':').first:
              int.tryParse(RegExp(r'\d+').firstMatch(l)?.group(0) ?? '') ?? 0,
      };
      total = (m['MemTotal'] ?? 0) / 1048576;
      used = total - (m['MemAvailable'] ?? 0) / 1048576;
    } catch (_) {}
    return SysSample(
      cpu: cpu.clamp(0, 100).toDouble(),
      ramUsedGb: used,
      ramTotalGb: total,
      idleSeconds: 0,
      onAc: true,
    );
  }

  static const _gb = 1024 * 1024 * 1024;
}
