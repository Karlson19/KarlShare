import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'crypto.dart';
import 'discovery.dart';
import 'identity.dart';
import 'incoming.dart';
import 'invite.dart';
import 'journal.dart';
import 'link.dart';
import 'model.dart';
import 'outgoing.dart';
import 'session.dart';
import 'transfer.dart';
import 'web.dart';
import 'web_transfers.dart';
import 'workers.dart';

class EngineConfig {
  const EngineConfig({
    required this.supportFolder,
    required this.saveFolder,
    required this.name,
    required this.os,
    this.visible = true,
    this.discover = true,
    this.workers = 4,
    this.controlPort = 8988,
    this.dataPort = 8989,
    this.beaconPort = 8987,
    this.webPort = 8990,
    this.advertisedDataPort,
    this.advertisedControlPort,
    this.preferChaCha = false,
  });

  /// Private to the app: the key, known devices, unfinished transfers.
  final String supportFolder;
  final String saveFolder;
  final String name;
  final String os;
  final bool visible;
  final bool discover;
  final int workers;
  final int controlPort;
  final int dataPort;
  final int beaconPort;

  /// Where the page for devices without KarlShare is, while it is open.
  final int webPort;

  /// For tests that put something between two devices.
  final int? advertisedDataPort;
  final int? advertisedControlPort;

  /// For measurements: behave like a processor without AES.
  final bool preferChaCha;
}

/// Finding devices, linking to them, and running transfers. Has no idea what
/// the app looks like: commands come in through [handle], events go out.
class Engine {
  Engine._(this.config, this._emit)
    : saveFolder = config.saveFolder,
      _support = Directory(config.supportFolder);

  final EngineConfig config;
  final void Function(EngineEvent) _emit;
  final Directory _support;
  String saveFolder;

  late final Identity _identity;
  late final PeerBook _book;
  late final SelfInfo _self;
  late final WorkerPool _pool;
  late final ServerSocket _server;
  Discovery? _discovery;

  Directory get outbox => Directory('${_support.path}/outgoing');
  Directory get inbox => Directory('${_support.path}/incoming');

  final Map<String, Link> _links = {};
  final Map<String, Transfer> _transfers = {};
  final Map<int, Transfer> sessions = {};
  final Map<String, Object?> _ended = {}; // id → [peer, "done" | "cancelled"]
  final Map<String, DateTime> _ignored = {};
  int _greeting = 0;
  Timer? _ticker;
  bool _stopped = false;

  String get id => _identity.id;
  String get deviceName => _self.name;

  /// Where data really arrives, whatever others are told.
  int get boundDataPort => _pool.dataPort;

  static Future<Engine> start(
    EngineConfig config,
    void Function(EngineEvent) emit,
  ) async {
    final e = Engine._(config, emit);
    await e._start();
    return e;
  }

