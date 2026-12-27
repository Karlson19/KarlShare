import 'dart:ffi';
import 'dart:io';

/// Reading from a file descriptor that Android gave us for a `content://` URI.
/// Several workers read one descriptor at once, so the position is passed with
/// every read instead of being shared.
final DynamicLibrary _libc = Platform.isAndroid
    ? DynamicLibrary.open('libc.so')
    : DynamicLibrary.process();

final int Function(int, Pointer<Uint8>, int, int) _pread = _libc
    .lookupFunction<
      IntPtr Function(Int32, Pointer<Uint8>, Size, Int64),
      int Function(int, Pointer<Uint8>, int, int)
    >(Platform.isAndroid ? 'pread64' : 'pread');

final int Function(int) _close = _libc
    .lookupFunction<Int32 Function(Int32), int Function(int)>('close');

/// Reads up to [length] bytes. Fewer means the file ended; -1 is an error.
int readAt(int fd, Pointer<Uint8> into, int length, int offset) {
  var done = 0;
  while (done < length) {
    final n = _pread(fd, into + done, length - done, offset + done);
    if (n < 0) return -1;
    if (n == 0) break;
    done += n;
  }
  return done;
}

void closeFd(int fd) => _close(fd);
