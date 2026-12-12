import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _QunsNative = Int32 Function(Pointer<Int32>);
typedef _Quns = int Function(Pointer<Int32>);

/// Windows' SHQueryUserNotificationState; 5 (free) elsewhere.
int windowsNotificationState() {
  if (!Platform.isWindows) return 5;
  final shell = DynamicLibrary.open('shell32.dll');
  final query = shell.lookupFunction<_QunsNative, _Quns>(
    'SHQueryUserNotificationState',
  );
  final out = calloc<Int32>();
  try {
    return query(out) == 0 ? out.value : 5;
  } finally {
    calloc.free(out);
  }
}
