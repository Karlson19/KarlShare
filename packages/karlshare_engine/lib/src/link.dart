import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'crypto.dart';
import 'identity.dart';
import 'model.dart';

typedef Message = Map<String, dynamic>;

class LinkFailure implements Exception {
  const LinkFailure(this.problem, [this.detail = '']);
  final Problem problem;
  final String detail;
  @override
  String toString() => 'LinkFailure(${problem.name} $detail)';
}

/// `u32 length ‖ JSON` over a TLS socket.
class _Frames {
  _Frames(this._socket) {
    _sub = _socket.listen(
      _onData,
      onError: (Object _) => _end(),
      onDone: _end,
      cancelOnError: true,
    );
    // A failed write also reaches `done`; it must not become an unhandled error.
    unawaited(_socket.done.then((_) {}, onError: (Object _) => _end()));
  }

  static const _small = 64 << 10;
  static const _large = 64 << 20;

  final SecureSocket _socket;
  late final StreamSubscription<Uint8List> _sub;
  final _buffer = BytesBuilder(copy: false);
  int? _need;
  int limit = _small;

  void Function(Message)? _onMessage;
  void Function()? _onEnd;
  final _early = <Message>[];
  bool _ended = false;
  DateTime lastHeard = DateTime.now();

  void trust() => limit = _large;

  void _onData(Uint8List data) {
    lastHeard = DateTime.now();
    _buffer.add(data);
    while (!_ended) {
      if (_need == null) {
        if (_buffer.length < 4) return;
        final all = _buffer.takeBytes();
        _need = ByteData.sublistView(all).getUint32(0);
        _buffer.add(Uint8List.sublistView(all, 4));
        if (_need! > limit) return close();
      }
      if (_buffer.length < _need!) return;
      final all = _buffer.takeBytes();
      final body = Uint8List.sublistView(all, 0, _need!);
      _buffer.add(Uint8List.sublistView(all, _need!));
      _need = null;
      Object? message;
      try {
        message = jsonDecode(utf8.decode(body));
      } on FormatException {
        return close();
      }
      if (message is! Message || message['t'] is! String) return close();
      final handler = _onMessage;
      handler == null ? _early.add(message) : handler(message);
    }
  }

  void onMessage(void Function(Message) handler, void Function() onEnd) {
    _onMessage = handler;
    _onEnd = onEnd;
    final waiting = List.of(_early);
    _early.clear();
    waiting.forEach(handler);
    if (_ended) scheduleMicrotask(onEnd);
  }

  /// The next message, during the handshake.
  Future<Message> next(String type) async {
    if (_early.isEmpty) {
      if (_ended) throw const LinkFailure(Problem.unreachable, 'closed');
      final c = Completer<void>();
      _onMessage = (m) {
        _early.add(m);
        if (!c.isCompleted) c.complete();
      };
      _onEnd = () {
        if (!c.isCompleted) c.complete();
      };
      await c.future;
      _onMessage = null;
      _onEnd = null;
      if (_early.isEmpty) {
        throw const LinkFailure(Problem.unreachable, 'closed');
      }
    }
    final m = _early.removeAt(0);
    if (m['t'] != type) {
      throw LinkFailure(Problem.internal, 'expected $type, got ${m['t']}');
    }
    return m;
  }

  void send(Message m) {
    if (_ended) return;
    final body = utf8.encode(jsonEncode(m));
    _socket.add((ByteData(4)..setUint32(0, body.length)).buffer.asUint8List());
    _socket.add(body);
  }

  void _end() {
    if (_ended) return;
    _ended = true;
    unawaited(_sub.cancel());
    _socket.destroy();
    _onEnd?.call();
  }

  void close() => _end();

  /// Lets what was already sent leave before closing.
  Future<void> closeGently() async {
    try {
      await _socket.flush().timeout(const Duration(seconds: 1));
    } on Object {
      // Closing either way.
    }
    _end();
  }
}

/// What this device says about itself when it connects.
class SelfInfo {
  SelfInfo({
    required this.identity,
    required this.certificate,
    required this.name,
    required this.os,
    required this.controlPort,
    required this.dataPort,
    required this.aes,
  });

