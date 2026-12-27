import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'blocks.dart';
import 'crypto.dart';
import 'engine.dart';
import 'journal.dart';
import 'link.dart';
import 'model.dart';
import 'paths.dart';
import 'transfer.dart';
import 'workers.dart';

/// Files coming from another device to this one.
class Incoming extends Transfer {
  Incoming(super.engine, super.id, {super.startedAt});

  @override
  bool get outgoing => false;

  bool _accepted = false;
  @override
  bool get agreed => _accepted;

  int _epoch = 0;
  Uint8List _key = Uint8List(0);
  int _attempt = 0;

  IncomingRecord? _record;
  Journal? _journal;

  /// Set after a restart, until the files on disk have been read back.
  bool _unverified = false;

  final Set<int> _sealed = {};
  final Set<int> _filing = {};
  final Runs _got = Runs();
  final List<int> _newlyFiled = [];
  final List<String> _saved = [];
  Timer? _reply;

  @override
  String? get folder => _record?.folder ?? engine.saveFolder;

  // ---- surviving a restart -------------------------------------------------

  static Incoming restore(Engine engine, IncomingRecord r) {
    final journal = readJournal(engine.inbox, r);
    final t = Incoming(engine, r.id, startedAt: r.startedAt)
      .._accepted = true
      .._record = r
      .._unverified = true
      ..peerId = r.peerId
      ..peerName = r.peerName
      ..peerOs = r.peerOs
      ..setFiles(r.files);
    // Shows roughly where it was; checked before it is relied on.
    for (final MapEntry(key: f, value: claimed) in journal.hashes.entries) {
      for (final b in claimed.keys) {
        t.blocks.add(f, b);
      }
    }
    t
      ..filed.addAll(journal.filed)
      ..dropped.addAll(journal.dropped)
      ..setState(TransferState.interrupted);
    return t;
  }

  // ---- being offered something ---------------------------------------------

  void onKnock() {
    if (state == TransferState.connecting) {
      setState(TransferState.confirming);
    }
  }

  @override
  void onLinkUp(Link link) {
    if (!_accepted || state.isFinal || state == TransferState.failed) return;
    // Asks for the offer again, in case the sender was restarted.
    link.send({'t': 'continue', 'id': id});
  }

  @override
  void onLinkDown() {
    if (!_accepted && !state.isFinal) {
      // Nothing was agreed, so there is nothing to come back to.
      return setState(TransferState.cancelled, Problem.connectionLost);
    }
    _reply?.cancel();
    _reply = null;
    super.onLinkDown();
  }

  void onOffer(Link link, Message m, {required bool welcome}) {
    final key = fromB64(m['key'], 32);
    final epoch = m['epoch'];
    final list = m['files'];
    if (key == null || epoch is! int || list is! List || list.isEmpty) return;
    final offered = <FileEntry>[];
    for (final f in list) {
      final e = FileEntry.fromJson(f);
      if (e == null) return;
      offered.add(e);
    }
    _key = key;
    _epoch = epoch;
    if (_accepted) {
      if (_same(offered)) return unawaited(_go(link));
      // Not what was agreed to: ask again, from nothing.
      _accepted = false;
      unawaited(forget());
      _record = null;
      _unverified = false;
      filed.clear();
      dropped.clear();
      _sealed.clear();
    }
    setFiles(offered);
    setState(TransferState.asking);
    if (welcome) unawaited(accept());
  }

  bool _same(List<FileEntry> other) {
    if (other.length != files.length) return false;
    for (var i = 0; i < files.length; i++) {
      if (files[i] != other[i]) return false;
    }
    return true;
  }

  Future<void> accept({bool always = false}) async {
    final link = this.link;
    if (state != TransferState.asking || link == null) return;
    final epoch = _epoch;
    // The person has compared the digits on both screens, or there were none.
    engine.pair(link, always: always ? true : null);
    link.settled = true;
    final folder = engine.saveFolder;
    final free = await _room(folder, totalBytes);
    if (state != TransferState.asking || epoch != _epoch) return;
    if (free != null) return _cannotStart(free.$1, free.$2);
    final record = IncomingRecord(
      id: id,
      peerId: peerId,
      peerName: peerName,
      peerOs: peerOs,
      folder: folder,
      files: files,
      names: planPaths(files.map((f) => f.path), folder),
      startedAt: startedAt,
    );
    try {
      Directory(record.partFolder).createSync(recursive: true);
      _journal = Journal.create(engine.inbox, record);
    } on FileSystemException catch (e) {
      return _cannotStart(problemOf(e), '$e');
    }
    _record = record;
    _accepted = true;
    await _go(link);
  }

