import 'dart:async';

import 'blocks.dart';
import 'engine.dart';
import 'link.dart';
import 'model.dart';
import 'session.dart';
import 'workers.dart';

/// What sending and receiving have in common: state, progress, speed, pausing,
/// losing the link and finding it again.
abstract class Transfer {
  Transfer(this.engine, this.id, {DateTime? startedAt})
    : startedAt = startedAt ?? DateTime.now();

  final Engine engine;
  final String id;
  final DateTime startedAt;

  bool get outgoing;

  String peerId = '';
  String peerName = '';
  String peerOs = '';

  List<FileEntry> files = const [];
  Blocks blocks = Blocks(const []);
  int totalBytes = 0;

  TransferState _state = TransferState.connecting;
  Problem? problem;
  String? detail;
  bool pausedHere = false;
  bool pausedThere = false;
  Session? session;

  /// Finished files: saved by the receiver.
  final Set<int> filed = {};

  /// Files left out, and why.
  final Map<int, Problem> dropped = {};

  TransferState get state => _state;
  Link? get link => engine.linkTo(peerId);
  String? get folder => null;
  bool get viaBrowser => false;

  /// True once both people have agreed, so a new link may simply carry on.
  bool get agreed;

  void setState(TransferState s, [Problem? why, String? more]) {
    if (_state == TransferState.active) _stopMeasuring();
    _state = s;
    problem = why;
    detail = more;
    if (s == TransferState.active) _startMeasuring();
    engine.changed(this, now: true);
  }

  void setFiles(List<FileEntry> list) {
    files = list;
    blocks = Blocks(list);
    totalBytes = list.fold(0, (n, f) => n + f.size);
    engine.listed(this);
  }

  // ---- the link comes and goes ---------------------------------------------

  void onLinkUp(Link link);

  void onLinkDown() {
    unawaited(endSession());
    if (!state.isLive) return;
    pausedThere = false;
    setState(TransferState.reconnecting);
  }

  /// We have tried for long enough.
  void giveUp() {
    if (state == TransferState.reconnecting) {
      setState(TransferState.interrupted, Problem.connectionLost);
    }
  }

  void onMessage(Link link, Message m);

  Future<void> endSession() {
    final s = session;
    session = null;
    if (s == null) return Future.value();
    engine.sessions.remove(s.number);
    return engine.closing(s);
  }

  // ---- data ----------------------------------------------------------------

  void onStream(int stream, bool up) {}

  void onWorker(FromWorker m);

  void onBlocked() => halt(Problem.dataBlocked);

  /// Stops here, keeps everything, and tells the other side why.
  void halt(Problem why, [String? more]) {
    link?.send({'t': 'halt', 'id': id, 'code': why.name});
    halted(why, more);
  }

  void halted(Problem why, [String? more]) {
    unawaited(endSession());
    setState(TransferState.failed, why, more);
  }

  // ---- what the person here asks for ---------------------------------------

  void pause() {
    if (pausedHere || !state.isLive) return;
    pausedHere = true;
    link?.send({'t': 'pause', 'id': id});
    _pauseChanged();
  }

  void resume() {
    if (pausedHere) {
      pausedHere = false;
      link?.send({'t': 'resume', 'id': id});
      _pauseChanged();
    } else if (state == TransferState.failed ||
        state == TransferState.interrupted ||
        state == TransferState.reconnecting) {
      retry();
    }
  }

  void retry();

  void cancel();

  void onPause(bool paused) {
    pausedThere = paused;
    _pauseChanged();
  }

  void _pauseChanged() {
    if (session == null) return engine.changed(this, now: true);
    final paused = pausedHere || pausedThere;
    session!.hold(paused);
    setState(paused ? TransferState.paused : TransferState.active);
    if (!paused) onContinued();
  }

  void onContinued() {}

  /// Goes to active, or to paused if someone paused while we were away.
  void nowMoving() {
    if (pausedHere) link?.send({'t': 'pause', 'id': id});
    if (pausedHere || pausedThere) {
      session?.hold(true);
      setState(TransferState.paused);
    } else {
      setState(TransferState.active);
    }
  }

  // ---- progress ------------------------------------------------------------

  final Map<int, FileChange> _changes = {};

  void fileChanged(int file, {String? savedAs}) {
    final why = dropped[file];
    _changes[file] = FileChange(
      file,
      why != null ? 0 : blocks.heldIn(file),
      why != null
          ? FileStatus.skipped
          : filed.contains(file)
          ? FileStatus.done
          : FileStatus.moving,
      savedAs: savedAs,
      problem: why,
    );
    engine.changed(this);
  }

  List<FileChange> takeChanges() {
    final c = _changes.values.toList();
    _changes.clear();
    return c;
  }

  int get droppedBytes => dropped.keys.fold(0, (n, f) => n + files[f].size);

  int get doneBytes {
    var n = blocks.heldBytes;
    for (final f in dropped.keys) {
      n -= blocks.heldIn(f);
    }
    return n;
  }

  // `speed` is what a person wants to see now; `averageSpeed` covers only the
  // time data was moving, not pauses or a lost link.
  double _speed = 0;
  int _lastBytes = 0;
  int _startBytes = 0;
  int _movedBytes = 0;
  final _sample = Stopwatch();
  final _moving = Stopwatch();

  void _startMeasuring() {
    _speed = 0;
    _startBytes = _lastBytes = doneBytes;
    _sample
      ..reset()
      ..start();
    _moving.start();
  }

  void _stopMeasuring() {
    _speed = 0;
    _moving.stop();
    _movedBytes += doneBytes - _startBytes;
    _startBytes = doneBytes;
  }

  /// Called about five times a second.
  void measure() {
    if (state != TransferState.active) return;
    final seconds = _sample.elapsedMicroseconds / 1e6;
    if (seconds < 0.25) return;
    final now = doneBytes;
    final rate = (now - _lastBytes) / seconds;
    // Follows a real change within about two seconds and ignores jitter.
    final weight = _speed == 0 ? 1.0 : (seconds / 1.5).clamp(0.0, 1.0);
    _speed += (rate - _speed) * weight;
    _lastBytes = now;
    _sample.reset();
    engine.changed(this);
  }

  TransferView view() {
    final total = totalBytes - droppedBytes;
    final done = doneBytes;
    final elapsed = _moving.elapsedMicroseconds / 1e6;
    final moved =
        _movedBytes + (state == TransferState.active ? done - _startBytes : 0);
    return TransferView(
      id: id,
      outgoing: outgoing,
      peerId: peerId,
      peerName: peerName,
      peerOs: peerOs,
      state: state,
      fileCount: files.length,
      totalBytes: total,
      doneBytes: done,
      doneFiles: filed.length,
      skippedFiles: dropped.length,
      startedAt: startedAt,
      speed: _speed,
      averageSpeed: elapsed > 0 ? moved / elapsed : 0,
      secondsLeft: state == TransferState.active && _speed > 1024
          ? ((total - done) / _speed).ceil()
          : null,
      code: switch (state) {
        TransferState.confirming ||
        TransferState.waiting ||
        TransferState.asking => (link?.settled ?? true) ? null : link!.code,
        _ => null,
      },
      pausedByPeer: pausedThere,
      peerAccepted: agreed,
      problem: problem,
      detail: detail,
      folder: folder,
      picture: blocks.picture(),
      viaBrowser: viaBrowser,
    );
  }

  /// Removes everything kept on disk about this transfer.
  Future<void> forget();

  /// The engine is stopping; keep what is needed to carry on later.
  void suspend() => unawaited(endSession());
}
