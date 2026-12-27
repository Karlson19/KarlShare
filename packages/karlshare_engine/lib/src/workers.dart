import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'crypto.dart';
import 'model.dart';
import 'posix.dart';
import 'xxh64.dart';

// The data path. Each worker is an isolate that owns some TCP streams and does
// everything for them: disk, hash, encryption, socket. The coordinator only
// ever hears about blocks, never sees file data, so it stays responsive.

// ---- coordinator → worker --------------------------------------------------

sealed class ToWorker {
  const ToWorker();
}

class OpenSession extends ToWorker {
  const OpenSession({
    required this.session,
    required this.token,
    required this.key,
    required this.cipher,
    required this.sizes,
    this.sources,
    this.partFolder,
  });

  final int session;
  final Uint8List token;
  final Uint8List key;
  final Cipher cipher;
  final List<int> sizes;

  /// Where to read each file, when sending. Null entries are Android URIs,
  /// whose descriptors arrive later in a [SourceFd].
  final List<String?>? sources;

  /// Where to write file `n`, when receiving.
  final String? partFolder;
}

class DialStream extends ToWorker {
  const DialStream(this.session, this.stream, this.host, this.port);
  final int session;
  final int stream;
  final String host;
  final int port;
}

/// Send these blocks: `file, block, file, block, …`
class SendBlocks extends ToWorker {
  const SendBlocks(this.session, this.stream, this.blocks);
  final int session;
  final int stream;
  final Int32List blocks;
}

class Hold extends ToWorker {
  const Hold(this.session, this.held);
  final int session;
  final bool held;
}

class SourceFd extends ToWorker {
  const SourceFd(this.session, this.file, this.fd);
  final int session;
  final int file;
  final int fd;
}

/// Stop using this file, so that it can be renamed or closed.
class ReleaseFile extends ToWorker {
  const ReleaseFile(this.session, this.file);
  final int session;
  final int file;
}

class CloseSession extends ToWorker {
  const CloseSession(this.session);
  final int session;
}

class StopWorker extends ToWorker {
  const StopWorker();
}

// ---- worker → coordinator --------------------------------------------------

sealed class FromWorker {
  const FromWorker(this.session);
  final int session;
}

class StreamUp extends FromWorker {
  const StreamUp(super.session, this.worker, this.stream);
  final int worker;
  final int stream;
}

class StreamDown extends FromWorker {
  const StreamDown(super.session, this.stream);
  final int stream;
}

/// One [SendBlocks] has left for the socket.
class BatchSent extends FromWorker {
  const BatchSent(super.session, this.stream);
  final int stream;
}

class SourceFailed extends FromWorker {
  const SourceFailed(super.session, this.file, this.problem, this.detail);
  final int file;
  final Problem problem;
  final String detail;
}

/// Written to disk and checked: `file, block, hash, …`
class BlocksWritten extends FromWorker {
  const BlocksWritten(super.session, this.blocks);
  final Int64List blocks;
}

/// Arrived, but the content does not match its hash.
class BlockBad extends FromWorker {
  const BlockBad(super.session, this.file, this.block);
  final int file;
  final int block;
}

class WriteFailed extends FromWorker {
  const WriteFailed(super.session, this.file, this.problem, this.detail);
  final int file;
  final Problem problem;
  final String detail;
}

class FileReleased extends FromWorker {
  const FileReleased(super.session, this.file);
  final int file;
}

class SessionClosed extends FromWorker {
  const SessionClosed(super.session);
}

Problem problemOf(FileSystemException e) {
  final code = e.osError?.errorCode;
  if (Platform.isWindows) {
    return switch (code) {
      2 || 3 => Problem.sourceMissing,
      5 || 32 || 33 => Problem.noPermission,
      39 || 112 => Problem.storageFull,
      223 => Problem.fileTooLarge,
      _ => Problem.internal,
    };
  }
  return switch (code) {
    1 || 13 || 30 => Problem.noPermission,
    2 || 20 => Problem.sourceMissing,
    27 => Problem.fileTooLarge,
    // ENOSPC, and EDQUOT on Linux and Darwin.
    28 || 122 || 69 => Problem.storageFull,
    _ => Problem.internal,
  };
}

// ---- pool ------------------------------------------------------------------

class WorkerPool {
  WorkerPool._(this._ports, this._events, this.dataPort);

  final List<SendPort> _ports;
  final ReceivePort _events;

  /// The port every worker listens on together.
  final int dataPort;

  int get size => _ports.length;

