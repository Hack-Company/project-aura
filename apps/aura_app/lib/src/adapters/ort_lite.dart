/// Minimal ONNX Runtime binding over FFI. It reuses the onnxruntime library
/// that sherpa-onnx already ships with the app, so there is no second copy.
/// Only what Aura's wake word needs: load a model, run float tensors.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

// Indices in the OrtApi function table (stable: the table is append-only).
const _getErrorMessage = 2;
const _createEnv = 3;
const _createSessionFromArray = 8;
const _run = 9;
const _createSessionOptions = 10;
const _setIntraOpNumThreads = 24;
const _createTensorWithDataAsOrtValue = 49;
const _getTensorMutableData = 51;
const _getDimensionsCount = 61;
const _getDimensions = 62;
const _getTensorTypeAndShape = 65;
const _createCpuMemoryInfo = 69;
const _releaseStatus = 93;
const _releaseValue = 96;
const _releaseTensorTypeAndShapeInfo = 99;

/// Oldest API version that has every function above.
const _apiVersion = 11;

typedef _GetApiBaseC = Pointer<Pointer<Void>> Function();
typedef _GetApiC = Pointer<Pointer<Void>> Function(Uint32);
typedef _GetApiDart = Pointer<Pointer<Void>> Function(int);

DynamicLibrary _openRuntime(String? dir) {
  if (Platform.isIOS || Platform.isMacOS) return DynamicLibrary.process();
  if (Platform.isWindows) {
    return DynamicLibrary.open(dir == null ? 'onnxruntime.dll' : '$dir/onnxruntime.dll');
  }
  if (Platform.isLinux && dir == null) {
    final bundled = '${File(Platform.resolvedExecutable).parent.path}/lib/libonnxruntime.so';
    if (File(bundled).existsSync()) return DynamicLibrary.open(bundled);
  }
  return DynamicLibrary.open(dir == null ? 'libonnxruntime.so' : '$dir/libonnxruntime.so');
}

class OrtException implements Exception {
  OrtException(this.message);
  final String message;
  @override
  String toString() => 'OrtException: $message';
}

/// One ONNX Runtime environment; create sessions from it.
class OrtLite {
  OrtLite._(this._api);

  /// [libDir]: folder of the onnxruntime library (tests); null = bundled.
  factory OrtLite.open({String? libDir}) {
    final lib = _openRuntime(libDir);
    final base = lib.lookupFunction<_GetApiBaseC, _GetApiBaseC>('OrtGetApiBase')();
    final getApi = base[0].cast<NativeFunction<_GetApiC>>().asFunction<_GetApiDart>();
    final api = getApi(_apiVersion);
    if (api == nullptr) throw OrtException('ONNX Runtime API $_apiVersion non disponibile');
    final ort = OrtLite._(api);
    ort._init();
    return ort;
  }

  final Pointer<Pointer<Void>> _api;
  late final Pointer<Void> _env;
  late final Pointer<Void> _memInfo;

  Pointer<NativeFunction<T>> _fn<T extends Function>(int i) =>
      _api[i].cast<NativeFunction<T>>();

  void _check(Pointer<Void> status) {
    if (status == nullptr) return;
    final msg = _fn<Pointer<Utf8> Function(Pointer<Void>)>(_getErrorMessage)
        .asFunction<Pointer<Utf8> Function(Pointer<Void>)>()(status)
        .toDartString();
    _fn<Void Function(Pointer<Void>)>(_releaseStatus)
        .asFunction<void Function(Pointer<Void>)>()(status);
    throw OrtException(msg);
  }

  void _init() {
    using((arena) {
      final env = arena<Pointer<Void>>();
      _check(_fn<Pointer<Void> Function(Int32, Pointer<Utf8>, Pointer<Pointer<Void>>)>(_createEnv)
          .asFunction<Pointer<Void> Function(int, Pointer<Utf8>, Pointer<Pointer<Void>>)>()(
              3 /* ORT_LOGGING_LEVEL_ERROR */, 'aura'.toNativeUtf8(allocator: arena), env));
      _env = env.value;
      final info = arena<Pointer<Void>>();
      _check(_fn<Pointer<Void> Function(Int32, Int32, Pointer<Pointer<Void>>)>(_createCpuMemoryInfo)
          .asFunction<Pointer<Void> Function(int, int, Pointer<Pointer<Void>>)>()(
              0 /* OrtDeviceAllocator */, 0 /* OrtMemTypeDefault */, info));
      _memInfo = info.value;
    });
  }