  /// Still a question, but with the reason why the answer cannot be yes yet.
  void _cannotStart(Problem why, String detail) =>
      setState(TransferState.asking, why, detail);

  /// Null when [needed] more bytes fit in [folder].
  static Future<(Problem, String)?> _room(String folder, int needed) async {
    try {
      Directory(folder).createSync(recursive: true);
    } on FileSystemException catch (e) {
      final p = problemOf(e);
      return (p == Problem.sourceMissing ? Problem.noPermission : p, '$e');
    }
    final free = await freeSpace(folder);
    // Leaves a little, because a completely full disk breaks other things.
    if (free == null || needed + (16 << 20) <= free) return null;
    return (Problem.storageFull, '$needed/$free');
  }

  void decline() {
    if (_accepted || state.isFinal) return;
    link?.send({'t': 'decline', 'id': id});
    setState(TransferState.declined);
  }

  // ---- receiving -----------------------------------------------------------

  Future<void> _go(Link link) async {
    final attempt = ++_attempt;
    final record = _record!;
    await endSession();
    if (_unverified) {
      setState(TransferState.reconnecting);
      final journal = readJournal(engine.inbox, record);
      final checked = await verifyParts(record, journal);
      blocks = checked;
      _unverified = false;
    }
    final room = await _room(record.folder, totalBytes - blocks.heldBytes);
    if (attempt != _attempt || link.closed || state.isFinal) return;
    if (room != null) return halt(room.$1, room.$2);
    try {
      Directory(record.partFolder).createSync(recursive: true);
      _journal ??= Journal.reopen(engine.inbox, id);
    } on FileSystemException catch (e) {
      return halt(problemOf(e), '$e');
    }
    _sealed.clear();
    _filing.clear();
    _got.take();
    _newlyFiled.clear();
    pausedThere = false;
    final token = randomBytes(16);
    session = engine.openSession(
      this,
      link: link,
      token: token,
      key: _key,
      sizes: [for (final f in files) f.size],
      partFolder: record.partFolder,
    );
    link.send({
      't': 'accept',
      'id': id,
      'epoch': _epoch,
      'token': base64.encode(token),
      'have': blocks.toRuns(),
      'filed': filed.toList(),
    });
    for (final MapEntry(key: file, value: why) in dropped.entries) {
      link.send({'t': 'drop', 'id': id, 'file': file, 'code': why.name});
    }
    nowMoving();
    session!.open();
    _checkDone();
  }

  @override
  void onWorker(FromWorker m) {
    switch (m) {
      case BlocksWritten():
        link?.heard();
        for (var i = 0; i < m.blocks.length; i += 3) {
          final f = m.blocks[i], b = m.blocks[i + 1];
          // Reported again even when it was held, or the sender would wait.
          _got.add(f, b);
          if (dropped.containsKey(f) || !blocks.add(f, b)) continue;
          _journal?.block(f, b, m.blocks[i + 2]);
          fileChanged(f);
        }
        _replySoon();
      case BlockBad():
        link?.send({'t': 'again', 'id': id, 'file': m.file, 'block': m.block});
      case WriteFailed():
        if (m.problem == Problem.fileTooLarge) {
          _drop(m.file, m.problem);
        } else {
          halt(m.problem, m.detail);
        }
      default:
        break;
    }
  }

  /// Answers are collected for a moment, so that thousands of small files do
  /// not become thousands of messages.
  void _replySoon() =>
      _reply ??= Timer(const Duration(milliseconds: 30), _sendReplies);

  void _sendReplies() {
    _reply = null;
    final link = this.link;
    try {
      // On disk first, then promised.
      _journal?.flush();
    } on FileSystemException catch (e) {
      return halt(problemOf(e), '$e');
    }
    if (link == null || session == null) return;
    if (!_got.isEmpty) link.send({'t': 'got', 'id': id, 'b': _got.take()});
    if (_newlyFiled.isNotEmpty) {
      link.send({'t': 'filed', 'id': id, 'files': List.of(_newlyFiled)});
      _newlyFiled.clear();
    }
    if (_saved.isNotEmpty) {
      engine.saved(List.of(_saved));
      _saved.clear();
    }
  }