  static Future<WorkerPool> start(
    int count,
    int wantedPort,
    void Function(FromWorker) onEvent,
  ) async {
    final events = ReceivePort();
    final ready = <int, SendPort>{};
    final allReady = Completer<void>();
    var port = wantedPort;
    // The first worker picks the port, the others share it.
    final hold = await _bind(wantedPort);
    port = hold.port;
    events.listen((m) {
      if (m case (final int index, final SendPort port)) {
        ready[index] = port;
        if (ready.length == count) allReady.complete();
      } else {
        onEvent(m as FromWorker);
      }
    });
    for (var i = 0; i < count; i++) {
      await Isolate.spawn(_work, (
        i,
        port,
        events.sendPort,
      ), debugName: 'karlshare-data-$i');
    }
    await allReady.future;
    await hold.close();
    // Workers are ready in any order, but they are addressed by number.
    return WorkerPool._(
      [for (var i = 0; i < count; i++) ready[i]!],
      events,
      port,
    );
  }

  static Future<RawServerSocket> _bind(int port) async {
    try {
      return await RawServerSocket.bind(
        InternetAddress.anyIPv4,
        port,
        shared: true,
      );
    } on SocketException {
      return RawServerSocket.bind(InternetAddress.anyIPv4, 0, shared: true);
    }
  }

  void send(int worker, ToWorker message) => _ports[worker].send(message);

  void broadcast(ToWorker message) {
    for (final p in _ports) {
      p.send(message);
    }
  }

  void stop() {
    broadcast(const StopWorker());
    _events.close();
  }
}

Future<void> _work((int, int, SendPort) args) async {
  final (index, port, out) = args;
  sodium; // Loads the library now, not in the middle of a transfer.
  final server = await RawServerSocket.bind(
    InternetAddress.anyIPv4,
    port,
    shared: true,
  );
  final inbox = ReceivePort();
  final worker = _Worker(index, out);
  server.listen(worker.accept, onError: (Object _) {});
  inbox.listen((m) {
    if (m is StopWorker) {
      worker.stop();
      unawaited(server.close());
      inbox.close();
    } else {
      worker.handle(m as ToWorker);
    }
  });
  out.send((index, inbox.sendPort));
}

// ---- worker ----------------------------------------------------------------

const _magic = [0x4b, 0x4c, 0x50, 0x44, protocolVersion]; // "KLPD" 5
const _helloLength = 5 + 16 + 2;
const _header = 24;

class _Session {
  _Session(this.open);
  final OpenSession open;
  final Map<int, _Stream> streams = {};
  final Map<int, RandomAccessFile> files = {}; // Least recently used first.
  final Map<int, int> fds = {};
  final Set<int> failed = {};
  bool held = false;

  bool get sending => open.sources != null;

  static const _maxOpen = 16;

  RandomAccessFile file(int index) {
    var f = files.remove(index);
    if (f == null) {
      if (files.length >= _maxOpen) {
        files.remove(files.keys.first)!.closeSync();
      }
      f = sending
          ? File(open.sources![index]!).openSync()
          // Creates it when needed and does not empty it.
          : File('${open.partFolder}/$index').openSync(mode: FileMode.append);
    }
    return files[index] = f;
  }

  void release(int index) {
    try {
      files.remove(index)?.closeSync();
    } on FileSystemException {
      // Nothing more to do with it.
    }
    fds.remove(index);
  }

  void close() {
    for (final s in streams.values.toList()) {
      s.close();
    }
    streams.clear();
    for (final i in files.keys.toList()) {
      release(i);
    }
  }
}

class _Worker {
  _Worker(this.index, this.out);

  final int index;
  final SendPort out;
  final Map<int, _Session> sessions = {};

  /// Streams whose session has not been announced to us yet.
  final Set<_Greeter> waiting = {};

  void stop() {
    for (final s in sessions.values) {
      s.close();
    }
    for (final w in waiting.toList()) {
      w.drop();
    }
  }

  void handle(ToWorker m) {
    switch (m) {
      case OpenSession():
        sessions[m.session] = _Session(m);
        for (final w in waiting.toList()) {
          w.tryMatch();
        }
      case DialStream():
        unawaited(_dial(m));
      case SendBlocks():
        final s = sessions[m.session]?.streams[m.stream];
        if (s is _Sender) s.enqueue(m.blocks);
      case Hold():
        final s = sessions[m.session];
        if (s == null) return;
        s.held = m.held;
        if (!m.held) {
          for (final x in s.streams.values.toList()) {
            x.proceed();
          }
        }
      case SourceFd():
        sessions[m.session]?.fds[m.file] = m.fd;
      case ReleaseFile():
        sessions[m.session]?.release(m.file);
        out.send(FileReleased(m.session, m.file));
      case CloseSession():
        sessions.remove(m.session)?.close();
        out.send(SessionClosed(m.session));
      case StopWorker():
        break;
    }
  }

