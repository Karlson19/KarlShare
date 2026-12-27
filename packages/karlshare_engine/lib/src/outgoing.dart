import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'blocks.dart';
import 'crypto.dart';
import 'engine.dart';
import 'identity.dart';
import 'link.dart';
import 'model.dart';
import 'posix.dart';
import 'transfer.dart';
import 'workers.dart';

/// Files going from here to another device.
class Outgoing extends Transfer {
  Outgoing(super.engine, super.id, this._wanted, {super.startedAt});

  /// What the person picked; folders are opened up into [_sources].
  final List<SourceItem> _wanted;
  List<SourceItem> _sources = const [];

  @override
  bool get outgoing => true;

  bool _agreed = false;
  @override
  bool get agreed => _agreed;

  bool _ready = false;
  Target? _target;
  int _epoch = 0;
  Uint8List _key = Uint8List(0);
  Link? _offeredOn;

  // Which blocks to send next.
  int _cursor = 0;
  final Queue<int> _again = Queue();
  final Map<int, _Load> _loads = {};
  final Map<int, int> _retries = {};
  int _fruitless = 0;

  final Set<int> _sealed = {};

  // Android content URIs.
  final Map<int, int> _fds = {};
  final Set<int> _opening = {};

  File get _file => File('${engine.outbox.path}/$id.json');

  // ---- starting ------------------------------------------------------------

  Future<void> begin(Target target) async {
    _target = target;
    setState(TransferState.connecting);
    final reading = _readSources();
    // Both take time and neither needs the other.
    final Link link;
    try {
      link = await engine.reach(target);
    } on LinkFailure catch (e) {
      await reading;
      if (state == TransferState.connecting) {
        setState(TransferState.failed, e.problem, e.detail);
      }
      return;
    }
    await reading;
    if (state != TransferState.connecting) return;
    peerId = link.peerId;
    peerName = link.peerName;
    peerOs = link.peerOs;
    if (dropped.length == files.length) {
      return setState(TransferState.failed, Problem.sourceMissing);
    }
    _ready = true;
    _save();
    final current = this.link;
    if (current == null) return onLinkDown();
    onLinkUp(current);
  }

