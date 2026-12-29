import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:karlshare_engine/karlshare_engine.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'android.dart';
import 'history.dart';
import 'needs.dart';
import 'page.dart';
import 'settings.dart';
import 'words.dart';

/// One transfer as the app knows it: what the engine last said, and its files.
class Parcel extends ChangeNotifier {
  Parcel(this.id);

  final String id;
  TransferView? _view;
  TransferView get view => _view!;

  List<FileEntry> files = const [];
  List<FileStatus> status = const [];
  List<int> done = const [];
  final Map<int, String> savedAs = {};
  final Map<int, Problem> problems = {};

  /// What was picked, when it was picked in this run of the app.
  List<SourceItem>? sources;

  /// Someone has been shown the question or the result.
  bool shown = false;

  bool get needsAnswer => switch (_view?.state) {
    TransferState.asking => true,
    TransferState.confirming => view.outgoing,
    _ => false,
  };

  void _list(List<FileEntry> entries) {
    files = entries;
    status = List.filled(entries.length, FileStatus.queued);
    done = List.filled(entries.length, 0);
    savedAs.clear();
    problems.clear();
  }

  void _change(TransferView v, List<FileChange> changes) {
    _view = v;
    for (final c in changes) {
      if (c.index >= files.length) continue;
      status[c.index] = c.status;
      done[c.index] = c.doneBytes;
      if (c.savedAs != null) savedAs[c.index] = c.savedAs!;
      if (c.problem != null) problems[c.index] = c.problem!;
    }
    notifyListeners();
  }

  Past toPast(double seconds) => Past(
    id: id,
    peerId: view.peerId,
    peerName: view.peerName,
    peerOs: view.peerOs,
    outgoing: view.outgoing,
    at: DateTime.now(),
    state: view.state,
    bytes: view.doneBytes,
    fileCount: files.length,
    seconds: seconds,
    files: [
      for (var i = 0; i < files.length && i < Past.maxFiles; i++)
        PastFile(files[i].path, files[i].size, savedAs[i]),
    ],
  );
}

/// The app: owns the engine and everything the screens show.
class Ks with WidgetsBindingObserver {
  Ks({required this.settings, required this.history, this.saveFolder = ''});

  final Settings settings;
  final History history;

  /// Where received files go now.
  String saveFolder;

  EngineHost? _engine;

  /// This device. Its id is the hex of its public key.
  final me = ValueNotifier<EngineReady?>(null);
  final peers = ValueNotifier<List<PeerView>>(const []);

  /// Newest first.
  final parcels = ValueNotifier<List<Parcel>>(const []);
  final invite = ValueNotifier<String?>(null);

  /// Set when the engine could not start at all.
  final fault = ValueNotifier<String?>(null);

  /// The Wi-Fi this phone made for others, while it exists.
  final hosted = ValueNotifier<Hosted?>(null);

  /// The page for devices without KarlShare, while it is open.
  final door = ValueNotifier<DoorView?>(null);

  /// The phone's own Wi-Fi switch and connection. Always fine elsewhere.
  final wifi = ValueNotifier<WifiState>((
    wifi: true,
    location: true,
    connected: true,
    hotspot: false,
  ));

  /// Makes a Wi-Fi with no router. Tests put their own here.
  Future<Hosted> Function() makeWifi = Android.instance.host;

  /// Asks Android for what it wants to be asked for.
  Permissions permissions = const Permissions();

  /// Files that came from another app's share sheet, waiting for a device.
  final shared = ValueNotifier<List<SourceItem>?>(null);

  /// Called when a transfer should be on screen, set by the app's frame.
  void Function(Parcel)? onShow;

  /// Called with the text of a `karlshare://` link.
  void Function(String link)? onLink;

  int androidVersion = 0;

  /// Opened by another app to do something, and not by a tap on its icon.
  bool calledFor = false;
  bool _inFront = true;
  int _requests = 0;
  final Map<int, Completer<ConnectResult>> _connecting = {};
  final Map<String, Stopwatch> _clocks = {};

  /// What this runs on. Tests change it to see a phone's screens.
  static String os = Platform.operatingSystem;
  static bool get isAndroid => os == 'android';
  static bool get isPhone => isAndroid || os == 'ios';

  // ---- starting ------------------------------------------------------------