  final Identity identity;
  final TlsCertificate certificate;
  String name;
  final String os;
  final int controlPort;
  final int dataPort;
  final bool aes;
}

/// Small messages leave without waiting for more. Only an optimisation, and one
/// a Mac refuses when the other side has just hung up, with an error that is not
/// even a [SocketException]. Whoever reads next is told in the usual way.
void sendAtOnce(bool Function(SocketOption, bool) setOption) {
  try {
    setOption(SocketOption.tcpNoDelay, true);
  } on Object {
    // It works without.
  }
}

/// An authenticated connection to one other device. Both ends know for certain
/// which key the other holds.
class Link {
  Link._(
    this._frames, {
    required this.peerId,
    required this.peerName,
    required this.peerOs,
    required this.dialled,
    required this.address,
    required this.peerControlPort,
    required this.peerDataPort,
    required this.peerAes,
    required this.viaInvite,
    required this.code,
  }) {
    _watch = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  final _Frames _frames;
  final String peerId;
  final String peerName;
  final String peerOs;

  /// Whether this side opened the connection, and so opens the data streams.
  final bool dialled;
  final String address;
  final int peerControlPort;

  /// Only meaningful when [dialled].
  final int peerDataPort;
  final bool peerAes;

  /// This link was authorised by a QR code.
  final bool viaInvite;

  /// The six digits, or null when both devices already know each other.
  final String? code;

  /// The person here has compared the digits, or did not need to.
  bool confirmed = false;

  /// Both people have said yes to a transfer on this link, so nobody needs the
  /// digits any more. One side may be [confirmed] long before that, as after an
  /// old QR code, and must then still show them for the other to compare.
  bool settled = false;

  final DateTime since = DateTime.now();
  DateTime lastUse = DateTime.now();
  late final Timer _watch;
  DateTime _lastSent = DateTime.now();
  bool closed = false;
  void Function(Link)? _onClosed;

  static const silence = Duration(seconds: 3);
  static Duration patience = const Duration(seconds: 15);

  void start(
    void Function(Link, Message) onMessage,
    void Function(Link) onClosed,
  ) {
    _onClosed = onClosed;
    _frames.onMessage((m) {
      if (m['t'] == 'ping') return send({'t': 'pong'});
      if (m['t'] == 'pong') return;
      onMessage(this, m);
    }, close);
  }

  void _tick() {
    final now = DateTime.now();
    if (now.difference(_frames.lastHeard) > patience) return close();
    if (now.difference(_lastSent) > silence) send({'t': 'ping'});
  }

  /// Tells the device we dialled that this is the connection we use.
  void choose() => send({'t': 'go'});

  /// Something else proved the other side is alive, such as arriving data.
  void heard() => _frames.lastHeard = DateTime.now();

  void send(Message m) {
    _lastSent = DateTime.now();
    _frames.send(m);
  }

  void close() {
    if (closed) return;
    closed = true;
    _watch.cancel();
    _frames.close();
    _onClosed?.call(this);
  }

  /// Sends a last message and makes sure it leaves first.
  Future<void> closeWith(Message m) async {
    if (closed) return;
    send(m);
    closed = true;
    _watch.cancel();
    await _frames.closeGently();
    _onClosed?.call(this);
  }

  // ---- handshake (docs/PROTOCOL.md section 4) -------------------------------

  static const _patienceForHello = Duration(seconds: 10);

  /// Dials [host]. [expect] is the key the device must hold; [secret] comes
  /// from a QR code. [knows] says whether we have met a given device.
  static Future<Link> dial(
    SelfInfo self,
    String host,
    int port, {
    String? expect,
    Uint8List? secret,
    required bool Function(String id) knows,
  }) async {
    final SecureSocket socket;
    try {
      socket = await SecureSocket.connect(
        host,
        port,
        context: SecurityContext(withTrustedRoots: false),
        // Identity is proven by signature below, not by a certificate chain.
        onBadCertificate: (_) => true,
        timeout: const Duration(seconds: 5),
      ).timeout(const Duration(seconds: 8));
    } on HandshakeException catch (e) {
      // KarlShare 1.x speaks older TLS settings on the same port.
      throw LinkFailure(Problem.outdated, '$e');
    } on Object catch (e) {
      throw LinkFailure(Problem.unreachable, '$e');
    }
    final frames = _Frames(socket);
    try {
      return await _greet(
        self,
        socket,
        frames,
        host,
        expect,
        secret,
        knows,
      ).timeout(_patienceForHello);
    } on TimeoutException {
      frames.close();
      throw const LinkFailure(Problem.outdated, 'no hello');
    } on Object {
      frames.close();
      rethrow;
    }
  }

  static Future<Link> _greet(
    SelfInfo self,
    SecureSocket socket,
    _Frames frames,
    String host,
    String? expect,
    Uint8List? secret,
    bool Function(String) knows,
  ) async {
    sendAtOnce(socket.setOption);
    final me = self.identity;
    final cert = socket.peerCertificate?.der;
    if (cert == null) throw const LinkFailure(Problem.internal, 'no cert');
    final nonce = randomBytes(32);
    final commit = digest('KLP5-commit', [nonce, me.idBytes]);
    frames.send({
      't': 'hello',
      'v': protocolVersion,
      'commit': base64.encode(commit),
      'name': self.name,
      'os': self.os,
    });

    final Message hello;
    try {
      hello = await frames.next('hello');
    } on LinkFailure {
      // 1.x drops the connection when it sees something it does not know.
      throw const LinkFailure(Problem.outdated, 'closed at hello');
    }
    if (hello['v'] != protocolVersion) {
      throw const LinkFailure(Problem.outdated, 'version');
    }
    final theirId = fromHex(hello['id'], 32);
    final theirNonce = fromB64(hello['nonce'], 32);
    final theirSig = fromB64(hello['sig'], 64);
    final theirPort = _port(hello['dataPort']);
    if (theirId == null ||
        theirNonce == null ||
        theirSig == null ||
        theirPort == null ||
        !Identity.verify(
          digest('KLP5-S', [cert, commit, theirNonce]),
          theirSig,
          theirId,
        )) {
      throw const LinkFailure(Problem.wrongDevice, 'signature');
    }
    final id = toHex(theirId);
    // Behind some routers another device's address leads back to ourselves.
    if (id == me.id) throw const LinkFailure(Problem.unreachable, 'self');
    if (expect != null && expect != id) {
      throw const LinkFailure(Problem.wrongDevice, 'different id');
    }

    final known = secret != null || knows(id);
    frames.send({
      't': 'auth',
      'id': me.id,
      'nonce': base64.encode(nonce),
      'sig': base64.encode(
        me.sign(digest('KLP5-C', [cert, nonce, theirNonce, theirId])),
      ),
      'port': self.controlPort,
      'aes': self.aes,
      'known': known,
      if (secret != null)
        'qr': base64.encode(
          digest('KLP5-QR', [cert, me.idBytes, theirNonce], key: secret),
        ),
    });
    final ready = await frames.next('ready');
    frames.trust();
    return Link._(
      frames,
      peerId: id,
      peerName: cleanName(hello['name']),
      peerOs: cleanName(hello['os']),
      dialled: true,
      address: host,
      peerControlPort: socket.remotePort,
      peerDataPort: theirPort,
      peerAes: ready['aes'] == true,
      viaInvite: secret != null,
      code: known && ready['known'] == true
          ? null
          : _code(me.idBytes, theirId, nonce, theirNonce, cert),
    );
  }

  /// Answers a connection. [checkQr] returns whether a proof matches the QR
  /// code on this screen.
  static Future<Link> answer(
    SelfInfo self,
    SecureSocket socket, {
    required bool Function(String id) knows,
    required Uint8List? Function() inviteSecret,
  }) async {
    final String address;
    try {
      address = socket.remoteAddress.address;
    } on SocketException catch (e) {
      socket.destroy();
      throw LinkFailure(Problem.unreachable, '$e');
    }
    sendAtOnce(socket.setOption);
    final frames = _Frames(socket);
    try {
      return await _welcome(
        self,
        frames,
        address,
        knows,
        inviteSecret,
      ).timeout(_patienceForHello);
    } on Object {
      frames.close();
      rethrow;
    }
  }

  static Future<Link> _welcome(
    SelfInfo self,
    _Frames frames,
    String address,
    bool Function(String) knows,
    Uint8List? Function() inviteSecret,
  ) async {
    final me = self.identity;
    final cert = self.certificate.der;
    final hello = await frames.next('hello');
    final commit = fromB64(hello['commit'], 32);
    if (hello['v'] != protocolVersion || commit == null) {
      throw const LinkFailure(Problem.outdated, 'version');
    }
    final nonce = randomBytes(32);
    frames.send({
      't': 'hello',
      'v': protocolVersion,
      'id': me.id,
      'nonce': base64.encode(nonce),
      'sig': base64.encode(me.sign(digest('KLP5-S', [cert, commit, nonce]))),
      'name': self.name,
      'os': self.os,
      'dataPort': self.dataPort,
    });

    final auth = await frames.next('auth');
    final theirId = fromHex(auth['id'], 32);
    final theirNonce = fromB64(auth['nonce'], 32);
    final theirSig = fromB64(auth['sig'], 64);
    if (theirId == null ||
        theirNonce == null ||
        theirSig == null ||
        !sameBytes(commit, digest('KLP5-commit', [theirNonce, theirId])) ||
        !Identity.verify(
          digest('KLP5-C', [cert, theirNonce, nonce, me.idBytes]),
          theirSig,
          theirId,
        )) {
      throw const LinkFailure(Problem.wrongDevice, 'signature');
    }
    final id = toHex(theirId);
    if (id == me.id) throw const LinkFailure(Problem.wrongDevice, 'self');

    final proof = fromB64(auth['qr'], 32);
    final secret = inviteSecret();
    final invited =
        proof != null &&
        secret != null &&
        sameBytes(
          proof,
          digest('KLP5-QR', [cert, theirId, nonce], key: secret),
        );
    final known = invited || knows(id);
    frames
      ..send({'t': 'ready', 'known': known, 'aes': self.aes})
      ..trust();
    // It may have reached us at several addresses, and uses only one of them.
    await frames.next('go');
    return Link._(
      frames,
      peerId: id,
      peerName: cleanName(hello['name']),
      peerOs: cleanName(hello['os']),
      dialled: false,
      address: address,
      peerControlPort: _port(auth['port']) ?? controlPort,
      peerDataPort: 0,
      peerAes: auth['aes'] == true,
      viaInvite: invited,
      // A QR code that has expired must not silently count as known.
      code: known && auth['known'] == true
          ? null
          : _code(theirId, me.idBytes, theirNonce, nonce, cert),
    );
  }

  static String _code(
    Uint8List client,
    Uint8List server,
    Uint8List clientNonce,
    Uint8List serverNonce,
    Uint8List cert,
  ) {
    final h = digest('KLP5-SAS', [
      client,
      server,
      clientNonce,
      serverNonce,
      cert,
    ]);
    final n = ByteData.sublistView(h).getUint32(0) << 16 | h[4] << 8 | h[5];
    return (n % 1000000).toString().padLeft(6, '0');
  }

  static int? _port(Object? p) => p is int && p > 0 && p < 65536 ? p : null;
}

final _invisible = RegExp(
  '[\\x00-\\x1f\\x7f-\\x9f\\u200b-\\u200f\\u2028-\\u202e\\u2060-\\u2069\\ufeff]',
);

/// A name from another device, made safe to show: one line, sensible length,
/// no characters that reorder text.
String cleanName(Object? name) {
  if (name is! String) return '';
  final t = name.replaceAll(_invisible, '').trim();
  return t.runes.length <= 40
      ? t
      : '${String.fromCharCodes(t.runes.take(39))}…';
}
