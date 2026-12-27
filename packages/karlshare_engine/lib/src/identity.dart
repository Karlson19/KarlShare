import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:sodium/sodium.dart';

import 'crypto.dart';

/// Who this device is: one Ed25519 key pair, made on first run. The public key
/// is the device id.
class Identity {
  Identity._(this._keys)
    : idBytes = _keys.publicKey,
      id = toHex(_keys.publicKey);

  final KeyPair _keys;
  final Uint8List idBytes;
  final String id;

  static Identity load(Directory folder) {
    final file = File('${folder.path}/identity.json');
    if (file.existsSync()) {
      try {
        final j = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        final seed = fromB64(j['seed'], 32);
        if (seed != null) return Identity._fromSeed(seed);
      } on FormatException {
        // Unreadable: fall through and start again as a new device.
      }
    }
    final seed = randomBytes(32);
    folder.createSync(recursive: true);
    file.writeAsStringSync('');
    if (!Platform.isWindows && !Platform.isIOS) {
      // Readable by this user only. Phones already keep app folders private.
      try {
        Process.runSync('chmod', ['600', file.path]);
      } on ProcessException {
        // Not available; the folder itself is still private to the app.
      }
    }
    file.writeAsStringSync(
      jsonEncode({'seed': base64.encode(seed)}),
      flush: true,
    );
    return Identity._fromSeed(seed);
  }

  static Identity _fromSeed(Uint8List seed) {
    final key = SecureKey.fromList(sodium, seed);
    try {
      return Identity._(sodium.crypto.sign.seedKeyPair(key));
    } finally {
      key.dispose();
    }
  }

  Uint8List sign(Uint8List message) =>
      sodium.crypto.sign.detached(message: message, secretKey: _keys.secretKey);

  static bool verify(Uint8List message, Uint8List signature, Uint8List id) =>
      sodium.crypto.sign.verifyDetached(
        message: message,
        signature: signature,
        publicKey: id,
      );
}

/// The throwaway certificate TLS needs, new every time the engine starts. It
/// proves nothing by itself: devices are identified by signing it.
class TlsCertificate {
  TlsCertificate._(this.der, this.context);

  final Uint8List der;
  final SecurityContext context;

  static TlsCertificate create() {
    final pair = CryptoUtils.generateEcKeyPair(curve: 'prime256v1');
    final private = pair.privateKey as ECPrivateKey;
    final csr = X509Utils.generateEccCsrPem(
      {'CN': 'karlshare'},
      private,
      pair.publicKey as ECPublicKey,
    );
    final certificate = X509Utils.generateSelfSignedCertificate(
      private,
      csr,
      3650,
      // A device whose clock is wrong must still be able to connect.
      notBefore: DateTime.utc(2020),
    );
    final context = SecurityContext(withTrustedRoots: false)
      ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3
      ..useCertificateChainBytes(utf8.encode(certificate))
      ..usePrivateKeyBytes(
        utf8.encode(CryptoUtils.encodeEcPrivateKeyToPem(private)),
      );
    final der = base64.decode(
      certificate
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('-----'))
          .join(),
    );
    return TlsCertificate._(der, context);
  }
}

/// Devices we have met: their key, name and whether to ask before accepting.
class PeerBook {
  PeerBook(Directory folder) : _file = File('${folder.path}/peers.json') {
    if (!_file.existsSync()) return;
    try {
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      for (final e in j.entries) {
        final v = e.value as Map<String, dynamic>;
        _known[e.key] = KnownPeer(
          e.key,
          v['name'] as String,
          v['os'] as String,
          always: v['always'] == true,
          addresses: (v['addresses'] as List? ?? const []).cast<String>(),
        );
      }
    } on Object {
      _known.clear(); // Damaged: people pair again, nothing is unsafe.
    }
  }

  final File _file;
  final Map<String, KnownPeer> _known = {};

  Iterable<KnownPeer> get all => _known.values;
  KnownPeer? operator [](String id) => _known[id];

  void put(KnownPeer peer) {
    _known[peer.id] = peer;
    _save();
  }

  void remove(String id) {
    if (_known.remove(id) != null) _save();
  }

  void _save() => writeWhole(
    _file,
    jsonEncode({
      for (final p in _known.values)
        p.id: {
          'name': p.name,
          'os': p.os,
          'always': p.always,
          'addresses': p.addresses,
        },
    }),
  );
}

class KnownPeer {
  const KnownPeer(
    this.id,
    this.name,
    this.os, {
    this.always = false,
    this.addresses = const [],
  });

  final String id;
  final String name;
  final String os;
  final bool always;

  /// Where it was last reached.
  final List<String> addresses;

  KnownPeer copyWith({
    String? name,
    String? os,
    bool? always,
    List<String>? addresses,
  }) => KnownPeer(
    id,
    name ?? this.name,
    os ?? this.os,
    always: always ?? this.always,
    addresses: addresses ?? this.addresses,
  );
}

/// Writes a small file so that a crash leaves the old one or the new one, never
/// half of either.
void writeWhole(File file, String text) {
  final part = File('${file.path}.new')..writeAsStringSync(text, flush: true);
  part.renameSync(file.path);
}