  static Future<Ks> start() async {
    final phone = await Android.instance.start();
    final support = await getApplicationSupportDirectory();
    final documents = await getApplicationDocumentsDirectory();
    final settings = await Settings.load(model: phone?.model);
    final history = await History.open(support.path, documents.path);
    final ks = Ks(settings: settings, history: history)
      ..androidVersion = phone?.sdk ?? 0
      ..saveFolder = settings.saveFolder ?? await usualFolder();
    await ks._startEngine('${support.path}/engine');
    WidgetsBinding.instance.addObserver(ks);
    Android.instance.listen(ks._onAndroid);
    if (phone?.waiting case final waiting?) {
      ks.calledFor = true;
      unawaited(ks._onReceived(waiting));
    }
    unawaited(ks.refreshWifi());
    unawaited(ks._findApp());
    unawaited(Android.instance.multicast(true));
    return ks;
  }

  static Future<String> usualFolder() async {
    if (await Android.instance.saveFolder() case final folder?) return folder;
    if (Platform.isIOS) return (await getApplicationDocumentsDirectory()).path;
    final downloads = await getDownloadsDirectory();
    final base = downloads ?? await getApplicationDocumentsDirectory();
    return '${base.path}${Platform.pathSeparator}KarlShare';
  }

  String _folder = '';

  Future<void> retry() => _startEngine(_folder);

  Future<void> _startEngine(String folder) async {
    _folder = folder;
    fault.value = null;
    try {
      final engine = _engine = await EngineHost.start(
        EngineConfig(
          supportFolder: folder,
          saveFolder: saveFolder,
          name: settings.name,
          os: os,
          visible: settings.visible,
          // A small phone has few fast cores.
          workers: Platform.numberOfProcessors >= 6 ? 4 : 3,
        ),
      );
      engine.events.listen(onEvent);
    } on Object catch (e) {
      fault.value = '$e';
    }
  }

  void send(EngineCommand c) => _engine?.send(c);

  // ---- what the engine says ------------------------------------------------

  @visibleForTesting
  void onEvent(EngineEvent e) {
    switch (e) {
      case EngineReady():
        me.value = e;
      case PeersChanged():
        peers.value = e.peers;
      case TransferListed():
        _parcel(e.id)._list(e.files);
      case TransferChanged():
        _onChanged(_parcel(e.view.id), e);
      case TransferRemoved():
        _clocks.remove(e.id);
        parcels.value = [
          for (final p in parcels.value)
            if (p.id != e.id) p,
        ];
        _keepAwake();
      case InviteChanged():
        invite.value = e.link;
      case ConnectResult():
        _connecting.remove(e.request)?.complete(e);
      case OpenUri():
        Android.instance
            .openFd(e.uri)
            .then(
              (fd) => send(
                UriOpened(
                  e.request,
                  fd: fd,
                  problem: fd == null ? Problem.sourceMissing : null,
                ),
              ),
            );
      case DoorChanged():
        door.value = e.door;
        if (e.door == null) {
          _clearDoor();
          tidy();
        }
      case WantPicture():
        smallPicture(e.item).then((b) => send(PictureReady(e.request, b)));
      case FilesSaved():
        Android.instance.scan(e.paths);
      case EngineFault():
        debugPrint('engine: ${e.problem.name} ${e.detail}');
    }
  }

  Parcel _parcel(String id) {
    for (final p in parcels.value) {
      if (p.id == id) return p;
    }
    // Goes on the list once the engine has said how it stands.
    return _new[id] ??= Parcel(id);
  }

  final Map<String, Parcel> _new = {};

  void _onChanged(Parcel p, TransferChanged e) {
    final before = p._view?.state;
    final parcel = _new.remove(p.id) ?? p;
    parcel._change(e.view, e.files);
    if (before == null) parcels.value = [parcel, ...parcels.value];
    final state = e.view.state;
    if (before != state) {
      _onState(parcel, before);
      // The list decides by state where a transfer belongs.
      if (before != null) parcels.value = [...parcels.value];
    }
    _notify(parcel);
  }

  void _onState(Parcel p, TransferState? before) {
    final state = p.view.state;
    final clock = _clocks[p.id] ??= Stopwatch();
    state == TransferState.active ? clock.start() : clock.stop();

    if (state.isFinal) {
      final arrived = p.view.doneFiles > 0;
      if (state == TransferState.completed || arrived) {
        history.add(p.toPast(clock.elapsedMilliseconds / 1000));
      }
    }
    final wants =
        !p.view.outgoing &&
        (state == TransferState.confirming ||
            state == TransferState.asking ||
            (state == TransferState.active && before == null));
    if (wants) {
      if (_inFront) {
        _show(p);
      } else if (state == TransferState.asking) {
        Android.instance.ask(
          p.id,
          '${p.view.peerName} wants to send you ${count(p.files.length, 'file')}',
          '${sizeText(p.view.totalBytes)}. Tap to answer.',
        );
      }
    }
    if (before == TransferState.asking) Android.instance.unask();
    _keepAwake();
  }