  Future<void> _dial(DialStream m) async {
    try {
      final socket = await RawSocket.connect(
        m.host,
        m.port,
        timeout: const Duration(seconds: 5),
      );
      final s = sessions[m.session];
      if (s == null) {
        await socket.close();
        return;
      }
      final hello = Uint8List(_helloLength)
        ..setAll(0, _magic)
        ..setAll(5, s.open.token);
      ByteData.sublistView(hello).setUint16(21, m.stream);
      // A new socket always has room for 23 bytes.
      if (socket.write(hello) != hello.length) {
        throw const SocketException('short write');
      }
      _begin(s, m.stream, socket);
    } on SocketException {
      out.send(StreamDown(m.session, m.stream));
    }
  }

  void accept(RawSocket socket) {
    if (waiting.length >= 64) {
      unawaited(socket.close());
      return;
    }
    waiting.add(_Greeter(this, socket));
  }

  void _begin(
    _Session s,
    int stream,
    RawSocket socket, [
    StreamSubscription<RawSocketEvent>? events,
  ]) {
    s.streams.remove(stream)?.close();
    final x = s.sending
        ? _Sender(this, s, stream, socket)
        : _Receiver(this, s, stream, socket);
    s.streams[stream] = x;
    x.start(events);
    out.send(StreamUp(s.open.session, index, stream));
  }

  void ended(_Session s, _Stream x) {
    if (!identical(s.streams[x.index], x)) return;
    s.streams.remove(x.index);
    out.send(StreamDown(s.open.session, x.index));
  }
}

/// Reads the first 23 bytes of an incoming stream and finds its session.
class _Greeter {
  _Greeter(this.worker, this.socket) {
    _limit = Timer(const Duration(seconds: 6), drop);
    _events = socket.listen(
      (e) {
        if (e == RawSocketEvent.read) _read();
        if (e == RawSocketEvent.readClosed || e == RawSocketEvent.closed) {
          drop();
        }
      },
      onError: (Object _) => drop(),
      onDone: drop,
    );
  }

  final _Worker worker;
  final RawSocket socket;
  late final StreamSubscription<RawSocketEvent> _events;
  late final Timer _limit;
  final _bytes = BytesBuilder(copy: false);
  bool _done = false;

  void _read() {
    while (_bytes.length < _helloLength) {
      final b = socket.read(_helloLength - _bytes.length);
      if (b == null) return;
      _bytes.add(b);
    }
    // Later bytes stay in the system's buffer until the session is known.
    socket.readEventsEnabled = false;
    tryMatch();
  }

  void tryMatch() {
    if (_done || _bytes.length < _helloLength) return;
    final hello = _bytes.toBytes();
    if (!sameBytes(Uint8List.sublistView(hello, 0, 5), _magic)) return drop();
    final token = Uint8List.sublistView(hello, 5, 21);
    for (final s in worker.sessions.values) {
      if (!sameBytes(token, s.open.token)) continue;
      _done = true;
      _limit.cancel();
      worker.waiting.remove(this);
      worker._begin(
        s,
        ByteData.sublistView(hello).getUint16(21),
        socket,
        _events,
      );
      return;
    }
  }

  void drop() {
    if (_done) return;
    _done = true;
    _limit.cancel();
    worker.waiting.remove(this);
    unawaited(_events.cancel());
    unawaited(socket.close());
  }
}

abstract class _Stream {
  _Stream(this.worker, this.session, this.index, this.socket);

  final _Worker worker;
  final _Session session;
  final int index;
  final RawSocket socket;
  StreamSubscription<RawSocketEvent>? _events;
  bool closed = false;

  int get sid => session.open.session;

  void start(StreamSubscription<RawSocketEvent>? events) {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } on SocketException {
      // Only an optimisation.
    }
    if (events != null) {
      _events = events
        ..onData(_onEvent)
        ..onError((Object _) => end())
        ..onDone(end);
    } else {
      _events = socket.listen(
        _onEvent,
        onError: (Object _) => end(),
        onDone: end,
      );
    }
    begin();
  }

  void _onEvent(RawSocketEvent e) {
    if (closed) return;
    try {
      onEvent(e);
    } on SocketException {
      end();
    }
  }

  void begin();

  /// The session is no longer held.
  void proceed();
  void onEvent(RawSocketEvent e);
  void free();

  Uint8List associated() {
    final b = Uint8List(18)..setAll(0, session.open.token);
    ByteData.sublistView(b).setUint16(16, index);
    return b;
  }

  /// The connection is over, for whatever reason.
  void end() {
    if (closed) return;
    close();
    worker.ended(session, this);
  }

  void close() {
    if (closed) return;
    closed = true;
    unawaited(_events?.cancel());
    unawaited(socket.close());
    free();
  }
}

