import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'engine.dart';
import 'journal.dart';
import 'link.dart';
import 'model.dart';
import 'paths.dart';
import 'place.dart';
import 'sources.dart';
import 'transfer.dart';
import 'web.dart';
import 'workers.dart';

/// A file on the page.
class Offered {
  Offered(this.number, this.entry, this.item);

  /// Stays the same when others are added or taken away.
  final int number;
  final FileEntry entry;
  final SourceItem item;

  String get name => entry.path;

  Future<Uint8List?>? _small;

  /// Made once, by the app, which knows how to draw.
  Future<Uint8List?> small(Engine engine) => _small ??= () {
    final done = Completer<Uint8List?>();
    engine.wantPicture(item, done.complete);
    return done.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () => null,
    );
  }();
}

/// What sending and receiving through a browser have in common: there is no
/// link and no session, only requests that come and go.
abstract class WebTransfer extends Transfer {
  WebTransfer(super.engine, super.id, this.guest) {
    peerId = guest.id;
    peerName = guest.name;
    peerOs = guest.os;
  }

  final Guest guest;

  @override
  bool get viaBrowser => true;
  @override
  bool get agreed => true;

  Completer<void>? _held;

  /// Waits while someone here has paused it. The browser then waits as well,
  /// because nobody reads what it sends.
  Future<void> get gate => _held?.future ?? Future.value();

  @override
  void pause() {
    if (pausedHere || state != TransferState.active) return;
    pausedHere = true;
    _held = Completer();
    setState(TransferState.paused);
  }

  @override
  void resume() {
    if (!pausedHere) return retry();
    letGo();
    if (state == TransferState.paused) setState(TransferState.active);
  }

  void letGo() {
    pausedHere = false;
    _held?.complete();
    _held = null;
  }

  @override
  void onLinkUp(Link link) {}
  @override
  void onLinkDown() {}
  @override
  void onMessage(Link link, Message m) {}
  @override
  void onWorker(FromWorker m) {}
}

/// What one browser takes. It chooses as it goes, so the list grows.
class WebOutgoing extends WebTransfer {
  WebOutgoing(super.engine, super.id, super.guest);

  @override
  bool get outgoing => true;

  final Map<int, int> _at = {}; // number on the page → place in [files]
  int _running = 0;
  int _attempt = 0;
  Timer? _settling;

  bool get isMoving => _running > 0;

  static Duration patience = const Duration(seconds: 8);

  Map<String, Object?> toJson({String? have}) => {
    'taking': state.name,
    'got': [
      for (final MapEntry(key: n, value: f) in _at.entries)
        if (!filed.contains(f) && !dropped.containsKey(f))
          [n, blocks.heldIn(f)],
    ],
    'haveCount': filed.length,
    if (have != '${filed.length}')
      'have': [
        for (final MapEntry(key: n, value: f) in _at.entries)
          if (filed.contains(f)) n,
      ],
  };

  /// Runs [send], which gives the browser [these].
  Future<void> moving(List<Offered> these, Future<void> Function() send) async {
    _want(these);
    _running++;
    _settling?.cancel();
    if (state != TransferState.active && state != TransferState.paused) {
      nowMoving();
    }
    try {
      await send();
      for (final o in these) {
        // It has no bytes that could have told us.
        if (o.entry.size == 0) _have(_at[o.number]!);
      }
    } finally {
      _running--;
      _settle();
    }
  }

  void _want(List<Offered> these) {
    final fresh = [
      for (final o in these)
        if (!_at.containsKey(o.number)) o,
    ];
    for (final o in these) {
      if (_at[o.number] case final f?) dropped.remove(f);
    }
    if (fresh.isEmpty) return;
    final before = blocks, count = files.length;
    for (final o in fresh) {
      _at[o.number] = _at.length;
    }
    setFiles([...files, for (final o in fresh) o.entry]);
    for (var f = 0; f < count; f++) {
      for (var b = 0; b < before.count(f); b++) {
        if (before.has(before.number(f, b))) blocks.add(f, b);
      }
      // The list is new to the app, so it needs to hear this again.
      fileChanged(f);
    }
  }