  /// It is on the screen with the code. Nothing may cover that one: the next
  /// person is about to scan it.
  bool isAtDoor(Parcel p) => _doorOpen && p.view.viaBrowser;

  void _show(Parcel p) {
    if (isAtDoor(p) || (p.shown && !p.needsAnswer)) return;
    p.shown = true;
    onShow?.call(p);
  }

  // ---- keeping the device awake --------------------------------------------

  List<Parcel> get live => [
    for (final p in parcels.value)
      if (p.view.state.isLive) p,
  ];

  bool _awake = false;
  bool _lit = false;
  DateTime _toldAt = DateTime(0);
  TransferState? _toldState;

  void _keepAwake() {
    // Nobody can reach a page on a phone that has fallen asleep.
    final awake = live.isNotEmpty || _doorOpen;
    if (Platform.isAndroid && _lit != _doorOpen) {
      _lit = _doorOpen;
      WakelockPlus.toggle(enable: _lit).ignore();
    }
    if (awake == _awake) return;
    _awake = awake;
    if (Platform.isAndroid) {
      if (!awake) {
        Android.instance.idle();
        if (!_inFront) Android.instance.multicast(false);
      }
    } else {
      WakelockPlus.toggle(enable: awake).ignore();
    }
  }

  /// Progress in the notification: once a second is plenty.
  void _notify(Parcel p) {
    if (!Platform.isAndroid) return;
    final all = live;
    if (all.isEmpty) return;
    final now = DateTime.now();
    final same = p.view.state == _toldState;
    if (same && now.difference(_toldAt).inMilliseconds < 1000) return;
    _toldAt = now;
    _toldState = p.view.state;
    final v = all.first.view;
    final more = all.length > 1 ? ' and ${all.length - 1} more' : '';
    Android.instance.working(
      id: v.id,
      title:
          '${v.outgoing ? 'Sending to' : 'Receiving from'} ${v.peerName}$more',
      text: switch (v.state) {
        TransferState.active =>
          '${partText(v.doneBytes, v.totalBytes)}, ${leftText(v.secondsLeft).toLowerCase()}',
        TransferState.paused => 'Paused at ${(v.progress * 100).floor()}%',
        TransferState.reconnecting => 'Finding the other device again',
        TransferState.connecting => 'Connecting',
        _ => 'Waiting for an answer',
      },
      percent:
          v.state == TransferState.active || v.state == TransferState.paused
          ? (v.progress * 100).floor()
          : -1,
      paused: v.state == TransferState.paused,
    );
  }

  // ---- what the phone says -------------------------------------------------

  void _onAndroid(String event, Object? value) {
    switch (event) {
      case 'received':
        _onReceived(value! as Map<Object?, Object?>);
      case 'action':
        final m = value! as Map<Object?, Object?>;
        final id = m['id'] as String?;
        if (id == null) return;
        send(switch (m['do']) {
          'pause' => Pause(id),
          'resume' => Resume(id),
          _ => Cancel(id),
        });
      case 'network':
        send(const NetworkChanged());
        unawaited(refreshWifi());
      case 'switches':
        unawaited(refreshWifi());
      case 'unhosted':
        hosted.value = null;
        send(const NetworkChanged());
        _offer();
      case 'left':
        send(const NetworkChanged());
    }
  }

  Future<void> _onReceived(Map<Object?, Object?> m) async {
    if (m['link'] case final String link) {
      onLink == null ? _pendingLink = link : onLink!(link);
    } else if (m['uris'] case final List<Object?> uris) {
      final items = await Android.instance.describe(uris.cast<String>());
      if (items.isNotEmpty) shared.value = items;
    } else if (m['open'] case final String id) {
      for (final p in parcels.value) {
        if (p.id == id && !isAtDoor(p)) {
          p.shown = true;
          onShow?.call(p);
        }
      }
    }
  }

  String? _pendingLink;

  /// A link that opened the app before there was a screen for it.
  String? takeLink() {
    final link = _pendingLink;
    _pendingLink = null;
    return link;
  }