/// `[pad 4][u32 length][header 24][data …][tag]`, so that data starts on a
/// 32-byte boundary and the whole record is encrypted and sent in place.
const _dataAt = 32;

class _Sender extends _Stream {
  _Sender(super.worker, super.session, super.index, super.socket);

  late final Pointer<Uint8> _memory = malloc<Uint8>(_dataAt + blockSize + 32);
  late final Uint8List _buffer = _memory.asTypedList(_dataAt + blockSize + 32);
  late final ByteData _fields = ByteData.sublistView(_buffer, 0, _dataAt);
  late final RecordCipher _cipher;

  /// `file, block` pairs, with -1 marking the end of a batch.
  final List<int> _queue = [];
  int _head = 0;
  int _at = 0;
  int _end = 0;
  bool _scheduled = false;

  @override
  void begin() {
    socket.readEventsEnabled = true; // To notice the other side leaving.
    final prefix = randomBytes(16);
    _cipher = RecordCipher(
      session.open.cipher,
      session.open.key,
      prefix,
      associated(),
    );
    _buffer.setAll(0, prefix);
    _end = 16;
    pump();
  }

  @override
  void proceed() => pump();

  void enqueue(Int32List blocks) {
    _queue
      ..addAll(blocks)
      ..add(-1);
    pump();
  }

  @override
  void onEvent(RawSocketEvent e) {
    if (e == RawSocketEvent.write) {
      pump();
    } else if (e == RawSocketEvent.read) {
      socket.read(); // Nothing is ever sent back on a data stream.
    } else {
      end();
    }
  }

  void pump() {
    if (closed || _scheduled) return;
    try {
      while (_at < _end) {
        final n = socket.write(_buffer, _at, _end - _at);
        if (n == 0) {
          socket.writeEventsEnabled = true;
          return;
        }
        _at += n;
      }
    } on SocketException {
      return end();
    }
    while (_head < _queue.length && _queue[_head] == -1) {
      _head++;
      worker.out.send(BatchSent(sid, index));
    }
    if (_head == _queue.length) {
      _queue.clear();
      _head = 0;
      return;
    }
    if (session.held) return;
    final file = _queue[_head++], block = _queue[_head++];
    if (!_load(file, block)) {
      _at = _end = 0;
    }
    // One block per turn, so that pausing and cancelling take effect at once
    // even when the socket never fills up.
    _scheduled = true;
    Timer.run(() {
      _scheduled = false;
      pump();
    });
  }

  bool _load(int file, int block) {
    if (session.failed.contains(file)) return false;
    final offset = block * blockSize;
    final rest = session.open.sizes[file] - offset;
    final length = rest < blockSize ? rest : blockSize;
    final data = Uint8List.sublistView(_buffer, _dataAt, _dataAt + length);
    try {
      final fd = session.fds[file];
      int got;
      if (fd != null) {
        got = readAt(fd, _memory + _dataAt, length, offset);
        if (got < 0) return _fail(file, Problem.sourceMissing, 'pread');
      } else {
        final f = session.file(file)..setPositionSync(offset);
        got = 0;
        while (got < length) {
          final n = f.readIntoSync(data, got, length);
          if (n <= 0) break;
          got += n;
        }
        if (session.open.sizes[file] <= blockSize) session.release(file);
      }
      if (got != length) return _fail(file, Problem.sourceChanged, 'short');
    } on FileSystemException catch (e) {
      return _fail(file, problemOf(e), '$e');
    }
    _fields
      ..setUint32(8, file)
      ..setUint32(12, length)
      ..setUint64(16, offset)
      ..setUint64(24, xxh64(data));
    final sealed = _cipher.seal(_memory + 8, _header + length);
    _fields.setUint32(4, sealed);
    _at = 4;
    _end = 8 + sealed;
    return true;
  }

  bool _fail(int file, Problem problem, String detail) {
    session.failed.add(file);
    session.release(file);
    worker.out.send(SourceFailed(sid, file, problem, detail));
    return false;
  }

  @override
  void free() {
    _cipher.dispose();
    malloc.free(_memory);
  }
}

class _Receiver extends _Stream {
  _Receiver(super.worker, super.session, super.index, super.socket);