  Future<void> _readSources() async {
    final entries = <FileEntry>[];
    final sources = <SourceItem>[];
    dropped.clear();
    Future<void> add(String path, String name, {bool picked = false}) async {
      final s = await FileStat.stat(path);
      if (s.type != FileSystemEntityType.file) {
        if (!picked) return;
        // Someone chose this one, so say that it did not go.
        dropped[entries.length] = Problem.sourceMissing;
        entries.add(FileEntry(name, 0, 0));
        sources.add(SourceItem(location: path, name: name, size: 0));
        return;
      }
      final modified = s.modified.millisecondsSinceEpoch;
      entries.add(FileEntry(name, s.size, modified));
      sources.add(
        SourceItem(
          location: path,
          name: name,
          size: s.size,
          modified: modified,
        ),
      );
    }

    for (final item in _wanted) {
      if (item.isUri) {
        final known = item.size >= 0;
        if (!known) dropped[entries.length] = Problem.sourceMissing;
        entries.add(FileEntry(item.name, known ? item.size : 0, item.modified));
        sources.add(item);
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
    _sources = sources;
    setFiles(entries);
  }

  // ---- surviving a restart -------------------------------------------------

  void _save() {
    engine.outbox.createSync(recursive: true);
    writeWhole(
      _file,
      jsonEncode({
        'id': id,
        'peer': [peerId, peerName, peerOs],
        'agreed': _agreed,
        'started': startedAt.millisecondsSinceEpoch,
        'items': _sources,
      }),
    );
  }

  static Outgoing? load(Engine engine, File file) {
    try {
      final j = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final items = [
        for (final i in j['items'] as List)
          SourceItem.fromJson(i as Map<String, dynamic>),
      ];
      final t =
          Outgoing(
              engine,
              j['id'] as String,
              items,
              startedAt: DateTime.fromMillisecondsSinceEpoch(
                j['started'] as int,
              ),
            )
            .._agreed = j['agreed'] == true
            .._ready = true
            .._sources = items;
      final peer = j['peer'] as List;
      t
        ..peerId = peer[0] as String
        ..peerName = peer[1] as String
        ..peerOs = peer[2] as String
        ..setFiles([
          for (final i in items) FileEntry(i.name, i.size, i.modified),
        ])
        ..setState(TransferState.interrupted);
      return t;
    } on Object {
      return null; // Damaged: there is nothing to carry on with.
    }
  }

  // ---- offering ------------------------------------------------------------

  @override
  void onLinkUp(Link link) {
    if (!_ready || state.isFinal || state == TransferState.failed) return;
    // Restored after a restart: the other device asks for it, or the person
    // here presses resume.
    if (state == TransferState.interrupted) return;
    _offer(link);
  }

  void _offer(Link link) {
    if (link.code != null && !link.confirmed) {
      link.send({'t': 'knock', 'id': id});
      return setState(TransferState.confirming);
    }
    unawaited(endSession());
    _offeredOn = link;
    _epoch++;
    _key = randomBytes(32);
    link.send({
      't': 'offer',
      'id': id,
      'epoch': _epoch,
      'key': base64.encode(_key),
      'files': files,
    });
    setState(_agreed ? TransferState.reconnecting : TransferState.waiting);
  }

  void confirm(bool matches) {
    final link = this.link;
    if (state != TransferState.confirming || link == null) return;
    if (matches) {
      engine.pair(link);
      _offer(link);
    } else {
      engine.distrust(link);
      _end(TransferState.cancelled, Problem.codeMismatch);
    }
  }

  @override
  void onMessage(Link link, Message m) {
    switch (m['t']) {
      case 'accept':
        _onAccept(link, m);
      case 'decline':
        if (state.isFinal) return;
        final why = m['code'] == null ? null : Problem.parse(m['code']);
        unawaited(endSession());
        _end(TransferState.declined, why);
      case 'continue':
        final busy =
            _offeredOn == link &&
            (state == TransferState.waiting ||
                state == TransferState.active ||
                state == TransferState.paused ||
                state == TransferState.reconnecting);
        if (busy || state.isFinal || !_ready) return;
        _offer(link);
      case 'got':
        _onGot(m);
      case 'again':
        _onAgain(m);
      case 'filed':
        _onFiled(m);
      case 'drop':
        final f = m['file'];
        if (f is int && f >= 0 && f < files.length) {
          _drop(f, Problem.parse(m['code']), tell: false);
        }
      case 'done':
        if (state.isFinal) return;
        unawaited(endSession());
        filed.addAll([
          for (var i = 0; i < files.length; i++)
            if (!dropped.containsKey(i)) i,
        ]);
        _finish();
    }
  }

  void _onAccept(Link link, Message m) {
    if (m['epoch'] != _epoch || _offeredOn != link || state.isFinal) return;
    link.settled = true;
    final token = fromB64(m['token'], 16);
    if (token == null) return;
    // The receiver knows better than we do what it has.
    blocks = Blocks(files);
    filed.clear();
    _sealed.clear();
    _again.clear();
    _loads.clear();
    _retries.clear();
    _cursor = 0;
    _fruitless = 0;
    for (final f in m['filed'] as List? ?? const []) {
      if (f is int && f >= 0 && f < files.length) {
        filed.add(f);
        _sealed.add(f);
      }
    }
    for (final (f, b) in blocks.parseRuns(m['have'] ?? const <Object>[])) {
      blocks.add(f, b);
    }
    for (final f in filed) {
      for (var b = 0; b < blocks.count(f); b++) {
        blocks.add(f, b);
      }
    }
    if (!_agreed) {
      _agreed = true;
      _save();
    }
    pausedThere = false;
    session = engine.openSession(
      this,
      link: link,
      token: token,
      key: _key,
      sizes: [for (final f in files) f.size],
      sources: [for (final s in _sources) s.isUri ? null : s.location],
    );
    for (final MapEntry(key: file, value: fd) in _fds.entries) {
      session!.giveFd(file, fd);
    }
    for (final MapEntry(key: file, value: why) in dropped.entries) {
      link.send({'t': 'drop', 'id': id, 'file': file, 'code': why.name});
    }
    for (var f = 0; f < files.length; f++) {
      if (filed.contains(f) || dropped.containsKey(f) || blocks.heldIn(f) > 0) {
        fileChanged(f);
      }
    }
    nowMoving();
    _seal([
      for (var f = 0; f < files.length; f++)
        if (blocks.isWhole(f)) f,
    ]);
    session!.open();
  }

  // ---- sending -------------------------------------------------------------

  @override
  void onStream(int stream, bool up) {
    if (up) {
      _loads[stream] = _Load();
      _pump();
      return;
    }
    final lost = _loads.remove(stream);
    if (lost == null) return;
    for (final n in lost.blocks) {
      if (!blocks.has(n)) _again.add(n);
    }
    // Something between the devices changes every record: carrying on would
    // never end.
    if (++_fruitless > 60) return halt(Problem.corrupted);
    _pump();
  }

  @override
  void onContinued() => _pump();

  void _pump() {
    final s = session;
    if (s == null || pausedHere || pausedThere) return;
    for (var again = true; again;) {
      again = false;
      // One batch each in turn, so that all streams finish together.
      for (final MapEntry(key: stream, value: load) in _loads.entries) {
        if (load.batches >= 2) continue;
        final batch = _nextBatch();
        if (batch.isEmpty) return;
        load
          ..batches += 1
          ..prune(blocks)
          ..blocks.addAll(batch);
        final message = Int32List(batch.length * 2);
        for (var i = 0; i < batch.length; i++) {
          final file = blocks.fileOf(batch[i]);
          message[i * 2] = file;
          message[i * 2 + 1] = blocks.blockIn(file, batch[i]);
        }
        s.send(stream, message);
        again = true;
      }
    }
  }

  /// Up to 8 MiB or 32 small files; less near the end, so that no stream is
  /// left with a long queue while the others have nothing to do.
  List<int> _nextBatch() {
    final left = blocks.length - _cursor;
    final limit = (left ~/ (_loads.length * 4)).clamp(1, 8) * blockSize;
    final batch = <int>[];
    var bytes = 0;
    while (batch.length < 32 && bytes < limit) {
      final n = _nextBlock();
      if (n == null) break;
      final file = blocks.fileOf(n);
      bytes += blocks.sizeOf(file, blocks.blockIn(file, n));
      batch.add(n);
    }
    return batch;
  }

  int? _nextBlock() {
    while (_again.isNotEmpty) {
      final n = _again.first;
      final file = blocks.fileOf(n);
      if (blocks.has(n) || dropped.containsKey(file)) {
        _again.removeFirst();
        continue;
      }
      if (!_isOpen(file)) return null;
      return _again.removeFirst();
    }
    while (_cursor < blocks.length) {
      final file = blocks.fileOf(_cursor);
      if (blocks.has(_cursor)) {
        _cursor++;
      } else if (dropped.containsKey(file)) {
        _cursor = blocks.number(file, 0) + blocks.count(file);
      } else {
        return _isOpen(file) ? _cursor++ : null;
      }
    }
    return null;
  }

  /// True when workers can read [file]. Otherwise asks Android to open it and
  /// a few after it; [_pump] runs again when it answers.
  bool _isOpen(int file) {
    if (!_sources[file].isUri || _fds.containsKey(file)) return true;
    for (var f = file; f < files.length && f < file + 16; f++) {
      if (!_sources[f].isUri ||
          _fds.containsKey(f) ||
          blocks.isWhole(f) ||
          dropped.containsKey(f) ||
          !_opening.add(f)) {
        continue;
      }
      engine.openUri(_sources[f].location, (fd, problem) {
        _opening.remove(f);
        if (state.isFinal || dropped.containsKey(f)) {
          if (fd != null) closeFd(fd);
          return;
        }
        if (fd == null) {
          _drop(f, problem ?? Problem.sourceMissing);
        } else {
          _fds[f] = fd;
          session?.giveFd(f, fd);
        }
        _pump();
      });
    }
    return false;
  }

  void _closeSource(int file) {
    final fd = _fds.remove(file);
    if (fd == null) return;
    final s = session;
    unawaited((s?.release(file) ?? Future.value()).then((_) => closeFd(fd)));
  }

  @override
  void onWorker(FromWorker m) {
    switch (m) {
      case BatchSent():
        final load = _loads[m.stream];
        if (load == null) return;
        load.batches--;
        _pump();
      case SourceFailed():
        _drop(m.file, m.problem);
      default:
        break;
    }
  }

  // ---- what the receiver says ----------------------------------------------

  void _onGot(Message m) {
    if (session == null) return;
    final whole = <int>[];
    for (final (f, b) in blocks.parseRuns(m['b'])) {
      if (!blocks.add(f, b)) continue;
      _fruitless = 0;
      if (blocks.isWhole(f)) whole.add(f);
      fileChanged(f);
    }
    _seal(whole);
  }

  /// Every block of these files has arrived. If a file changed while it was
  /// being read, the copy is a mixture of old and new, so check before saying
  /// that it is good.
  void _seal(List<int> whole) {
    final good = <int>[];
    for (final f in whole) {
      if (dropped.containsKey(f) || !_sealed.add(f)) continue;
      final s = _sources[f];
      if (!s.isUri) {
        final now = FileStat.statSync(s.location);
        if (now.type == FileSystemEntityType.notFound) {
          _drop(f, Problem.sourceMissing);
          continue;
        }
        if (now.size != s.size ||
            now.modified.millisecondsSinceEpoch != s.modified) {
          _drop(f, Problem.sourceChanged);
          continue;
        }
      }
      _closeSource(f);
      good.add(f);
    }
    if (good.isNotEmpty) link?.send({'t': 'seal', 'id': id, 'files': good});
  }

  void _onAgain(Message m) {
    final f = m['file'], b = m['block'];
    if (f is! int || b is! int || f < 0 || f >= files.length) return;
    if (b < 0 || b >= blocks.count(f)) return;
    final n = blocks.number(f, b);
    if (_retries.update(n, (v) => v + 1, ifAbsent: () => 1) > 3) {
      return _drop(f, Problem.corrupted);
    }
    _again.add(n);
    _pump();
  }

  void _onFiled(Message m) {
    for (final f in m['files'] as List? ?? const []) {
      if (f is int && f >= 0 && f < files.length && filed.add(f)) {
        fileChanged(f);
      }
    }
  }

  /// Leaves one file out and carries on with the rest.
  void _drop(int file, Problem why, {bool tell = true}) {
    if (dropped.containsKey(file) || filed.contains(file)) return;
    dropped[file] = why;
    if (tell) {
      link?.send({'t': 'drop', 'id': id, 'file': file, 'code': why.name});
    }
    _closeSource(file);
    fileChanged(file);
    _pump();
  }

  // ---- ending --------------------------------------------------------------

  void _finish() {
    final nothing = filed.isEmpty && dropped.isNotEmpty;
    for (final f in filed) {
      fileChanged(f);
    }
    _end(
      nothing ? TransferState.failed : TransferState.completed,
      nothing ? dropped.values.first : null,
    );
  }

  void _end(TransferState s, [Problem? why]) {
    setState(s, why);
    unawaited(forget());
  }

  @override
  void retry() {
    if (!_ready) return unawaited(begin(_target!));
    setState(TransferState.reconnecting);
    final link = this.link;
    link != null ? _offer(link) : engine.keepTrying(peerId, now: true);
  }

  @override
  void cancel() {
    if (state.isFinal) return;
    link?.send({'t': 'cancel', 'id': id});
    unawaited(endSession());
    _end(TransferState.cancelled);
  }

  /// The other side cancelled, or no longer has it.
  void cancelled(Problem? why) {
    if (state.isFinal) return;
    unawaited(endSession());
    _end(TransferState.cancelled, why);
  }

  @override
  Future<void> forget() async {
    try {
      _file.deleteSync();
    } on FileSystemException {
      // Was never saved.
    }
    final fds = _fds.values.toList();
    _fds.clear();
    await engine.settled();
    fds.forEach(closeFd);
  }
}

class _Load {
  /// Batches given to the stream that have not left for the socket.
  int batches = 0;

  /// Everything given to it that may not have arrived.
  final List<int> blocks = [];

  void prune(Blocks held) {
    if (blocks.length > 64) blocks.removeWhere(held.has);
  }
}