  /// The bytes of [o], noting how far the browser has come.
  Stream<Uint8List> read(
    Offered o,
    SourceReader reader,
    int from,
    int to,
  ) async* {
    final f = _at[o.number]!, attempt = _attempt;
    var at = from;
    var block = (from + blockSize - 1) ~/ blockSize;
    while (at < to) {
      await gate;
      if (attempt != _attempt) throw const FileSystemException('stopped');
      final buffer = Uint8List(min(256 << 10, to - at));
      final n = await reader.read(buffer, at);
      // Shorter than it was when it was offered.
      if (n <= 0) throw const FileSystemException('ended early');
      // Goes on once the browser has taken it.
      yield n == buffer.length ? buffer : Uint8List.sublistView(buffer, 0, n);
      at += n;
      while (block < blocks.count(f) &&
          block * blockSize + blocks.sizeOf(f, block) <= at) {
        if (blocks.add(f, block)) fileChanged(f);
        block++;
      }
      if (o.entry.size > 0 && blocks.isWhole(f)) _have(f);
    }
  }

  void _have(int f) {
    if (filed.add(f)) fileChanged(f);
  }

  /// Nothing is moving. Another download may follow at once, or carry on.
  void _settle() {
    if (_running > 0 || state.isFinal) return;
    _settling?.cancel();
    final whole = filed.length + dropped.length >= files.length;
    _settling = Timer(
      whole ? const Duration(milliseconds: 1200) : patience,
      stop,
    );
  }

  void stop() {
    _settling?.cancel();
    if (state.isFinal) return;
    _attempt++;
    letGo();
    for (var f = 0; f < files.length; f++) {
      if (filed.contains(f) || dropped.containsKey(f)) continue;
      dropped[f] = Problem.connectionLost;
      fileChanged(f);
    }
    filed.isEmpty
        ? setState(TransferState.cancelled, Problem.connectionLost)
        : setState(TransferState.completed);
  }

  @override
  void retry() {}

  @override
  void cancel() {
    if (state.isFinal) return;
    _settling?.cancel();
    _attempt++;
    letGo();
    setState(TransferState.cancelled);
  }

  @override
  Future<void> forget() async => _settling?.cancel();
}

const _prefix = 'web-';

/// Removes what a browser was sending when the app was last closed. Without
/// the page it came from, nobody can finish it.
void clearParts(String folder) {
  try {
    final parts = Directory('$folder/$partsName');
    if (!parts.existsSync()) return;
    for (final d in parts.listSync().whereType<Directory>()) {
      if (d.uri.pathSegments
          .lastWhere((s) => s.isNotEmpty)
          .startsWith(_prefix)) {
        d.deleteSync(recursive: true);
      }
    }
    if (parts.listSync().isEmpty) parts.deleteSync();
  } on FileSystemException {
    // Tried again next time.
  }
}

/// One file on its way in.
class _Part {
  RandomAccessFile? file;
  int at = 0;

  /// The request that may write to it. An older one can still hang on a
  /// connection that is dead without knowing it.
  int turn = 0;
  Future<void> writing = Future.value();
}

/// What one browser sends.
class WebIncoming extends WebTransfer {
  WebIncoming(super.engine, super.id, super.guest);

  @override
  bool get outgoing => false;

  late final String _folder;
  late final List<String> _names;
  final Map<int, _Part> _parts = {};
  bool _begun = false;

  String get _partFolder => '$_folder/$partsName/$_prefix$id';

  @override
  String? get folder => _begun ? _folder : null;

  /// Something may still come of it.
  bool get isOpen =>
      _begun && !state.isFinal && state != TransferState.interrupted;

  /// Null when it can start.
  Future<(Problem, String)?> begin(List<FileEntry> offered) async {
    final where = engine.saveFolder;
    final total = offered.fold(0, (n, f) => n + f.size);
    if (await roomFor(where, total) case final no?) return no;
    _folder = where;
    try {
      Directory(_partFolder).createSync(recursive: true);
    } on FileSystemException catch (e) {
      return (problemOf(e), '$e');
    }
    _names = planPaths(offered.map((f) => f.path), where);
    _begun = true;
    engine.take(this);
    setFiles(offered);
    nowMoving();
    return null;
  }

