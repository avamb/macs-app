import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

// Android CLOCK_BOOTTIME includes time spent in suspend. Both fields of
// struct timespec are native longs on Android (including 32-bit ABIs).
Duration Function()? bootClock() {
  if (!Platform.isAndroid) return null;
  try {
    final read = DynamicLibrary.open('libc.so').lookupFunction<
        Int32 Function(Int32, Pointer<Long>),
        int Function(int, Pointer<Long>)>('clock_gettime');
    final fallback = Stopwatch()..start();
    var offset = Duration.zero;
    Duration sample() {
      final ts = calloc<Long>(2);
      try {
        if (read(7, ts) == 0) {
          final t = Duration(seconds: ts[0], microseconds: ts[1] ~/ 1000);
          offset = t - fallback.elapsed;
          return t;
        }
        return offset + fallback.elapsed;
      } finally {
        calloc.free(ts);
      }
    }

    sample();
    return sample;
  } catch (_) {
    return null;
  }
}
