import 'dart:convert';
import 'dart:typed_data';

/// Several files as one, for browsers, which download one thing at a time.
///
/// Nothing is compressed: photos and films already are. So the whole size is
/// known before the first byte, and the browser can show how far it is.
class ZipLayout {
  ZipLayout(List<(String name, int size, DateTime at)> files) {
    var at = 0;
    for (final (name, size, time) in files) {
      final part = ZipPart._(utf8.encode(name), size, time, at);
      parts.add(part);
      at += part._headLength + size + part._tailLength;
    }
    _directoryAt = at;
    for (final p in parts) {
      at += p._entryLength;
    }
    _directoryLength = at - _directoryAt;
    length = at + (_isLarge ? 76 : 0) + 22;
  }

  final List<ZipPart> parts = [];
  late final int _directoryAt;
  late final int _directoryLength;

  /// Bytes in all.
  late final int length;

  bool get _isLarge => _directoryAt >= _max32 || parts.length >= 0xFFFF;

  /// The list at the end. Every [ZipPart.sum] has to be known by now.
  Uint8List end() {
    final b = _Bytes();
    for (final p in parts) {
      p._entry(b);
    }
    if (_isLarge) {
      b
        ..u32(0x06064B50)
        ..u64(44)
        ..u16(45)
        ..u16(45)
        ..u32(0)
        ..u32(0)
        ..u64(parts.length)
        ..u64(parts.length)
        ..u64(_directoryLength)
        ..u64(_directoryAt)
        ..u32(0x07064B50)
        ..u32(0)
        ..u64(_directoryAt + _directoryLength)
        ..u32(1);
    }
    b
      ..u32(0x06054B50)
      ..u16(0)
      ..u16(0)
      ..u16(_isLarge ? 0xFFFF : parts.length)
      ..u16(_isLarge ? 0xFFFF : parts.length)
      ..u32(_isLarge ? _max32 : _directoryLength)
      ..u32(_isLarge ? _max32 : _directoryAt)
      ..u16(0);
    return b.take();
  }
}

const _max32 = 0xFFFFFFFF;

class ZipPart {
  ZipPart._(this._name, this.size, DateTime t, this._at)
    : _date = t.year < 1980
          ? 0x21
          : (t.year - 1980) << 9 | t.month << 5 | t.day,
      _time = t.year < 1980 ? 0 : t.hour << 11 | t.minute << 5 | t.second ~/ 2;

  final List<int> _name;
  final int size;
  final int _at;
  final int _date;
  final int _time;

  /// Over everything in the file, given to [tail] and to the list at the end.
  final Crc32 sum = Crc32();

  bool get _isLarge => size >= _max32;
  int get _headLength => 30 + _name.length + (_isLarge ? 20 : 0);
  int get _tailLength => _isLarge ? 24 : 16;
  int get _entryLength =>
      46 + _name.length + (_isLarge || _at >= _max32 ? 28 : 0);

  // Names are UTF-8, and the checksum follows the file.
  static const _flags = 0x0808;

  /// Before the file. The size is in it, so that nothing has to be guessed.
  Uint8List head() {
    final b = _Bytes()
      ..u32(0x04034B50)
      ..u16(_isLarge ? 45 : 20)
      ..u16(_flags)
      ..u16(0)
      ..u16(_time)
      ..u16(_date)
      ..u32(0)
      ..u32(_isLarge ? _max32 : size)
      ..u32(_isLarge ? _max32 : size)
      ..u16(_name.length)
      ..u16(_isLarge ? 20 : 0)
      ..all(_name);
    if (_isLarge) {
      b
        ..u16(1)
        ..u16(16)
        ..u64(size)
        ..u64(size);
    }
    return b.take();
  }

  /// After the file.
  Uint8List tail() {
    final b = _Bytes()
      ..u32(0x08074B50)
      ..u32(sum.value);
    _isLarge
        ? (b
            ..u64(size)
            ..u64(size))
        : (b
            ..u32(size)
            ..u32(size));
    return b.take();
  }

  void _entry(_Bytes b) {
    final large = _isLarge || _at >= _max32;
    b
      ..u32(0x02014B50)
      ..u16(large ? 45 : 20)
      ..u16(large ? 45 : 20)
      ..u16(_flags)
      ..u16(0)
      ..u16(_time)
      ..u16(_date)
      ..u32(sum.value)
      ..u32(large ? _max32 : size)
      ..u32(large ? _max32 : size)
      ..u16(_name.length)
      ..u16(large ? 28 : 0)
      ..u16(0)
      ..u16(0)
      ..u16(0)
      ..u32(0)
      ..u32(large ? _max32 : _at)
      ..all(_name);
    if (large) {
      b
        ..u16(1)
        ..u16(24)
        ..u64(size)
        ..u64(size)
        ..u64(_at);
    }
  }
}

class _Bytes {
  final _b = BytesBuilder();
  void u16(int v) => _b.add([v & 255, v >> 8 & 255]);
  void u32(int v) {
    u16(v & 0xFFFF);
    u16(v >> 16 & 0xFFFF);
  }

  void u64(int v) {
    u32(v & 0xFFFFFFFF);
    u32(v >> 32 & 0xFFFFFFFF);
  }

  void all(List<int> v) => _b.add(v);
  Uint8List take() => _b.takeBytes();
}

/// The checksum every zip has. Eight bytes at a time, because it runs over
/// everything that is sent.
class Crc32 {
  int _c = 0xFFFFFFFF;
  int get value => _c ^ 0xFFFFFFFF;

  static final List<Uint32List> _tables = () {
    final t = [for (var i = 0; i < 8; i++) Uint32List(256)];
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      t[0][n] = c;
    }
    for (var n = 0; n < 256; n++) {
      for (var i = 1; i < 8; i++) {
        final before = t[i - 1][n];
        t[i][n] = t[0][before & 255] ^ (before >> 8);
      }
    }
    return t;
  }();

  void add(Uint8List data) {
    final [a, b, c, d, e, f, g, h] = _tables;
    var v = _c, i = 0;
    for (final end = data.length - 7; i < end; i += 8) {
      final low =
          v ^
          (data[i] | data[i + 1] << 8 | data[i + 2] << 16 | data[i + 3] << 24);
      v =
          h[low & 255] ^
          g[low >> 8 & 255] ^
          f[low >> 16 & 255] ^
          e[low >> 24 & 255] ^
          d[data[i + 4]] ^
          c[data[i + 5]] ^
          b[data[i + 6]] ^
          a[data[i + 7]];
    }
    for (; i < data.length; i++) {
      v = a[(v ^ data[i]) & 255] ^ (v >> 8);
    }
    _c = v;
  }
}