  /// How many bytes of file [f] are here, after taking those in [r].
  Future<Map<String, Object?>> receive(HttpRequest r, int f) async {
    if (f < 0 || f >= files.length) return {'status': HttpStatus.badRequest};
    final part = _parts[f] ??= _Part();
    if (r.method == 'GET') {
      // Whatever still writes is from before the question.
      part.turn++;
      await part.writing;
      return _stands(f, part);
    }
    if (r.method != 'POST') return {'status': HttpStatus.methodNotAllowed};
    final turn = ++part.turn;
    await part.writing;
    if (r.uri.queryParameters.containsKey('skip') &&
        isOpen &&
        !filed.contains(f)) {
      // It was chosen, but the browser cannot read it after all.
      _leaveOut(f, Problem.sourceMissing);
      return _stands(f, part);
    }
    final from = int.tryParse(r.uri.queryParameters['at'] ?? '');
    if (!isOpen ||
        state == TransferState.failed ||
        filed.contains(f) ||
        dropped.containsKey(f) ||
        from != part.at) {
      return {'status': HttpStatus.conflict, ..._stands(f, part)};
    }
    final size = files[f].size;
    final body = StreamIterator(r);
    try {
      final file = part.file ??= await File('$_partFolder/$f')
          .open(mode: FileMode.write);
      var next = part.at ~/ blockSize;
      while (await body.moveNext()) {
        guest.seen = DateTime.now();
        back();
        await gate;
        if (turn != part.turn || !isOpen) return _stands(f, part);
        final bytes = body.current;
        if (part.at + bytes.length > size) {
          // Not the file it said it would send.
          _leaveOut(f, Problem.sourceChanged);
          return _stands(f, part);
        }
        final written = Completer<void>();
        part.writing = written.future;
        try {
          await file.writeFrom(bytes);
          part.at += bytes.length;
        } finally {
          written.complete();
        }
        while (next < blocks.count(f) &&
            next * blockSize + blocks.sizeOf(f, next) <= part.at) {
          if (blocks.add(f, next)) fileChanged(f);
          next++;
        }
      }
      if (turn == part.turn && isOpen && part.at == size) await _place(f, part);
    } on FileSystemException catch (e) {
      if (isOpen && turn == part.turn) _failed(f, problemOf(e), '$e');
    } on HttpException {
      // The connection broke. What came is kept.
    } on SocketException {
      // The same.
    } finally {
      unawaited(body.cancel());
    }
    return _stands(f, part);
  }

  Map<String, Object?> _stands(int f, _Part part) => {
    'at': filed.contains(f) ? files[f].size : part.at,
    'state': state.name,
    if (filed.contains(f)) 'saved': true,
    if (dropped[f] case final why?) 'left': why.name,
    if (problem case final why?) 'why': why.name,
  };

  Future<void> _place(int f, _Part part) async {
    await part.file?.close();
    part.file = null;
    final path = placeFile(_folder, _names[f], files[f], '$_partFolder/$f');
    filed.add(f);
    fileChanged(f, savedAs: path);
    engine.saved([path]);
    _checkDone();
  }

  void _leaveOut(int f, Problem why) {
    dropped[f] = why;
    fileChanged(f);
    unawaited(_close(f));
    _checkDone();
  }

  Future<void> _close(int f) async {
    final part = _parts[f];
    if (part == null) return;
    await part.writing;
    final file = part.file;
    part.file = null;
    try {
      await file?.close();
      if (dropped.containsKey(f)) File('$_partFolder/$f').deleteSync();
    } on FileSystemException {
      // The whole folder goes in the end.
    }
  }

  void _failed(int f, Problem why, String detail) {
    if (why == Problem.fileTooLarge) return _leaveOut(f, why);
    letGo();
    setState(TransferState.failed, why, detail);
  }

  void _checkDone() {
    if (state.isFinal || filed.length + dropped.length < files.length) return;
    final nothing = filed.isEmpty;
    letGo();
    setState(
      nothing ? TransferState.cancelled : TransferState.completed,
      nothing ? dropped.values.first : null,
    );
    unawaited(_clean());
  }

  /// Its page has gone quiet.
  void away() {
    if (state == TransferState.active) setState(TransferState.reconnecting);
  }

  void back() {
    if (state == TransferState.reconnecting) nowMoving();
  }

  /// The page asks how things stand every second, sees this, and carries on.
  @override
  void retry() {
    if (state == TransferState.failed) setState(TransferState.reconnecting);
  }

  @override
  void cancel() => cancelled(null);

  void cancelled(Problem? why) {
    if (state.isFinal) return;
    letGo();
    setState(TransferState.cancelled, why);
    unawaited(_clean());
  }

  Future<void> _clean() async {
    if (!_begun) return;
    for (final f in _parts.keys.toList()) {
      _parts[f]!.turn++;
      await _close(f);
    }
    try {
      await Directory(_partFolder).delete(recursive: true);
      await Directory('$_folder/$partsName').delete();
    } on FileSystemException {
      // Still used by another transfer, or already gone.
    }
  }

  @override
  Future<void> forget() => _clean();
}