  OrtSession load(Uint8List model, {int threads = 1}) {
    return using((arena) {
      final opts = arena<Pointer<Void>>();
      _check(_fn<Pointer<Void> Function(Pointer<Pointer<Void>>)>(_createSessionOptions)
          .asFunction<Pointer<Void> Function(Pointer<Pointer<Void>>)>()(opts));
      _check(_fn<Pointer<Void> Function(Pointer<Void>, Int32)>(_setIntraOpNumThreads)
          .asFunction<Pointer<Void> Function(Pointer<Void>, int)>()(opts.value, threads));
      final bytes = malloc<Uint8>(model.length)..asTypedList(model.length).setAll(0, model);
      final session = arena<Pointer<Void>>();
      try {
        _check(_fn<
                    Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Size, Pointer<Void>,
                        Pointer<Pointer<Void>>)>(_createSessionFromArray)
            .asFunction<
                Pointer<Void> Function(Pointer<Void>, Pointer<Void>, int, Pointer<Void>,
                    Pointer<Pointer<Void>>)>()(
            _env, bytes.cast(), model.length, opts.value, session));
      } finally {
        malloc.free(bytes);
      }
      return OrtSession._(this, session.value);
    });
  }
}

/// A loaded model with one float input and one float output.
class OrtSession {
  OrtSession._(this._ort, this._session);
  final OrtLite _ort;
  final Pointer<Void> _session;

  /// Runs the model; returns the output values and their shape.
  (Float32List, List<int>) run(String input, Float32List data, List<int> shape, String output) {
    final o = _ort;
    return using((arena) {
      final buf = arena<Float>(data.length)..asTypedList(data.length).setAll(0, data);
      final dims = arena<Int64>(shape.length);
      for (var i = 0; i < shape.length; i++) {
        dims[i] = shape[i];
      }
      final inValue = arena<Pointer<Void>>();
      o._check(o
          ._fn<
              Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Size, Pointer<Int64>, Size,
                  Int32, Pointer<Pointer<Void>>)>(_createTensorWithDataAsOrtValue)
          .asFunction<
              Pointer<Void> Function(Pointer<Void>, Pointer<Void>, int, Pointer<Int64>, int, int,
                  Pointer<Pointer<Void>>)>()(
          o._memInfo, buf.cast(), data.length * 4, dims, shape.length,
          1 /* ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT */, inValue));
      final release = o._fn<Void Function(Pointer<Void>)>(_releaseValue)
          .asFunction<void Function(Pointer<Void>)>();
      final inNames = arena<Pointer<Utf8>>()..value = input.toNativeUtf8(allocator: arena);
      final outNames = arena<Pointer<Utf8>>()..value = output.toNativeUtf8(allocator: arena);
      final outValue = arena<Pointer<Void>>()..value = nullptr;
      try {
        o._check(o
            ._fn<
                Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Utf8>>,
                    Pointer<Pointer<Void>>, Size, Pointer<Pointer<Utf8>>, Size,
                    Pointer<Pointer<Void>>)>(_run)
            .asFunction<
                Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Utf8>>,
                    Pointer<Pointer<Void>>, int, Pointer<Pointer<Utf8>>, int,
                    Pointer<Pointer<Void>>)>()(
            _session, nullptr, inNames, inValue, 1, outNames, 1, outValue));
      } finally {
        release(inValue.value);
      }
      try {
        final info = arena<Pointer<Void>>();
        o._check(o._fn<Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)>(
                _getTensorTypeAndShape)
            .asFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)>()(
            outValue.value, info));
        final count = arena<Size>();
        o._check(o._fn<Pointer<Void> Function(Pointer<Void>, Pointer<Size>)>(_getDimensionsCount)
            .asFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Size>)>()(
            info.value, count));
        final outDims = arena<Int64>(count.value);
        o._check(o._fn<Pointer<Void> Function(Pointer<Void>, Pointer<Int64>, Size)>(_getDimensions)
            .asFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Int64>, int)>()(
            info.value, outDims, count.value));
        o._fn<Void Function(Pointer<Void>)>(_releaseTensorTypeAndShapeInfo)
            .asFunction<void Function(Pointer<Void>)>()(info.value);
        final outShape = [for (var i = 0; i < count.value; i++) outDims[i]];
        final n = outShape.fold<int>(1, (a, b) => a * b);
        final ptr = arena<Pointer<Void>>();
        o._check(o._fn<Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)>(
                _getTensorMutableData)
            .asFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)>()(
            outValue.value, ptr));
        return (Float32List.fromList(ptr.value.cast<Float>().asTypedList(n)), outShape);
      } finally {
        if (outValue.value != nullptr) release(outValue.value);
      }
    });
  }
}
