import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'model.dart';
import 'posix.dart';

/// What was picked, with folders opened up into the files inside them.
class Sources {
  Sources._(this.entries, this.items, this.missing);

  final List<FileEntry> entries;
  final List<SourceItem> items;

  /// Picked by name, but not there.
  final Map<int, Problem> missing;

  static Future<Sources> read(List<SourceItem> wanted) async {
    final entries = <FileEntry>[];
    final items = <SourceItem>[];
    final missing = <int, Problem>{};
    Future<void> add(String path, String name, {bool picked = false}) async {
      final s = await FileStat.stat(path);
      if (s.type != FileSystemEntityType.file) {
        if (!picked) return;
        // Someone chose this one, so say that it did not go.
        missing[entries.length] = Problem.sourceMissing;
        entries.add(FileEntry(name, 0, 0));
        items.add(SourceItem(location: path, name: name, size: 0));
        return;
      }
      final modified = s.modified.millisecondsSinceEpoch;
      entries.add(FileEntry(name, s.size, modified));
      items.add(
        SourceItem(
          location: path,
          name: name,
          size: s.size,
          modified: modified,
        ),
      );
    }

    for (final item in wanted) {
      if (item.isUri) {
        final known = item.size >= 0;
        if (!known) missing[entries.length] = Problem.sourceMissing;
        entries.add(FileEntry(item.name, known ? item.size : 0, item.modified));
        items.add(item);
      } else if (FileSystemEntity.isDirectorySync(item.location)) {
        final root = Directory(item.location);
        try {
          await for (final f
              in root
                  .list(recursive: true, followLinks: false)
                  .handleError(
                    (Object _) {}, // A folder we may not open: skip it.
                    test: (e) => e is FileSystemException,
                  )) {
            if (f is! File) continue;
            final inside = f.path
                .substring(root.path.length)
                .replaceAll(Platform.pathSeparator, '/');
            await add(
              f.path,
              '${item.name}${inside.startsWith('/') ? '' : '/'}$inside',
            );
          }
        } on FileSystemException {
          // The folder went away; what was found still goes.
        }
      } else {
        await add(item.location, item.name, picked: true);
      }
    }
    return Sources._(entries, items, missing);
  }
}

/// Reads one source from any place, whatever kind it is.
abstract class SourceReader {
  /// Fills as much of [into] as the file has left. 0 is its end.
  Future<int> read(Uint8List into, int at);

  /// Safe while a [read] is under way. Any later one fails.
  Future<void> close();

  /// Null when it cannot be opened. [openUri] is how Android gives us a file.
  static Future<SourceReader?> open(
    SourceItem item,
    void Function(String uri, void Function(int? fd, Problem? why) then)
    openUri,
  ) async {
    if (item.isUri) {
      final got = Completer<int?>();
      openUri(item.location, (fd, _) => got.complete(fd));
      final fd = await got.future;
      return fd == null ? null : _FdReader(fd);
    }
    try {
      return _FileReader(await File(item.location).open());
    } on FileSystemException {
      return null;
    }
  }
}

class _FileReader implements SourceReader {
  _FileReader(this._file);
  final RandomAccessFile _file;
  int _at = 0;
  bool _closed = false;
  Future<int> _reading = Future.value(0);

  @override
  Future<int> read(Uint8List into, int at) {
    if (_closed) throw const FileSystemException('closed');
    return _reading = _read(into, at);
  }

  Future<int> _read(Uint8List into, int at) async {
    if (at != _at) await _file.setPosition(at);
    final n = await _file.readInto(into);
    _at = at + n;
    return n;
  }

  @override
  Future<void> close() async {
    _closed = true;
    try {
      await _reading;
    } on FileSystemException {
      // Whoever asked for it has been told.
    }
    await _file.close();
  }
}

class _FdReader implements SourceReader {
  _FdReader(this._fd);
  int _fd;
  Pointer<Uint8> _buffer = nullptr;
  int _size = 0;

  @override
  Future<int> read(Uint8List into, int at) async {
    // The number of a closed file is soon given to another one.
    if (_fd < 0) throw const FileSystemException('closed');
    if (_size < into.length) {
      if (_size > 0) malloc.free(_buffer);
      _buffer = malloc(into.length);
      _size = into.length;
    }
    final n = readAt(_fd, _buffer, into.length, at);
    if (n < 0) throw const FileSystemException('read');
    into.setRange(0, n, _buffer.asTypedList(n));
    return n;
  }

  @override
  Future<void> close() async {
    if (_fd < 0) return;
    if (_size > 0) malloc.free(_buffer);
    _size = 0;
    closeFd(_fd);
    _fd = -1;
  }
}