  @override
  void onMessage(Link link, Message m) {
    switch (m['t']) {
      case 'seal':
        if (session == null) return;
        for (final f in m['files'] as List? ?? const []) {
          if (f is! int || f < 0 || f >= files.length) continue;
          if (_sealed.add(f)) unawaited(_file(f));
        }
      case 'drop':
        final f = m['file'];
        if (f is int && f >= 0 && f < files.length) {
          _drop(f, Problem.parse(m['code']), tell: false);
        }
    }
  }

  /// Gives a finished file its real name.
  Future<void> _file(int f) async {
    if (filed.contains(f) || dropped.containsKey(f)) return _checkDone();
    if (!blocks.isWhole(f) || !_filing.add(f)) return;
    final attempt = _attempt;
    final record = _record!;
    final entry = files[f];
    // Windows cannot rename a file that is still open somewhere.
    if (entry.blocks > 1) await session?.release(f);
    if (attempt != _attempt || state.isFinal) return;
    final String path;
    try {
      path = _place(record, f, entry);
    } on FileSystemException catch (e) {
      if (e.osError?.errorCode == 2 && !Platform.isWindows) {
        // Someone emptied our folder: get this file again.
        blocks.removeFile(f);
        return halt(Problem.corrupted, '$e');
      }
      return halt(problemOf(e), '$e');
    }
    filed.add(f);
    _journal?.filed(f);
    _newlyFiled.add(f);
    _saved.add(path);
    fileChanged(f, savedAs: path);
    _replySoon();
    _checkDone();
  }

  String _place(IncomingRecord record, int f, FileEntry entry) {
    final name = putFree(
      record.names[f],
      (n) =>
          FileSystemEntity.typeSync(
            '${record.folder}/$n',
            followLinks: false,
          ) !=
          FileSystemEntityType.notFound,
      (n) {
        final file = File('${record.folder}/$n');
        if (n.contains('/')) file.parent.createSync(recursive: true);
        if (entry.size == 0) {
          file.createSync(exclusive: true);
        } else {
          File('${record.partFolder}/$f').renameSync(file.path);
        }
      },
    );
    final path = '${record.folder}/$name';
    if (entry.modified > 0) {
      try {
        File(path).setLastModifiedSync(
          DateTime.fromMillisecondsSinceEpoch(entry.modified),
        );
      } on Object {
        // Some storage refuses, and a date can be out of range. The content
        // is what matters.
      }
    }
    return path;
  }

  void _drop(int f, Problem why, {bool tell = true}) {
    if (dropped.containsKey(f) || filed.contains(f)) return;
    dropped[f] = why;
    _journal?.dropped(f, why);
    if (tell) {
      link?.send({'t': 'drop', 'id': id, 'file': f, 'code': why.name});
    }
    fileChanged(f);
    _checkDone();
  }

  void _checkDone() {
    if (session == null || filed.length + dropped.length < files.length) return;
    _reply?.cancel();
    _sendReplies();
    link?.send({'t': 'done', 'id': id});
    engine.finished(id, peerId);
    unawaited(endSession());
    final nothing = filed.isEmpty;
    setState(
      nothing ? TransferState.failed : TransferState.completed,
      nothing ? dropped.values.first : null,
    );
    unawaited(forget());
  }

  // ---- ending --------------------------------------------------------------

  @override
  void halted(Problem why, [String? more]) {
    _attempt++;
    _reply?.cancel();
    _reply = null;
    super.halted(why, more);
  }

  @override
  void retry() {
    if (!_accepted) return;
    setState(TransferState.reconnecting);
    final link = this.link;
    link != null
        ? link.send({'t': 'continue', 'id': id})
        : engine.keepTrying(peerId, now: true);
  }

  @override
  void cancel() {
    if (state.isFinal) return;
    if (!_accepted) return decline();
    link?.send({'t': 'cancel', 'id': id});
    cancelled(null);
  }

  void cancelled(Problem? why) {
    if (state.isFinal) return;
    _attempt++;
    _reply?.cancel();
    _reply = null;
    unawaited(endSession());
    setState(TransferState.cancelled, why);
    unawaited(forget());
  }

  @override
  Future<void> forget() async {
    _journal?.deleteAll();
    _journal = null;
    Journal.delete(engine.inbox, id);
    final record = _record;
    if (record == null) return;
    await engine.settled();
    try {
      await Directory(record.partFolder).delete(recursive: true);
      // Goes too when this was the last transfer using it.
      await Directory('${record.folder}/$partsName').delete();
    } on FileSystemException {
      // Still used by another transfer, or already gone.
    }
  }

  @override
  void suspend() {
    _reply?.cancel();
    _journal?.close();
    _journal = null;
    super.suspend();
  }
}
