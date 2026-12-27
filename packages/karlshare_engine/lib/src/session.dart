import 'dart:async';
import 'dart:typed_data';

import 'crypto.dart';
import 'link.dart';
import 'workers.dart';

/// One attempt at moving a transfer's data: a key, a token, and the streams
/// that use them. A transfer gets a new session every time it (re)starts.
class Session {
  Session(
    this._pool, {
    required this.link,
    required this.token,
    required Uint8List key,
    required Cipher cipher,
    required List<int> sizes,
    List<String?>? sources,
    String? partFolder,
    this.streamCount = 4,
    required this.onStream,
    required this.onBlocked,
  }) : number = ++_last {
    _pool.broadcast(
      OpenSession(
        session: number,
        token: token,
        key: key,
        cipher: cipher,
        sizes: sizes,
        sources: sources,
        partFolder: partFolder,
      ),
    );
  }

  static int _last = 0;

  final WorkerPool _pool;
  final int number;
  final Link link;
  final Uint8List token;
  final int streamCount;

  /// A stream came up or went down.
  final void Function(int stream, bool up) onStream;

  /// No data connection could be made for [patience].
  final void Function() onBlocked;

  static Duration patience = const Duration(seconds: 12);

  final Map<int, int> _up = {}; // stream → worker
  final Map<int, int> _failures = {};
  final Map<int, (int, Completer<void>)> _releases = {};
  Completer<void>? _closing;
  int _closedWorkers = 0;
  Timer? _deadline;

  bool get closed => _closing != null;
  Iterable<int> get up => _up.keys;

  /// The device that dialled the link opens the streams too, so only one of
  /// the two has to be reachable.
  void open() {
    _expectStream();
    if (!link.dialled) return;
    for (var i = 0; i < streamCount; i++) {
      _dial(i);
    }
  }

  void _dial(int stream) => _pool.send(
    stream % _pool.size,
    DialStream(number, stream, link.address, link.peerDataPort),
  );

  void _expectStream() {
    _deadline?.cancel();
    _deadline = Timer(patience, () {
      if (!closed && _up.isEmpty) onBlocked();
    });
  }

  void send(int stream, Int32List blocks) {
    final worker = _up[stream];
    if (worker != null) {
      _pool.send(worker, SendBlocks(number, stream, blocks));
    }
  }

  void hold(bool held) => _pool.broadcast(Hold(number, held));

  void giveFd(int file, int fd) => _pool.broadcast(SourceFd(number, file, fd));

  /// Completes when no worker has [file] open any more.
  Future<void> release(int file) {
    if (closed) return _closing!.future;
    final c = Completer<void>();
    _releases[file] = (_pool.size, c);
    _pool.broadcast(ReleaseFile(number, file));
    return c.future;
  }

  void handle(FromWorker m) {
    switch (m) {
      case StreamUp():
        _deadline?.cancel();
        _failures.remove(m.stream);
        _up[m.stream] = m.worker;
        onStream(m.stream, true);
      case StreamDown():
        final was = _up.remove(m.stream) != null;
        if (closed) return;
        if (_up.isEmpty && _deadline?.isActive != true) _expectStream();
        if (was) onStream(m.stream, false);
        if (link.dialled) _redial(m.stream);
      case FileReleased():
        final r = _releases[m.file];
        if (r == null) return;
        if (r.$1 > 1) {
          _releases[m.file] = (r.$1 - 1, r.$2);
        } else {
          _releases.remove(m.file);
          r.$2.complete();
        }
      case SessionClosed():
        if (++_closedWorkers < _pool.size) return;
        for (final r in _releases.values) {
          r.$2.complete();
        }
        _releases.clear();
        _closing?.complete();
      default:
        break;
    }
  }

  void _redial(int stream) {
    final n = _failures.update(stream, (v) => v + 1, ifAbsent: () => 0);
    final wait = Duration(milliseconds: 200 << (n > 4 ? 4 : n));
    Timer(wait, () {
      if (!closed && !link.closed) _dial(stream);
    });
  }

  /// Completes when every worker has let go of every file and socket.
  Future<void> close() {
    final already = _closing;
    if (already != null) return already.future;
    _closing = Completer<void>();
    _deadline?.cancel();
    _up.clear();
    _pool.broadcast(CloseSession(number));
    return _closing!.future;
  }
}
