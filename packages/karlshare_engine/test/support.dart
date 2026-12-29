import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:karlshare_engine/src/engine.dart';
import 'package:karlshare_engine/src/invite.dart';
import 'package:karlshare_engine/src/link.dart';
import 'package:karlshare_engine/src/model.dart';
import 'package:karlshare_engine/src/session.dart';
import 'package:test/test.dart';

/// Makes the engine give up in seconds instead of minutes.
void hurry() {
  Link.patience = const Duration(seconds: 4);
  Session.patience = const Duration(seconds: 3);
  Engine.patience = const Duration(minutes: 1);
}

late Directory temp;

void useTempFolder() {
  setUp(() {
    hurry();
    // Not /tmp: that is memory on many systems.
    temp = Directory('build/test-data')..createSync(recursive: true);
    temp = temp.absolute.createTempSync('t');
  });
  tearDown(() async {
    for (final d in _devices.toList()) {
      await d.stop();
    }
    for (final w in _wires.toList()) {
      await w.close();
    }
    _wires.clear();
    // Windows deletes nothing that is still open, and a file that was just being
    // read is closed a moment later. One that stays open still fails here.
    for (var tries = 0; ; tries++) {
      try {
        return temp.deleteSync(recursive: true);
      } on FileSystemException {
        if (!Platform.isWindows || tries == 50) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });
}

final List<Device> _devices = [];
final List<Wire> _wires = [];

/// A whole engine, with its own key and folders.
class Device {
  Device._(this.name);

  final String name;
  late Engine engine;
  late EngineReady ready;
  final Map<String, TransferView> transfers = {};
  final Map<String, Map<int, FileChange>> files = {};
  final Map<String, List<TransferState>> history = {};
  List<PeerView> peers = [];
  String? invite;
  DoorView? door;
  final List<ConnectResult> connects = [];
  final _changes = StreamController<void>.broadcast(sync: true);

  Directory get inbox => Directory('${temp.path}/$name-in');
  Directory get support => Directory('${temp.path}/$name-state');

  /// With a [beacons] port it looks for others on this computer. [door] is the
  /// control port it tells them, true or not.
  static Future<Device> start(
    String name, {
    Wire? data,
    String? folder,
    int? beacons,
    int? door,
  }) async {
    final d = Device._(name);
    d.inbox.createSync(recursive: true);
    d.engine = await Engine.start(
      EngineConfig(
        supportFolder: d.support.path,
        saveFolder: folder ?? d.inbox.path,
        name: name,
        os: Platform.operatingSystem,
        discover: beacons != null,
        beaconPort: beacons ?? 0,
        advertisedControlPort: door,
        workers: 2,
        controlPort: 0,
        dataPort: 0,
        webPort: 0,
        advertisedDataPort: data?.port,
      ),
      d._on,
    );
    data?.target = d.engine.boundDataPort;
    _devices.add(d);
    return d;
  }

  void _on(EngineEvent e) {
    switch (e) {
      case EngineReady():
        ready = e;
      case PeersChanged():
        peers = e.peers;
      case InviteChanged():
        invite = e.link;
      case ConnectResult():
        connects.add(e);
      case DoorChanged():
        door = e.door;
      case TransferChanged():
        final before = transfers[e.view.id]?.state;
        transfers[e.view.id] = e.view;
        if (before != e.view.state) {
          (history[e.view.id] ??= []).add(e.view.state);
        }
        for (final f in e.files) {
          (files[e.view.id] ??= {})[f.index] = f;
        }
      case TransferRemoved():
        transfers.remove(e.id);
      default:
        break;
    }
    _changes.add(null);
  }

  void does(EngineCommand c) => engine.handle(c);

  /// Where others can reach it.
  Target get address => ToAddress('127.0.0.1:${ready.controlPort}');

  Future<void> until(
    bool Function() test, {
    String what = 'condition',
    Duration limit = const Duration(seconds: 25),
  }) async {
    if (test()) return;
    final done = Completer<void>();
    final sub = _changes.stream.listen((_) {
      if (!done.isCompleted && test()) done.complete();
    });
    try {
      await done.future.timeout(limit);
    } on TimeoutException {
      fail(
        '$name waited too long for $what; '
        'it has ${history.values.toList()} '
        '${transfers.values.map((t) => '${t.problem} ${t.detail}').toList()}',
      );
    } finally {
      await sub.cancel();
    }
  }

  Future<TransferView> reaches(
    String id,
    TransferState state, {
    Duration limit = const Duration(seconds: 25),
  }) async {
    await until(
      () => transfers[id]?.state == state,
      what: state.name,
      limit: limit,
    );
    return transfers[id]!;
  }

  Future<TransferView> hasMoved(String id, int bytes) async {
    await until(
      () => (transfers[id]?.doneBytes ?? 0) >= bytes,
      what: '$bytes bytes',
    );
    return transfers[id]!;
  }

  Future<void> stop() async {
    _devices.remove(this);
    await engine.stop();
  }
}

/// Two devices that have already met.
Future<void> introduce(Device a, Device b) async {
  b.does(const CreateInvite());
  await b.until(() => b.invite != null);
  final i = Invite.parse(b.invite!)!;
  final link = Invite(
    id: i.id,
    secret: i.secret,
    addresses: const ['127.0.0.1'],
    port: i.port,
    name: i.name,
  ).encode();
  a.does(Connect(1, ToInvite(link)));
  await a.until(() => a.connects.isNotEmpty);
  expect(a.connects.single.problem, isNull);
  a.connects.clear();
  await b.until(() => b.peers.any((p) => p.paired && p.linked));
  b.does(const RevokeInvite());
}

String send(Device from, Target to, List<String> paths) {
  final id = newTransferId();
  from.does(
    Send(id, to, [
      for (final p in paths) SourceItem(location: p, name: p.split('/').last),
    ]),
  );
  return id;
}

File randomFile(String name, int size, {int seed = 1}) {
  final f = File('${temp.path}/$name')..parent.createSync(recursive: true);
  final random = Random(seed + size);
  final out = f.openSync(mode: FileMode.write);
  final chunk = Uint32List(1 << 18);
  for (var left = size; left > 0;) {
    for (var i = 0; i < chunk.length; i++) {
      chunk[i] = random.nextInt(1 << 32);
    }
    final n = min(left, chunk.lengthInBytes);
    out.writeFromSync(chunk.buffer.asUint8List(0, n));
    left -= n;
  }
  out.closeSync();
  return f;
}

Future<void> expectSame(File a, File b) async {
  expect(b.existsSync(), isTrue, reason: '${b.path} should exist');
  final r = await Process.run('cmp', [a.path, b.path]);
  expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
}

/// Nothing half-finished may be left behind.
void expectClean(Device d) {
  expect(
    Directory('${d.inbox.path}/.karlshare-parts').existsSync(),
    isFalse,
    reason: 'the hidden folder should be gone',
  );
}

/// A network between two devices that can be made to misbehave.
class Wire {
  Wire._(this._server) {
    _server.listen(_accept);
    _wires.add(this);
  }

  static Future<Wire> start([int? target, int port = 0]) async =>
      Wire._(await ServerSocket.bind('0.0.0.0', port))..target = target;

  final ServerSocket _server;
  int? target;
  int get port => _server.port;

  /// Accepts nothing new and closes what there is.
  bool cut = false;

  /// Swallows everything silently, like a phone that fell asleep.
  bool frozen = false;

  /// Changes this many of the next chunks.
  int corrupt = 0;

  /// Bytes per second in total, or 0 for no limit.
  int limit = 0;

  /// How long everything takes to get across.
  Duration lag = Duration.zero;

  int bytes = 0;
  final Set<Socket> _sockets = {};

  Future<void> _accept(Socket a) async {
    if (cut || target == null) return a.destroy();
    final Socket b;
    try {
      b = await Socket.connect('127.0.0.1', target!);
    } on SocketException {
      return a.destroy();
    }
    _pipe(a, b);
    _pipe(b, a);
  }

  void _pipe(Socket from, Socket to) {
    _sockets.add(from);
    unawaited(from.done.then((_) {}, onError: (Object _) {}));
    from
        .asyncMap((Uint8List data) async {
          bytes += data.length;
          if (frozen) return;
          if (lag > Duration.zero) await Future<void>.delayed(lag);
          if (limit > 0) {
            await Future<void>.delayed(
              Duration(microseconds: data.length * 1000000 ~/ limit),
            );
          }
          if (corrupt > 0 && data.length > 4096) {
            corrupt--;
            data = Uint8List.fromList(data);
            data[data.length ~/ 2] ^= 1;
          }
          to.add(data);
          await to.flush();
        })
        .listen(
          (_) {},
          onError: (Object _) => _drop(from, to),
          onDone: () => _drop(from, to),
          cancelOnError: true,
        );
  }

  void _drop(Socket a, Socket b) {
    a.destroy();
    b.destroy();
    _sockets
      ..remove(a)
      ..remove(b);
  }

  void breakAll() {
    for (final s in _sockets.toList()) {
      s.destroy();
    }
    _sockets.clear();
  }

  Future<void> close() async {
    cut = true;
    breakAll();
    await _server.close();
  }
}
