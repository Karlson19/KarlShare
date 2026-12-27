import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:sodium/sodium.dart' hide SodiumInit;
import 'package:sodium/sodium.ffi.dart' show LibSodiumFFI, SodiumInit;

const _native = LibSodiumFFI();

/// Call once per isolate before anything else here.
final Sodium sodium = SodiumInit.init();

/// Whether this processor encrypts AES in hardware.
bool get hasAes {
  sodium;
  return _native.crypto_aead_aes256gcm_is_available() == 1;
}

Uint8List randomBytes(int n) => sodium.randombytes.buf(n);

/// BLAKE2b-256 over length-prefixed parts, so `("ab","c")` and `("a","bc")`
/// never hash the same.
Uint8List digest(String purpose, List<Uint8List> parts, {Uint8List? key}) {
  final b = BytesBuilder(copy: false);
  for (final part in [utf8.encode(purpose), ...parts]) {
    b.add((ByteData(4)..setUint32(0, part.length)).buffer.asUint8List());
    b.add(part);
  }
  final secret = key == null ? null : SecureKey.fromList(sodium, key);
  try {
    return sodium.crypto.genericHash(
      message: b.takeBytes(),
      outLen: 32,
      key: secret,
    );
  } finally {
    secret?.dispose();
  }
}

/// Compares without leaking where the difference is.
bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

String toHex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// Null when [s] is not [length] bytes of hex.
Uint8List? fromHex(Object? s, int length) {
  if (s is! String || s.length != length * 2) return null;
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    final v = int.tryParse(s.substring(i * 2, i * 2 + 2), radix: 16);
    if (v == null) return null;
    out[i] = v;
  }
  return out;
}

/// Null when [s] is not base64 of [length] bytes.
Uint8List? fromB64(Object? s, [int? length]) {
  if (s is! String) return null;
  try {
    final b = base64.decode(s);
    return length == null || b.length == length ? b : null;
  } on FormatException {
    return null;
  }
}

enum Cipher {
  /// Needs AES hardware to be fast.
  aegis256(tag: 32, nonce: 32),

  /// Fast everywhere.
  xchacha20(tag: 16, nonce: 24);

  const Cipher({required this.tag, required this.nonce});
  final int tag;
  final int nonce;

  static Cipher? parse(Object? name) => values.asNameMap()[name];
}

/// Encrypts or decrypts the records of one stream, in place, in order.
///
/// The nonce is a random 16-byte prefix chosen by the sender and a counter, so
/// two streams can never share one even if they were given the same key.
class RecordCipher {
  RecordCipher(this.cipher, Uint8List key, Uint8List prefix, Uint8List context)
    : assert(key.length == 32 && prefix.length == 16) {
    sodium;
    _key = _copy(key);
    _nonce = _copy(Uint8List(cipher.nonce)..setRange(0, 16, prefix));
    _context = _copy(context);
    _contextLength = context.length;
  }

  final Cipher cipher;
  late final Pointer<Uint8> _key;
  late final Pointer<Uint8> _nonce;
  late final Pointer<Uint8> _context;
  late final int _contextLength;
  int _counter = 0;
  bool _disposed = false;

  static Pointer<Uint8> _copy(Uint8List b) {
    final p = malloc<Uint8>(b.isEmpty ? 1 : b.length);
    p.asTypedList(b.length).setAll(0, b);
    return p;
  }

  void _next() {
    ByteData.sublistView(_nonce.asTypedList(24)).setUint64(16, _counter++);
  }

  /// Encrypts [length] bytes at [data], which needs [Cipher.tag] spare bytes
  /// after them. Returns the new length.
  int seal(Pointer<Uint8> data, int length) {
    assert(!_disposed);
    _next();
    final f = cipher == Cipher.aegis256
        ? _native.crypto_aead_aegis256_encrypt
        : _native.crypto_aead_xchacha20poly1305_ietf_encrypt;
    final r = f(
      data.cast(),
      nullptr,
      data.cast(),
      length,
      _context.cast(),
      _contextLength,
      nullptr,
      _nonce.cast(),
      _key.cast(),
    );
    if (r != 0) throw StateError('encryption failed');
    return length + cipher.tag;
  }

  /// Decrypts [length] bytes at [data]. Returns the plain length, or -1 when
  /// the record was changed, repeated, or taken from somewhere else.
  int open(Pointer<Uint8> data, int length) {
    assert(!_disposed);
    if (length < cipher.tag) return -1;
    _next();
    final f = cipher == Cipher.aegis256
        ? _native.crypto_aead_aegis256_decrypt
        : _native.crypto_aead_xchacha20poly1305_ietf_decrypt;
    final r = f(
      data.cast(),
      nullptr,
      nullptr,
      data.cast(),
      length,
      _context.cast(),
      _contextLength,
      _nonce.cast(),
      _key.cast(),
    );
    return r == 0 ? length - cipher.tag : -1;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _key.asTypedList(32).fillRange(0, 32, 0);
    malloc.free(_key);
    malloc.free(_nonce);
    malloc.free(_context);
  }
}
