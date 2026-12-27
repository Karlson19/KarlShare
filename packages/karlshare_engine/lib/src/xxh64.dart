import 'dart:typed_data';

const int _p1 = 0x9E3779B185EBCA87;
const int _p2 = 0xC2B2AE3D27D4EB4F;
const int _p3 = 0x165667B19E3779F9;
const int _p4 = 0x85EBCA77C2B2AE63;
const int _p5 = 0x27D4EB2F165667C5;

@pragma('vm:prefer-inline')
int _rotl(int x, int r) => (x << r) | (x >>> (64 - r));

@pragma('vm:prefer-inline')
int _round(int acc, int lane) => _rotl(acc + lane * _p2, 31) * _p1;

@pragma('vm:prefer-inline')
int _merge(int h, int acc) => (h ^ _round(0, acc)) * _p1 + _p4;

/// Standard xxHash64 with seed 0. Checks a block from one disk to the other;
/// it is not a defence against attackers, the encryption is.
///
/// Fastest when [data] starts on an 8-byte boundary, which block buffers do.
int xxh64(Uint8List data) {
  if (data.offsetInBytes & 7 != 0) data = Uint8List.fromList(data);
  final length = data.length;
  final words = data.buffer.asUint64List(data.offsetInBytes, length >> 3);
  var i = 0;
  int h;
  if (length >= 32) {
    var a = _p1 + _p2, b = _p2, c = 0, d = -_p1;
    final end = words.length & ~3;
    for (; i < end; i += 4) {
      a = _round(a, words[i]);
      b = _round(b, words[i + 1]);
      c = _round(c, words[i + 2]);
      d = _round(d, words[i + 3]);
    }
    h = _rotl(a, 1) + _rotl(b, 7) + _rotl(c, 12) + _rotl(d, 18);
    h = _merge(_merge(_merge(_merge(h, a), b), c), d);
  } else {
    h = _p5;
  }
  h += length;
  for (; i < words.length; i++) {
    h = _rotl(h ^ _round(0, words[i]), 27) * _p1 + _p4;
  }
  var p = i << 3;
  if (p + 4 <= length) {
    final w = ByteData.sublistView(data).getUint32(p, Endian.little);
    h = _rotl(h ^ (w * _p1), 23) * _p2 + _p3;
    p += 4;
  }
  for (; p < length; p++) {
    h = _rotl(h ^ (data[p] * _p5), 11) * _p1;
  }
  h = (h ^ (h >>> 33)) * _p2;
  h = (h ^ (h >>> 29)) * _p3;
  return h ^ (h >>> 32);
}
