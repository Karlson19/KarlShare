import 'dart:convert';
import 'dart:typed_data';

import 'crypto.dart';
import 'model.dart';

/// What a KarlShare QR code says: who the device is, every way to reach it, and
/// a secret that proves the scanner saw the screen.
class Invite {
  const Invite({
    required this.id,
    required this.secret,
    required this.addresses,
    required this.port,
    required this.name,
    this.ssid,
    this.password,
  });

  final String id;
  final Uint8List secret;
  final List<String> addresses;
  final int port;
  final String name;

  /// The Wi-Fi network to join first, when a phone is hosting one.
  final String? ssid;
  final String? password;

  bool get hasWifi => ssid != null && password != null;

  String encode() => Uri(
    scheme: 'karlshare',
    host: 'join',
    queryParameters: {
      'v': '$protocolVersion',
      'i': _b64(fromHex(id, 32)!),
      'k': _b64(secret),
      'a': addresses.join(','),
      'p': '$port',
      'n': name,
      's': ?ssid,
      'w': ?password,
    },
  ).toString();

  /// Null when [text] is not a KarlShare code this version understands.
  static Invite? parse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme != 'karlshare' || uri.host != 'join') {
      return null;
    }
    final Map<String, String> q;
    try {
      q = uri.queryParameters;
    } on FormatException {
      return null;
    }
    final id = _unb64(q['i'], 32);
    final secret = _unb64(q['k'], 16);
    final port = int.tryParse(q['p'] ?? '');
    if (q['v'] != '$protocolVersion' ||
        id == null ||
        secret == null ||
        port == null ||
        port < 1 ||
        port > 65535) {
      return null;
    }
    return Invite(
      id: toHex(id),
      secret: secret,
      addresses: [
        for (final a in (q['a'] ?? '').split(','))
          if (a.isNotEmpty) a,
      ],
      port: port,
      name: q['n'] ?? '',
      ssid: q['s'],
      password: q['w'],
    );
  }

  static String _b64(Uint8List b) => base64Url.encode(b).replaceAll('=', '');

  static Uint8List? _unb64(String? s, int length) {
    if (s == null) return null;
    try {
      final b = base64Url.decode(base64Url.normalize(s));
      return b.length == length ? b : null;
    } on FormatException {
      return null;
    }
  }
}

/// `192.168.1.20` or `192.168.1.20:8988`, as typed by a person.
(String, int)? parseAddress(String text) {
  final m = RegExp(
    r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?::(\d{1,5}))?$',
  ).firstMatch(text.trim());
  if (m == null) return null;
  for (var i = 1; i <= 4; i++) {
    if (int.parse(m[i]!) > 255) return null;
  }
  final port = m[5] == null ? controlPort : int.parse(m[5]!);
  if (port < 1 || port > 65535) return null;
  return ('${m[1]}.${m[2]}.${m[3]}.${m[4]}', port);
}