  Future<void> _start() async {
    _support.createSync(recursive: true);
    _identity = Identity.load(_support);
    _book = PeerBook(_support);
    _loadEnded();
    _pool = await WorkerPool.start(config.workers, config.dataPort, _onWorker);
    _server = await _listen();
    _self = SelfInfo(
      identity: _identity,
      certificate: TlsCertificate.create(),
      name: config.name,
      os: config.os,
      controlPort: _server.port,
      dataPort: config.advertisedDataPort ?? _pool.dataPort,
      aes: hasAes && !config.preferChaCha,
    );
    _server.listen(_onSocket, onError: (Object _) {});
    _restore();
    clearParts(saveFolder);
    _addresses = await ownAddresses();
    if (config.discover) {
      _discovery = Discovery(
        id: id,
        name: config.name,
        os: config.os,
        port: config.advertisedControlPort ?? _server.port,
        listenPort: config.beaconPort,
        onChanged: _onNearbyChanged,
        onCalled: _onCalled,
      )..visible = config.visible;
      await _discovery!.start();
    }
    _announceReady();
    _peersChanged();
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) => _tick());
  }

  Future<ServerSocket> _listen() async {
    try {
      return await ServerSocket.bind(
        InternetAddress.anyIPv4,
        config.controlPort,
      );
    } on SocketException {
      return ServerSocket.bind(InternetAddress.anyIPv4, 0);
    }
  }

  List<String> _addresses = const [];

  void _announceReady() => _emit(
    EngineReady(
      id: id,
      controlPort: _self.controlPort,
      dataPort: _self.dataPort,
      addresses: _addresses,
    ),
  );

  void _restore() {
    if (outbox.existsSync()) {
      for (final f in outbox.listSync().whereType<File>()) {
        final t = f.path.endsWith('.json') ? Outgoing.load(this, f) : null;
        if (t != null) _transfers[t.id] = t;
      }
    }
    for (final r in Journal.list(inbox)) {
      _transfers[r.id] = Incoming.restore(this, r);
    }
    // Loading happens before the transfer is in the map, so say it again.
    for (final t in _transfers.values) {
      listed(t);
      changed(t, now: true);
    }
  }

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _ticker?.cancel();
    await _door?.stop();
    await _lastDoor?.shut();
    _wake();
    _discovery?.stop();
    await _server.close();
    for (final t in _transfers.values.toList()) {
      t.suspend();
    }
    await settled().timeout(const Duration(seconds: 2), onTimeout: () {});
    for (final l in _links.values.toList()) {
      l.close();
    }
    _pool.stop();
  }

  // ---- telling the app -----------------------------------------------------

  final Set<Transfer> _dirty = {};

  void listed(Transfer t) {
    if (_transfers[t.id] == t) _emit(TransferListed(t.id, t.files));
  }

  void changed(Transfer t, {bool now = false}) {
    if (_transfers[t.id] != t) return;
    if (now) {
      _dirty.remove(t);
      _emit(TransferChanged(t.view(), t.takeChanges()));
    } else {
      _dirty.add(t);
    }
  }

  int _ticks = 0;

  void _tick() {
    for (final t in _transfers.values) {
      t.measure();
    }
    if (_dirty.isNotEmpty) {
      final list = _dirty.toList();
      _dirty.clear();
      for (final t in list) {
        changed(t, now: true);
      }
    }
    if (++_ticks % 25 == 0) _closeIdleLinks();
  }

  void saved(List<String> paths) => _emit(FilesSaved(paths));

  List<PeerView> _peers() {
    final nearby = {
      for (final d in _discovery?.devices ?? const <NearbyDevice>[]) d.id: d,
    };
    return [
      for (final id in {
        ...nearby.keys,
        ..._links.keys,
        ..._book.all.map((p) => p.id),
      })
        _peerView(id, nearby[id]),
    ];
  }

  PeerView _peerView(String id, [NearbyDevice? near]) {
    final link = _links[id], known = _book[id];
    return PeerView(
      id: id,
      name: link?.peerName ?? near?.name ?? known?.name ?? '',
      os: link?.peerOs ?? near?.os ?? known?.os ?? '',
      addresses: near?.addresses ?? known?.addresses ?? const [],
      nearby: near != null,
      linked: link != null,
      paired: known != null,
      alwaysAccept: known?.always ?? false,
      outdated: near?.outdated ?? false,
    );
  }

  void _peersChanged() {
    if (!_stopped) _emit(PeersChanged(_peers()));
  }

  void _onNearbyChanged() {
    final now = _discovery?.addresses ?? const [];
    if (now.join() != _addresses.join()) {
      _addresses = now;
      _announceReady();
      _wake();
      if (_invite != null) _publishInvite();
      _door?.changed();
    }
    _peersChanged();
    // Someone we are waiting for may just have come back.
    if (_waitingFor.any((p) => _discovery!.devices.any((d) => d.id == p))) {
      _wake();
    }
  }

  // ---- commands ------------------------------------------------------------

  void handle(EngineCommand c) {
    if (_stopped) return;
    switch (c) {
      case Connect():
        unawaited(_connect(c));
      case Send():
        if (_transfers.containsKey(c.id)) return;
        final t = Outgoing(this, c.id, c.items);
        _transfers[c.id] = t;
        final target = c.target;
        if (target is ToPeer) {
          final p = _peerView(
            target.id,
            _discovery?.devices.where((d) => d.id == target.id).firstOrNull,
          );
          t
            ..peerId = p.id
            ..peerName = p.name
            ..peerOs = p.os;
        }
        unawaited(t.begin(target));
      case Accept():
        final t = _transfers[c.id];
        if (t is Incoming) unawaited(t.accept(always: c.always));
      case Decline():
        final t = _transfers[c.id];
        if (t is! Incoming) return;
        if (_book[t.peerId] == null) {
          _ignored[t.peerId] = DateTime.now();
        }
        t.decline();
      case ConfirmCode():
        final t = _transfers[c.id];
        if (t is Outgoing) t.confirm(c.matches);
      case Pause():
        _transfers[c.id]?.pause();
      case Resume():
        _transfers[c.id]?.resume();
      case Cancel():
        final t = _transfers[c.id];
        if (t == null) return;
        if (t is Incoming) _end(t.id, t.peerId, 'cancelled');
        t.cancel();
      case Dismiss():
        final t = _transfers.remove(c.id);
        if (t == null) return;
        if (!t.state.isFinal) {
          if (t is Incoming) _end(t.id, t.peerId, 'cancelled');
          t.cancel();
        }
        unawaited(t.forget());
        _emit(TransferRemoved(c.id));
      case CreateInvite():
        _invite = _Invite(randomBytes(16), c);
        _publishInvite();
      case RevokeInvite():
        _invite = null;
        _emit(const InviteChanged(null));
      case SetName():
        _self.name = cleanName(c.name);
        _discovery?.name = _self.name;
      case SetVisible():
        _discovery?.visible = c.visible;
      case SetLooking():
        _discovery?.looking = c.looking;
      case SetSaveFolder():
        saveFolder = c.path;
      case SetAlwaysAccept():
        final p = _book[c.peerId];
        if (p == null) return;
        _book.put(p.copyWith(always: c.always));
        _peersChanged();
      case Unpair():
        _book.remove(c.peerId);
        _links[c.peerId]?.close();
        _peersChanged();
      case UriOpened():
        _uriRequests.remove(c.request)?.call(c.fd, c.problem);
      case OpenDoor():
        unawaited(_openDoor(c));
      case HoldInHand():
        _door?.hold(c.held);
      case CloseDoor():
        _door?.closeWhenIdle();
      case PictureReady():
        _pictureRequests.remove(c.request)?.call(c.bytes);
      case NetworkChanged():
        unawaited(_discovery?.refresh());
        _wake();
    }
  }

  final Map<int, void Function(int?, Problem?)> _uriRequests = {};
  int _uriRequest = 0;

  void openUri(String uri, void Function(int? fd, Problem? problem) then) {
    final n = ++_uriRequest;
    _uriRequests[n] = then;
    _emit(OpenUri(n, uri));
  }

  // ---- the page for devices without KarlShare -----------------------------

  WebDoor? _door;
  WebDoor? _lastDoor;
  Future<void>? _opening;

  Future<void> _openDoor(OpenDoor c) async {
    await _opening;
    if (_door case final door?) return door.offer(c);
    final done = Completer<void>();
    _opening = done.future;
    try {
      // It may still be saying goodbye on the port we want.
      await _lastDoor?.shut();
      final door = _door = await WebDoor.open(this, c);
      _announceDoor(door.view());
      unawaited(door.offer(c));
    } on SocketException catch (e) {
      _emit(EngineFault(Problem.internal, 'web page: $e'));
      _emit(const DoorChanged(null));
    } finally {
      _opening = null;
      done.complete();
    }
  }

  List<String> get addresses => _addresses;

  void _announceDoor(DoorView? v) => _emit(DoorChanged(v));

  void doorChanged(WebDoor door) {
    if (_door == door) _announceDoor(door.view());
  }

  void doorClosed(WebDoor door) {
    if (_door != door) return;
    _door = null;
    _lastDoor = door;
    _announceDoor(null);
  }

  /// A transfer that does not start with [Send] or an offer.
  void take(Transfer t) => _transfers[t.id] = t;
  bool holds(Transfer t) => _transfers[t.id] == t;

  final Map<int, void Function(Uint8List?)> _pictureRequests = {};

  void wantPicture(SourceItem item, void Function(Uint8List?) then) {
    final n = ++_uriRequest;
    _pictureRequests[n] = then;
    _emit(WantPicture(n, item));
  }

  // ---- inviting with a QR code ---------------------------------------------

  _Invite? _invite;

  void _publishInvite() {
    final i = _invite!;
    _emit(
      InviteChanged(
        Invite(
          id: id,
          secret: i.secret,
          addresses: {...i.request.addresses, ..._addresses}.take(6).toList(),
          port: _self.controlPort,
          name: _self.name,
          ssid: i.request.ssid,
          password: i.request.password,
        ).encode(),
      ),
    );
  }

  // ---- links ---------------------------------------------------------------

  Link? linkTo(String peerId) => _links[peerId];

  Future<void> _connect(Connect c) async {
    try {
      final link = await reach(c.target);
      _emit(ConnectResult(c.request, peer: _peerView(link.peerId)));
    } on LinkFailure catch (e) {
      _emit(ConnectResult(c.request, problem: e.problem));
    }
  }

  /// An authenticated link to [target], new or existing. Throws [LinkFailure].
  Future<Link> reach(Target target) async {
    switch (target) {
      case ToPeer():
        final up = _links[target.id];
        if (up != null) return up;
        final near = _near(target.id);
        if (near?.outdated ?? false) {
          throw const LinkFailure(Problem.outdated);
        }
        return _dialOrCall(target.id);
      case ToInvite():
        final i = Invite.parse(target.link);
        if (i == null) throw const LinkFailure(Problem.outdated, 'code');
        try {
          return await _dial(
            [for (final a in i.addresses) (a, i.port)],
            expect: i.id,
            secret: i.secret,
          );
        } on LinkFailure catch (e) {
          // The code only helps the side that dials. If we cannot, but have
          // heard from the device, it can dial us and both compare digits.
          if (e.problem != Problem.unreachable || !_isNear(i.id)) rethrow;
          return reach(ToPeer(i.id));
        }
      case ToAddress():
        final a = parseAddress(target.address);
        if (a == null) throw const LinkFailure(Problem.unreachable, 'address');
        return _dial([a]);
    }
  }

  final Map<String, int> _lastPort = {};

  NearbyDevice? _near(String peerId) =>
      _discovery?.devices.where((d) => d.id == peerId).firstOrNull;

  bool _isNear(String peerId) => !(_near(peerId)?.outdated ?? true);

  /// Where a device is, or was last time.
  List<(String, int)> _addressesOf(String peerId) {
    final near = _near(peerId);
    final port = near?.port ?? _lastPort[peerId] ?? controlPort;
    return [
      for (final a in {...?near?.addresses, ...?_book[peerId]?.addresses})
        (a, port),
    ];
  }

  /// Told about the next link with a device, whichever side dialled.
  final Map<String, List<Completer<Link>>> _expected = {};

  /// Dials, and if that takes long or fails asks the device to dial us. Between
  /// the two, one firewall or one odd router is not enough to keep us apart.
  Future<Link> _dialOrCall(String peerId) async {
    final won = Completer<Link>();
    (_expected[peerId] ??= []).add(won);
    LinkFailure? failure;
    Future<void> dial() async {
      failure = null;
      try {
        final link = await _dial(_addressesOf(peerId), expect: peerId);
        if (!won.isCompleted) won.complete(link);
      } on LinkFailure catch (e) {
        failure = e;
      }
    }

    Future<void> orAfter(int ms, [Future<void>? early]) => Future.any([
      won.future,
      ?early,
      Future<void>.delayed(Duration(milliseconds: ms)),
    ]);
    try {
      var dialling = dial();
      await orAfter(1200, dialling);
      // A cheap phone that has just started needs several seconds to answer.
      for (var i = 0; i < 12 && !won.isCompleted && !_stopped; i++) {
        // Once near it stays worth asking: its beacons may be late as well.
        if (i == 0 && !_isNear(peerId)) break;
        _discovery!.call(peerId);
        await orAfter(1000);
        // Its Wi-Fi may be back by now, perhaps with another address.
        if (failure != null && i.isOdd) dialling = dial();
      }
      if (!won.isCompleted) await Future.any([won.future, dialling]);
      if (!won.isCompleted) throw failure!;
      return await won.future;
    } finally {
      _discovery?.stopCalling(peerId);
      _expected[peerId]?.remove(won);
      if (_expected[peerId]?.isEmpty ?? false) _expected.remove(peerId);
    }
  }

  final Set<String> _answering = {};

  /// A device that cannot dial us asks us to dial it. That gives it nothing it
  /// would not have by dialling: it still has to prove who it is.
  Future<void> _onCalled(String peerId, String address, int port) async {
    if (_stopped) return;
    if (_book[peerId] == null && !(_discovery?.visible ?? false)) return;
    final up = _links[peerId];
    // A second call for a link we have just made.
    if (up != null &&
        DateTime.now().difference(up.since) < const Duration(seconds: 10)) {
      return;
    }
    if (_answering.length >= 4 || !_answering.add(peerId)) return;
    try {
      await _dial([(address, port)], expect: peerId);
    } on LinkFailure {
      // It keeps calling as long as it cares.
    } finally {
      _answering.remove(peerId);
    }
  }

  /// Tries every address, a moment apart, and keeps the first that proves to
  /// be the right device.
  Future<Link> _dial(
    List<(String, int)> addresses, {
    String? expect,
    Uint8List? secret,
  }) async {
    if (addresses.isEmpty) {
      throw const LinkFailure(Problem.unreachable, 'no address');
    }
    final won = Completer<Link>();
    var left = addresses.length;
    LinkFailure? worst;
    Future<void> attempt(int i) async {
      await Future<void>.delayed(Duration(milliseconds: 150 * i));
      if (won.isCompleted) return;
      try {
        final (host, port) = addresses[i];
        final link = await Link.dial(
          _self,
          host,
          port,
          expect: expect,
          secret: secret,
          knows: (id) => _book[id] != null,
        );
        won.isCompleted ? link.close() : won.complete(link);
      } on LinkFailure catch (e) {
        // "Wrong device" says more than "nobody there".
        if (worst == null || worst!.problem == Problem.unreachable) worst = e;
        if (--left == 0 && !won.isCompleted) won.completeError(worst!);
      }
    }

    for (var i = 0; i < addresses.length; i++) {
      unawaited(attempt(i));
    }
    final link = await won.future;
    if (_stopped) {
      link.close();
      throw const LinkFailure(Problem.unreachable, 'stopped');
    }
    return _adopt(link);
  }

  Future<void> _onSocket(Socket raw) async {
    if (_greeting >= 24) return raw.destroy();
    _greeting++;
    try {
      final secure = await SecureSocket.secureServer(
        raw,
        _self.certificate.context,
      ).timeout(const Duration(seconds: 10));
      final link = await Link.answer(
        _self,
        secure,
        knows: (id) => _book[id] != null,
        inviteSecret: () => _invite?.secret,
      );
      _stopped ? link.close() : _adopt(link);
    } on Object {
      // Not a KarlShare device, an old one, or it left. Nothing was accepted.
      raw.destroy();
    } finally {
      _greeting--;
    }
  }

  /// Makes [link] the one we use for its device, and returns the one we use:
  /// there may be several, and both sides must settle on the same one.
  Link _adopt(Link link) {
    final old = _links[link.peerId];
    if (old != null &&
        !old.closed &&
        DateTime.now().difference(old.since) < const Duration(seconds: 10)) {
      final keep = old.dialled == link.dialled
          // Whoever dialled chooses: we keep our first, and take their last.
          ? link.dialled
          // When two crossed, the one dialled by the lower id stays.
          : link.dialled != (id.compareTo(link.peerId) < 0);
      if (keep) {
        link.close();
        return old;
      }
    }
    if (link.dialled) link.choose();
    _links[link.peerId] = link;
    old?.close();
    link.lastUse = DateTime.now();
    _lastPort[link.peerId] = link.peerControlPort;
    if (link.viaInvite) pair(link);
    final known = _book[link.peerId];
    if (known != null) {
      _book.put(
        known.copyWith(
          name: link.peerName,
          os: link.peerOs,
          addresses: {link.address, ...known.addresses}.take(4).toList(),
        ),
      );
    }
    link.start(_onMessage, _onLinkClosed);
    for (final w in [...?_expected[link.peerId]]) {
      if (!w.isCompleted) w.complete(link);
    }
    _peersChanged();
    for (final t in _of(link.peerId)) {
      if (_links[link.peerId] == link) t.onLinkUp(link);
    }
    return link;
  }

  List<Transfer> _of(String peerId) => [
    for (final t in _transfers.values)
      if (t.peerId == peerId) t,
  ];

  void _onLinkClosed(Link link) {
    if (_links[link.peerId] != link) return;
    _links.remove(link.peerId);
    if (_stopped) return;
    for (final t in _of(link.peerId)) {
      t.onLinkDown();
    }
    if (_wants(link.peerId)) keepTrying(link.peerId, now: link.dialled);
    _peersChanged();
  }

  void _closeIdleLinks() {
    final now = DateTime.now();
    for (final l in _links.values.toList()) {
      final busy = _of(l.peerId)
          .any((t) => t.state.isLive || t.state == TransferState.asking);
      if (busy) l.lastUse = now;
      if (now.difference(l.lastUse) > const Duration(minutes: 5)) l.close();
    }
  }

  /// Remembers a device, so that it never has to compare digits again.
  void pair(Link link, {bool? always}) {
    link.confirmed = true;
    final known = _book[link.peerId];
    _book.put(
      KnownPeer(
        link.peerId,
        link.peerName,
        link.peerOs,
        always: always ?? known?.always ?? false,
        addresses: {link.address, ...?known?.addresses}.take(4).toList(),
      ),
    );
    _peersChanged();
  }

  /// The digits did not match: this is not who it seems.
  void distrust(Link link) {
    _book.remove(link.peerId);
    unawaited(link.closeWith({'t': 'bye', 'code': Problem.codeMismatch.name}));
  }

  // ---- reconnecting --------------------------------------------------------

  static Duration patience = const Duration(minutes: 10);

  final Set<String> _waitingFor = {};
  Completer<void> _nudge = Completer();

  void _wake() {
    final n = _nudge;
    _nudge = Completer();
    n.complete();
  }

  bool _wants(String peerId) =>
      _of(peerId).any((t) => t.state == TransferState.reconnecting);

  /// Dials until the device is back or we run out of patience.
  Future<void> keepTrying(String peerId, {required bool now}) async {
    if (!_waitingFor.add(peerId)) return _wake();
    final since = Stopwatch()..start();
    try {
      // The side that dialled last time goes first; the other helps out later.
      if (!now) await _pause(const Duration(seconds: 4));
      for (var i = 0; ; i++) {
        if (_stopped || _links.containsKey(peerId) || !_wants(peerId)) return;
        try {
          await reach(ToPeer(peerId));
          return;
        } on LinkFailure {
          // Try again.
        }
        if (since.elapsed > patience) {
          for (final t in _of(peerId)) {
            t.giveUp();
          }
          return;
        }
        await _pause(
          Duration(milliseconds: [500, 1000, 2000, 3000, 5000][i > 4 ? 4 : i]),
        );
      }
    } finally {
      _waitingFor.remove(peerId);
    }
  }

  Future<void> _pause(Duration d) =>
      Future.any([Future<void>.delayed(d), _nudge.future]);

  // ---- messages ------------------------------------------------------------

  void _onMessage(Link link, Message m) {
    if (_links[link.peerId] != link) return;
    link.lastUse = DateTime.now();
    try {
      _route(link, m);
    } on Object catch (e) {
      if (e is! FormatException && e is! TypeError) rethrow;
      // It says it is KarlShare but does not speak it properly.
      link.close();
    }
  }

  void _route(Link link, Message m) {
    if (m['t'] == 'bye') {
      if (m['code'] == Problem.codeMismatch.name) {
        _book.remove(link.peerId);
        for (final t in _of(link.peerId)) {
          if (t is Incoming) t.cancelled(Problem.codeMismatch);
        }
      }
      return link.close();
    }
    final id = m['id'];
    if (id is! String || fromHex(id, 16) == null) return;
    final t = _transfers[id];
    // Someone else's transfer: say nothing about it.
    if (t != null && t.peerId != link.peerId) return;
    switch (m['t']) {
      case 'knock' || 'offer':
        _onOffer(link, id, m, t);
      case 'continue' when t == null:
        link.send({'t': 'cancel', 'id': id, 'code': Problem.gone.name});
      case 'pause':
        t?.onPause(true);
      case 'resume':
        t?.onPause(false);
      case 'halt':
        if (t != null && t.state.isLive) t.halted(Problem.parse(m['code']));
      case 'cancel':
        final why = m['code'] == null ? null : Problem.parse(m['code']);
        if (t is Incoming) t.cancelled(why);
        if (t is Outgoing) t.cancelled(why);
      default:
        t?.onMessage(link, m);
    }
  }

  void _onOffer(Link link, String id, Message m, Transfer? known) {
    if (known is Outgoing) return;
    if (known == null) {
      if (_ended[id] case [final String peer, final String how]
          when peer == link.peerId) {
        return link.send({'t': how == 'done' ? 'done' : 'cancel', 'id': id});
      }
      final stranger = _book[link.peerId] == null;
      final refused = _ignored[link.peerId];
      final open = _of(link.peerId).where(
        (t) =>
            t.state == TransferState.asking ||
            t.state == TransferState.confirming,
      );
      final annoying =
          refused != null &&
          DateTime.now().difference(refused) < const Duration(minutes: 1);
      if (annoying || open.length >= (stranger ? 1 : 8)) {
        return link.send({'t': 'decline', 'id': id});
      }
    }
    final t = known as Incoming? ?? Incoming(this, id);
    if (known == null) {
      _transfers[id] = t
        ..peerId = link.peerId
        ..peerName = link.peerName
        ..peerOs = link.peerOs;
    } else if (t.state.isFinal) {
      return link.send({
        't': t.state == TransferState.completed ? 'done' : 'cancel',
        'id': id,
      });
    }
    if (m['t'] == 'knock') return t.onKnock();
    t.onOffer(
      link,
      m,
      // Showing someone a QR code, or having said "always", is a yes.
      welcome:
          (link.viaInvite && !link.dialled) ||
          (_book[link.peerId]?.always ?? false),
    );
  }

  // ---- transfers that are over ---------------------------------------------

  File get _endedFile => File('${_support.path}/ended.json');

  void _loadEnded() {
    try {
      _ended.addAll(
        jsonDecode(_endedFile.readAsStringSync()) as Map<String, dynamic>,
      );
    } on Object {
      // First run, or damaged. It only prevents repeated questions.
    }
  }

  void finished(String id, String peerId) => _end(id, peerId, 'done');

  /// The sender may not have heard; if it offers this again, it gets this
  /// answer instead of the person being asked twice.
  void _end(String id, String peerId, String how) {
    _ended[id] = [peerId, how];
    while (_ended.length > 200) {
      _ended.remove(_ended.keys.first);
    }
    try {
      writeWhole(_endedFile, jsonEncode(_ended));
    } on FileSystemException {
      // Kept in memory at least.
    }
  }

  // ---- data ----------------------------------------------------------------

  Session openSession(
    Transfer t, {
    required Link link,
    required Uint8List token,
    required Uint8List key,
    required List<int> sizes,
    List<String?>? sources,
    String? partFolder,
  }) {
    late final Session s;
    s = Session(
      _pool,
      link: link,
      token: token,
      key: key,
      cipher: _self.aes && link.peerAes ? Cipher.aegis256 : Cipher.xchacha20,
      sizes: sizes,
      sources: sources,
      partFolder: partFolder,
      onStream: (i, up) {
        if (t.session == s) t.onStream(i, up);
      },
      onBlocked: () {
        if (t.session == s) t.onBlocked();
      },
    );
    sessions[s.number] = t;
    _open[s.number] = s;
    return s;
  }

  final Map<int, Session> _open = {};
  final Set<Future<void>> _closings = {};

  Future<void> closing(Session s) {
    final f = s.close();
    _closings.add(f);
    unawaited(
      f.whenComplete(() {
        _closings.remove(f);
        _open.remove(s.number);
      }),
    );
    return f;
  }

  /// Completes when no worker holds a file of any session that was closed.
  Future<void> settled() async {
    await Future.wait(_closings.toList());
  }

  void _onWorker(FromWorker m) {
    _open[m.session]?.handle(m);
    sessions[m.session]?.onWorker(m);
  }
}

class _Invite {
  const _Invite(this.secret, this.request);
  final Uint8List secret;
  final CreateInvite request;
}