  Future<void> refreshWifi() async {
    if (Platform.isAndroid) wifi.value = await Android.instance.wifi();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!isPhone) return;
    final front = state == AppLifecycleState.resumed;
    if (front == _inFront || state == AppLifecycleState.inactive) return;
    _inFront = front;
    if (front) {
      Android.instance
        ..multicast(true)
        ..unask();
      send(const NetworkChanged());
      unawaited(refreshWifi());
      for (final p in parcels.value) {
        if (p.needsAnswer && !p.view.outgoing) _show(p);
      }
    } else if (live.isEmpty) {
      Android.instance.multicast(false);
    }
  }

  // ---- what the screens ask for --------------------------------------------

  /// Sends [items] and returns the transfer to look at.
  Parcel sendFiles(Target target, List<SourceItem> items) {
    unawaited(_mayNotify());
    final id = newTransferId();
    final p = Parcel(id)
      ..sources = items
      ..shown = true;
    final to = switch (target) {
      ToPeer(:final id) => peerById(id),
      _ => null,
    };
    // Something to show at once; the engine takes over in a moment.
    p
      .._list([for (final i in items) FileEntry(i.name, i.size, i.modified)])
      .._view = TransferView(
        id: id,
        outgoing: true,
        peerId: to?.id ?? '',
        peerName: to?.name ?? '',
        peerOs: to?.os ?? '',
        state: TransferState.connecting,
        fileCount: items.length,
        totalBytes: items.fold(0, (n, i) => n + (i.size > 0 ? i.size : 0)),
        doneBytes: 0,
        doneFiles: 0,
        startedAt: DateTime.now(),
      );
    parcels.value = [p, ...parcels.value];
    _keepAwake();
    send(Send(id, target, items));
    return p;
  }

  PeerView? peerById(String id) {
    for (final p in peers.value) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> accept(Parcel p, {bool always = false}) async {
    if (!await maySave()) return;
    unawaited(_mayNotify());
    send(Accept(p.id, always: always));
  }

  Future<ConnectResult> connect(Target target) {
    final n = ++_requests;
    final done = _connecting[n] = Completer();
    send(Connect(n, target));
    return done.future.timeout(
      const Duration(seconds: 25),
      onTimeout: () {
        _connecting.remove(n);
        return ConnectResult(n, problem: Problem.unreachable);
      },
    );
  }

  /// Finished with looking at it.
  void dismiss(Parcel p) {
    if (p.view.state.isFinal || p.view.state == TransferState.failed) {
      send(Dismiss(p.id));
    }
  }

  void rename(String name) {
    settings.name = name;
    send(SetName(settings.name));
  }

  void setVisible(bool v) {
    settings.visible = v;
    send(SetVisible(v));
  }

  Future<void> setSaveFolder(String? folder) async {
    settings.saveFolder = folder;
    saveFolder = folder ?? await usualFolder();
    send(SetSaveFolder(saveFolder));
  }

  // ---- permissions ---------------------------------------------------------

  /// Before Android 10 an app has to ask before writing to Downloads.
  Future<bool> maySave() async {
    if (!Platform.isAndroid || androidVersion >= 30) return true;
    final s = await Permission.storage.request();
    if (s.isPermanentlyDenied) await openAppSettings();
    return s.isGranted;
  }

  /// Android keeps photos and videos apart, though it asks about both at once.
  /// Whoever has allowed all of one is not asked again for the other, but it
  /// has to be asked for: until then it looks as if there were none.
  Future<void> seeBothKinds() async {
    if (!isAndroid || androidVersion < 33) return;
    final photos = await Permission.photos.isGranted;
    final videos = await Permission.videos.isGranted;
    if (photos == videos) return;
    await (photos ? Permission.videos : Permission.photos).request();
  }

  /// Asked for when it first matters. A "no" changes nothing but the
  /// notification.
  Future<void> _mayNotify() async {
    if (Platform.isAndroid && androidVersion >= 33) {
      await Permission.notification.request();
    }
  }

  // ---- being found without a shared network --------------------------------

  /// Makes a code that says who we are and, with [network], how to reach us.
  void createInvite([Hosted? network]) => send(
    CreateInvite(
      ssid: network?.ssid,
      password: network?.password,
      addresses: [?network?.ip],
    ),
  );

  Future<Hosted> host() async {
    if (Platform.isAndroid) {
      final need = androidVersion >= 33 ? Need.nearby : Need.location;
      if (!await permissions.has(need)) return const Hosted.no('permission');
    }
    final made = await makeWifi();
    if (made.problem == null) {
      hosted.value = made;
      send(const NetworkChanged());
      if (_inviting) createInvite(made);
      _offer();
    }
    return made;
  }

  bool _inviting = false;

  /// The Receive screen is open.
  void startInviting() {
    _inviting = true;
    createInvite(hosted.value);
  }

  void stopInviting() {
    _inviting = false;
    send(const RevokeInvite());
    tidy();
  }

  /// Gives the phone its Wi-Fi back once nothing needs ours.
  void tidy() {
    if (_inviting || _doorOpen || live.isNotEmpty) return;
    unawaited(unhost());
    if (Platform.isAndroid) unawaited(Android.instance.leave());
  }

  Future<void> unhost() async {
    if (hosted.value == null) return;
    hosted.value = null;
    await Android.instance.unhost();
    send(const NetworkChanged());
    _offer();
  }

  // ---- devices without KarlShare -------------------------------------------

  /// The screen that has it open. The one before may leave later than the next
  /// one comes, and must not close it then.
  Object? _doorOf;
  bool get _doorOpen => _doorOf != null;

  /// KarlShare itself, as something to give away. Null where that cannot be:
  /// a computer has it when it was put next to the app.
  final app = ValueNotifier<SourceItem?>(null);

  /// This phone has Quick Share, which reaches another one without a network.
  final quick = ValueNotifier(false);

  /// Opens it with KarlShare inside. False when it did not open.
  Future<bool> Function() giveAway = Android.instance.giveAway;

  Future<void> _findApp() async {
    if (Platform.isAndroid) {
      final own = await Android.instance.self();
      quick.value = own?.quick ?? false;
      app.value = own?.app;
      return;
    }
    final slash = Platform.pathSeparator;
    final folder = File(Platform.resolvedExecutable).parent.path;
    // A Mac allows nothing but programs next to the program.
    final apk = Platform.isMacOS
        ? File('${File(folder).parent.path}/Resources/KarlShare.apk')
        : File('$folder${slash}data${slash}KarlShare.apk');
    if (!Platform.isIOS && apk.existsSync()) {
      app.value = SourceItem(location: apk.path, name: 'KarlShare.apk');
    }
  }

  bool _isGift = false;

  /// Takes it into the hand, or puts it back.
  void hold(bool held) => send(HoldInHand(held));

  /// What is on the page, for whoever opens it.
  List<SourceItem> offered = const [];
  Map<String, PageFile>? _page;

  /// Opens a page on this device that any phone nearby can open in its browser.
  /// With [gift] it hands over KarlShare itself.
  Future<void> openDoor(
    Object screen,
    List<SourceItem> items, {
    bool gift = false,
  }) async {
    _doorOf = screen;
    _isGift = gift;
    offered = items;
    _keepAwake();
    // Nobody is asked about each file that comes in through it.
    unawaited(maySave());
    unawaited(_mayNotify());
    _page ??= await loadPage();
    _offer();
  }

  void offerMore(List<SourceItem> more) {
    final there = {for (final i in offered) i.location};
    offered = [
      ...offered,
      for (final i in more)
        if (there.add(i.location)) i,
    ];
    _offer();
  }

  void _offer() {
    if (!_doorOpen || _page == null) return;
    send(
      OpenDoor(
        items: offered,
        page: _page!,
        addresses: [?hosted.value?.ip],
        app: _isGift ? app.value : null,
        isGift: _isGift,
      ),
    );
  }

  /// What is moving still arrives; after that the page is gone.
  void closeDoor(Object screen) {
    if (!identical(_doorOf, screen)) return;
    _doorOf = null;
    offered = const [];
    send(const CloseDoor());
    _clearDoor();
    _keepAwake();
    tidy();
  }

  /// Until then the screen says what each of them took and sent.
  void _clearDoor() {
    for (final p in parcels.value) {
      if (p.view.viaBrowser && p.view.state.isFinal) dismiss(p);
    }
  }
}

/// Finds the app from any screen.
class KsScope extends InheritedWidget {
  const KsScope({super.key, required this.ks, required super.child});

  final Ks ks;

  @override
  bool updateShouldNotify(KsScope old) => old.ks != ks;
}

extension KsOf on BuildContext {
  Ks get ks => getInheritedWidgetOfExactType<KsScope>()!.ks;
}
