import 'dart:math';
import 'dart:typed_data';

import 'model.dart';

/// Every block of a transfer, numbered from 0 across all of its files, and
/// which of them are held.
///
/// Costs one bit per MiB, so a 1 TB transfer needs 128 KB.
class Blocks {
  Blocks(List<FileEntry> files)
    : _starts = Uint32List(files.length + 1),
      _left = Uint32List(files.length),
      _sizes = Int64List(files.length) {
    var n = 0;
    for (var i = 0; i < files.length; i++) {
      _starts[i] = n;
      _left[i] = files[i].blocks;
      _sizes[i] = files[i].size;
      n += files[i].blocks;
    }
    _starts[files.length] = n;
    _held = Uint8List((n + 7) >> 3);
    _offsets = Int64List(files.length);
    var bytes = 0;
    for (var i = 0; i < files.length; i++) {
      _offsets[i] = bytes;
      bytes += files[i].size;
    }
    _cellSize = bytes / pictureCells;
  }

  final Uint32List _starts;
  final Uint32List _left;
  final Int64List _sizes;
  late final Uint8List _held;

  // Where each file starts, in bytes, and how much of each cell is held.
  late final Int64List _offsets;
  late final double _cellSize;
  final Float64List _cells = Float64List(pictureCells);

  int get length => _starts.last;
  int get fileCount => _left.length;
  int heldBytes = 0;

  int number(int file, int block) => _starts[file] + block;

  int fileOf(int number) {
    var low = 0, high = _left.length;
    while (high - low > 1) {
      final mid = (low + high) >> 1;
      _starts[mid] <= number ? low = mid : high = mid;
    }
    return low;
  }

  int blockIn(int file, int number) => number - _starts[file];

  int sizeOf(int file, int block) {
    final rest = _sizes[file] - block * blockSize;
    return rest < blockSize ? rest : blockSize;
  }

  int count(int file) => _starts[file + 1] - _starts[file];

  bool has(int number) => _held[number >> 3] & (1 << (number & 7)) != 0;

  /// How many blocks of [file] are still missing.
  int missing(int file) => _left[file];

  bool isWhole(int file) => _left[file] == 0;

  int heldIn(int file) {
    if (_left[file] == 0) return _sizes[file];
    if (_left[file] == count(file)) return 0;
    var bytes = (count(file) - _left[file]) * blockSize;
    final last = count(file) - 1;
    if (has(_starts[file] + last)) bytes -= blockSize - sizeOf(file, last);
    return bytes;
  }

  /// False when it was already held.
  bool add(int file, int block) {
    final n = number(file, block);
    if (has(n)) return false;
    _held[n >> 3] |= 1 << (n & 7);
    _left[file]--;
    heldBytes += sizeOf(file, block);
    _paint(file, block, 1);
    return true;
  }

  void remove(int file, int block) {
    final n = number(file, block);
    if (!has(n)) return;
    _held[n >> 3] &= ~(1 << (n & 7));
    _left[file]++;
    heldBytes -= sizeOf(file, block);
    _paint(file, block, -1);
  }

  void _paint(int file, int block, int sign) {
    final from = (_offsets[file] + block * blockSize).toDouble();
    final to = from + sizeOf(file, block);
    for (
      var cell = (from / _cellSize).floor().clamp(0, pictureCells - 1);
      cell < pictureCells && cell * _cellSize < to;
      cell++
    ) {
      final start = max(from, cell * _cellSize);
      final end = min(to, (cell + 1) * _cellSize);
      if (end > start) _cells[cell] += sign * (end - start);
    }
  }

  /// What has arrived and where, whatever the size: [pictureCells] equal
  /// slices of all the bytes, each 0 (nothing) to 255 (all of it).
  Uint8List picture() {
    final out = Uint8List(pictureCells);
    if (heldBytes == 0) return out;
    for (var i = 0; i < pictureCells; i++) {
      final share = _cells[i] / _cellSize;
      // Never says "all of it" early, or "nothing" when there is something.
      out[i] = share > 0.99999
          ? 255
          : share < 0.00001
          ? 0
          : (share * 255).floor().clamp(1, 254);
    }
    return out;
  }

  void removeFile(int file) {
    for (var b = 0; b < count(file); b++) {
      remove(file, b);
    }
  }

  /// `[file, first, count]` for everything held.
  List<List<int>> toRuns() {
    final runs = Runs();
    for (var f = 0; f < fileCount; f++) {
      if (_left[f] == count(f)) continue;
      for (var b = 0; b < count(f); b++) {
        if (has(_starts[f] + b)) runs.add(f, b);
      }
    }
    return runs.take();
  }

  /// Checks runs that came from another device. Throws [FormatException].
  Iterable<(int, int)> parseRuns(Object? runs) sync* {
    if (runs is! List) throw const FormatException('runs');
    for (final r in runs) {
      if (r case [final int f, final int first, final int n]
          when f >= 0 &&
              f < fileCount &&
              first >= 0 &&
              n > 0 &&
              first + n <= count(f)) {
        for (var b = first; b < first + n; b++) {
          yield (f, b);
        }
      } else {
        throw const FormatException('run');
      }
    }
  }
}

/// Joins neighbouring blocks into `[file, first, count]`.
class Runs {
  List<List<int>> _runs = [];

  bool get isEmpty => _runs.isEmpty;

  void add(int file, int block) {
    if (_runs.isNotEmpty) {
      final last = _runs.last;
      if (last[0] == file && last[1] + last[2] == block) {
        last[2]++;
        return;
      }
    }
    _runs.add([file, block, 1]);
  }

  List<List<int>> take() {
    final r = _runs;
    _runs = [];
    return r;
  }
}