  late final Pointer<Uint8> _memory = malloc<Uint8>(_dataAt + blockSize + 32);
  late final Uint8List _buffer = _memory.asTypedList(_dataAt + blockSize + 32);
  late final ByteData _fields = ByteData.sublistView(_buffer, 0, _dataAt);
  RecordCipher? _cipher;

  Uint8List _chunk = Uint8List(0);
  int _used = 0;

  // First the 16-byte prefix, then for each record 4 bytes and its body.
  int _fill = 0;
  int _target = 16;
  bool _inBody = false;
  bool _scheduled = false;
  bool _closing = false;
  final List<int> _written = [];

  static const _read = 256 << 10;

  @override
  void begin() {
    socket.readEventsEnabled = true;
    _drain();
  }

  @override
  void onEvent(RawSocketEvent e) {
    if (e == RawSocketEvent.readClosed || e == RawSocketEvent.closed) {
      _closing = true;
    }
    if (e != RawSocketEvent.write && !_scheduled) _drain();
  }

  @override
  void proceed() {
    if (!_scheduled) _onEvent(RawSocketEvent.read);
  }

  /// Handles about one block, then lets other messages in before the next.
  void _drain() {
    if (session.held) {
      // Megabytes may still be on their way. Leaving them unread makes a pause
      // stop at once, and TCP keeps them.
      socket.readEventsEnabled = false;
      return;
    }
    var budget = blockSize;
    while (budget > 0) {
      if (closed) return;
      if (_used == _chunk.length) {
        final next = socket.read(_read);
        if (next == null) {
          _report();
          if (_closing) return end();
          socket.readEventsEnabled = true;
          return;
        }
        _chunk = next;
        _used = 0;
      }
      final base = _inBody ? 8 : (_cipher == null ? 0 : 4);
      var n = _target - _fill;
      if (n > _chunk.length - _used) n = _chunk.length - _used;
      _buffer.setRange(base + _fill, base + _fill + n, _chunk, _used);
      _used += n;
      _fill += n;
      budget -= n + 256;
      if (_fill == _target && !_advance()) return end();
    }
    _report();
    socket.readEventsEnabled = false;
    _scheduled = true;
    Timer.run(() {
      _scheduled = false;
      if (!closed) _onEvent(RawSocketEvent.read);
    });
  }

  /// A whole piece has arrived. False when the stream cannot be trusted.
  bool _advance() {
    _fill = 0;
    if (_cipher == null) {
      _cipher = RecordCipher(
        session.open.cipher,
        session.open.key,
        Uint8List.fromList(Uint8List.sublistView(_buffer, 0, 16)),
        associated(),
      );
      _target = 4;
      return true;
    }
    if (!_inBody) {
      _target = _fields.getUint32(4);
      _inBody = true;
      final tag = session.open.cipher.tag;
      return _target > _header + tag && _target <= _header + blockSize + tag;
    }
    final plain = _cipher!.open(_memory + 8, _target);
    _inBody = false;
    _target = 4;
    if (plain < 0) return false;
    final file = _fields.getUint32(8);
    final length = _fields.getUint32(12);
    final offset = _fields.getUint64(16);
    final hash = _fields.getInt64(24);
    if (file >= session.open.sizes.length ||
        length != plain - _header ||
        offset < 0 ||
        offset & (blockSize - 1) != 0) {
      return false;
    }
    final rest = session.open.sizes[file] - offset;
    if (rest <= 0 || length != (rest < blockSize ? rest : blockSize)) {
      return false;
    }
    if (session.failed.contains(file)) return true;
    final block = offset ~/ blockSize;
    final data = Uint8List.sublistView(_buffer, _dataAt, _dataAt + length);
    if (xxh64(data) != hash) {
      worker.out.send(BlockBad(sid, file, block));
      return true;
    }
    try {
      session.file(file)
        ..setPositionSync(offset)
        ..writeFromSync(data);
      if (session.open.sizes[file] <= blockSize) session.release(file);
    } on FileSystemException catch (e) {
      session.failed.add(file);
      session.release(file);
      worker.out.send(WriteFailed(sid, file, problemOf(e), '$e'));
      return true;
    }
    _written
      ..add(file)
      ..add(block)
      ..add(hash);
    return true;
  }

  void _report() {
    if (_written.isEmpty) return;
    worker.out.send(BlocksWritten(sid, Int64List.fromList(_written)));
    _written.clear();
  }

  @override
  void free() {
    _report();
    _cipher?.dispose();
    malloc.free(_memory);
  }
}
