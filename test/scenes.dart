import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karlshare/core/android.dart';
import 'package:karlshare/core/history.dart';
import 'package:karlshare/core/ks.dart';
import 'package:karlshare/core/needs.dart';
import 'package:karlshare/core/settings.dart';
import 'package:karlshare/design/theme.dart';
import 'package:karlshare/design/weave.dart';
import 'package:karlshare/screens/door.dart';
import 'package:karlshare/screens/give.dart';
import 'package:karlshare/screens/give_quick.dart';
import 'package:karlshare/screens/history.dart';
import 'package:karlshare/screens/home.dart';
import 'package:karlshare/screens/line.dart';
import 'package:karlshare/screens/ready.dart';
import 'package:karlshare/screens/receive.dart';
import 'package:karlshare/screens/settings.dart';
import 'package:karlshare/screens/transfer.dart';
import 'package:karlshare/screens/welcome.dart';
import 'package:karlshare/screens/who.dart';
import 'package:karlshare_engine/karlshare_engine.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every screen in every state it can be in, with made-up people. The tests
/// draw each of them on a phone and a computer, light and dark, which fails
/// when anything overflows or throws, and leaves the pictures in
/// `build/screens/` to be looked at.
typedef Scene = (String name, FutureOr<Widget> Function(Ks ks));

String _id(int n) => [
  for (var i = 0; i < 32; i++)
    ((n * 37 + i * 91) % 256).toRadixString(16).padLeft(2, '0'),
].join();

final _me = _id(3);

PeerView person(
  int n,
  String name,
  String os, {
  bool outdated = false,
  bool paired = true,
  bool nearby = true,
}) => PeerView(
  id: _id(n),
  name: name,
  os: os,
  nearby: nearby,
  paired: paired,
  outdated: outdated,
  addresses: const ['192.168.1.24'],
);

final people = [
  person(11, 'Ama', 'android'),
  person(12, "Kofi's laptop", 'linux'),
  person(15, 'Esi', 'ios', paired: false),
  person(19, 'Samsung Galaxy A14 of Nana Yaa', 'android'),
];

const _files = [
  ('Makola market/IMG_2041.jpg', 4200000),
  ('Makola market/IMG_2042.jpg', 3900000),
  ('Wedding highlights final.mp4', 1840000000),
  ('Budget 2027.xlsx', 88000),
  (
    'Project report with a very long name that has to be cut somewhere.pdf',
    5100000,
  ),
  ('Highlife mix.mp3', 11800000),
  ('KarlShare.apk', 24000000),
];

Uint8List _picture(double done) {
  final r = Random(5);
  return Uint8List.fromList([
    for (var i = 0; i < pictureCells; i++)
      i < done * pictureCells
          ? 255
          : done > 0 && i < done * pictureCells + 8 && r.nextBool()
          ? r.nextInt(255)
          : 0,
  ]);
}

/// A transfer, told to the app the way the engine tells it.
Parcel transfer(
  Ks ks,
  TransferState state, {
  bool outgoing = true,
  double done = 0,
  String? code,
  Problem? problem,
  int skipped = 0,
  bool pausedByPeer = false,
  double speed = 71.4e6,
  int files = 7,
  String id = 'one',
  PeerView? peer,
  bool viaBrowser = false,
}) {
  final who = peer ?? people.first;
  final list = [for (final f in _files.take(files)) FileEntry(f.$1, f.$2, 0)];
  final total = list.fold(0, (n, f) => n + f.size);
  final bytes = (total * done).round();
  var left = bytes;
  final changes = <FileChange>[];
  var finished = 0;
  for (var i = 0; i < list.length; i++) {
    final got = min(left, list[i].size);
    left -= got;
    final full = got == list[i].size && done > 0;
    final lost = skipped > 0 && i == list.length - 1;
    if (full && !lost) finished++;
    changes.add(
      FileChange(
        i,
        got,
        lost
            ? FileStatus.skipped
            : full
            ? FileStatus.done
            : got > 0
            ? FileStatus.moving
            : FileStatus.queued,
        problem: lost ? Problem.corrupted : null,
        savedAs: full && !lost && !outgoing
            ? '/tmp/none/${list[i].path}'
            : null,
      ),
    );
  }
  ks
    ..onEvent(TransferListed(id, list))
    ..onEvent(
      TransferChanged(
        TransferView(
          id: id,
          outgoing: outgoing,
          peerId: who.id,
          peerName: who.name,
          peerOs: who.os,
          state: state,
          fileCount: list.length,
          totalBytes: total,
          doneBytes: bytes,
          doneFiles: finished,
          startedAt: DateTime(2026),
          skippedFiles: skipped,
          speed: state == TransferState.active ? speed : 0,
          averageSpeed: 68.2e6,
          secondsLeft: state == TransferState.active && speed > 1024
              ? 16
              : null,
          code: code,
          problem: problem,
          pausedByPeer: pausedByPeer,
          picture: _picture(done),
          viaBrowser: viaBrowser,
        ),
        changes,
      ),
    );
  return ks.parcels.value.firstWhere((p) => p.id == id);
}

List<Past> past() => [
  for (final (i, (who, out, count, mb, ago)) in [
    (0, true, 7, 1889.0, 0),
    (1, false, 1, 24.0, 0),
    (3, false, 48, 312.0, 1),
    (2, true, 3, 8.4, 1),
    (0, false, 2, 5120.0, 6),
  ].indexed)
    Past(
      id: 'past$i',
      peerId: people[who].id,
      peerName: people[who].name,
      peerOs: people[who].os,
      outgoing: out,
      at: DateTime(
        2026,
        12,
        27,
        15,
        20,
      ).subtract(Duration(days: ago, minutes: i * 47)),
      state: i == 3 ? TransferState.cancelled : TransferState.completed,
      bytes: (mb * 1e6).round(),
      fileCount: count,
      seconds: mb / 60,
      files: [
        for (final f in _files.take(count))
          PastFile(f.$1, f.$2, out ? null : '/tmp/none/${f.$1}'),
      ],
    ),
];

final link = 'karlshare://join?${'d' * 120}';

/// What the picture in the README offers to an iPhone.
const _christmas = [
  ('IMG_20261224_181022.jpg', 48770),
  ('IMG_20261224_181122.jpg', 57210),
  ('IMG_20261224_181222.jpg', 48120),
  ('IMG_20261224_181322.jpg', 52480),
  ('IMG_20261224_181422.jpg', 50960),
  ('IMG_20261224_181522.jpg', 55340),
  ('IMG_20261224_181622.jpg', 49020),
  ('Family dinner.mp4', 9820000),
  ('Admission letter.pdf', 3400000),
];

/// The page for devices without KarlShare, open for [guests].
DoorPage door(
  Ks ks, {
  int files = 9,
  List<GuestView> guests = const [],
  List<String> addresses = const ['192.168.1.20:8990'],
  int missing = 0,
}) {
  final items = [
    for (final f in _christmas.take(files))
      SourceItem(location: '/${f.$1}', name: f.$1, size: f.$2),
  ];
  ks.onEvent(
    DoorChanged(
      DoorView(
        addresses: addresses,
        secret: 'kx77Eq8k8png',
        digits: '482913',
        guests: guests,
        fileCount: files,
        totalBytes: items.fold(0, (n, i) => n + i.size),
        missing: missing,
      ),
    ),
  );
  return DoorPage(items);
}

final iPhone = person(23, 'iPhone', 'ios');

/// In the order in which they came.
final _phones = [
  GuestView(id: iPhone.id, name: 'iPhone', os: 'ios', here: true),
  GuestView(id: _id(27), name: 'iPhone 2', os: 'ios', here: true),
  GuestView(id: _id(28), name: 'iPad', os: 'ios', here: false),
  GuestView(id: _id(29), name: 'iPhone 3', os: 'ios', here: true),
];

/// Two are at it, one has sent twice and saved something, one has left.
DoorPage busyDoor(Ks ks) {
  Ks.os = 'android';
  Parcel moves(
    String id,
    int phone,
    TransferState state, {
    double done = 1,
    int files = 3,
    bool outgoing = false,
    Problem? problem,
  }) => transfer(
    ks,
    state,
    id: id,
    done: done,
    files: files,
    outgoing: outgoing,
    problem: problem,
    peer: PeerView(id: _phones[phone].id, name: _phones[phone].name, os: 'ios'),
    viaBrowser: true,
  );
  moves('saving', 0, TransferState.active, done: .43, outgoing: true);
  moves('first', 1, TransferState.completed, files: 4);
  moves('second', 1, TransferState.completed, files: 2);
  moves('took', 1, TransferState.completed, outgoing: true);
  moves('gone', 2, TransferState.completed, files: 1, outgoing: true);
  moves('sending', 3, TransferState.active, done: .72, files: 6);
  return door(ks, guests: _phones, missing: 2);
}

const _direct = Hosted(
  ssid: 'AndroidShare_4821',
  password: 'k7wq2m9xp3',
  ip: '192.168.49.1',
);

/// Android's answers, made up.
class Answers extends Permissions {
  Answers({this.allowed = const {}, this.next = false, this.settled = false});

  final Set<Need> allowed;
  bool next;
  bool settled;
  final opened = <String>[];

  @override
  Future<bool> has(Need n) async => allowed.contains(n);
  @override
  Future<({bool yes, bool settled})> ask(Need n) async =>
      (yes: next, settled: settled);
  @override
  Future<void> open(String settings) async => opened.add(settings);
}

/// The screen that asks for what is missing, for a phone that has the rest.
Future<Widget> _ready(
  Ks ks,
  Purpose purpose, {
  int sdk = 36,
  Set<Need> allowed = const {},
  bool wifi = false,
  bool location = true,
  Need? refused,
}) async {
  Ks.os = 'android'; // On the wide screen this is a tablet.
  ks
    ..androidVersion = sdk
    ..permissions = Answers(allowed: allowed, settled: refused != null)
    ..wifi.value = (
      wifi: wifi,
      location: location,
      connected: false,
      hotspot: false,
    );
  final r = Readiness(ks, purpose);
  await r.check();
  if (refused != null) await r.fix(refused);
  return Ready(r, onReady: () {});
}

/// Handing over KarlShare itself. [touched] is which hand it was put down from.
GivePage give(
  Ks ks, {
  bool isHere = true,
  int touched = 0,
  int hand = 0,
  List<GuestView> more = const [],
}) {
  ks
    ..app.value = const SourceItem(location: '/base.apk', name: 'KarlShare.apk')
    ..onEvent(
      DoorChanged(
        DoorView(
          addresses: const ['192.168.1.20:8990'],
          secret: 'kx77Eq8k8png',
          digits: '482913',
          guests: [
            ...more,
            if (isHere)
              GuestView(
                id: android.id,
                name: android.name,
                os: 'android',
                here: true,
                touched: touched,
              ),
          ],
          fileCount: 0,
          totalBytes: 0,
          hand: hand,
        ),
      ),
    );
  return const GivePage();
}

/// An Android phone's browser.
final android = person(31, 'Android phone', 'android');

Parcel gets(Ks ks, TransferState state, double done) => transfer(
  ks,
  state,
  id: 'app',
  done: done,
  files: 1,
  peer: android,
  viaBrowser: true,
);

final List<Scene> scenes = [
  ('welcome', (ks) => const Welcome()),
  (
    'home_alone',
    (ks) {
      ks.onEvent(const PeersChanged([]));
      return const Home();
    },
  ),
  (
    'home_alone_give',
    (ks) {
      give(ks);
      ks.onEvent(const PeersChanged([]));
      return const Home();
    },
  ),
  ('home_people', (ks) => const Home()),
  (
    'home_history',
    (ks) {
      past().reversed.forEach(ks.history.add);
      return const Home();
    },
  ),
  (
    'home_busy',
    (ks) {
      past().reversed.forEach(ks.history.add);
      transfer(ks, TransferState.active, done: .43);
      transfer(
        ks,
        TransferState.asking,
        outgoing: false,
        id: 'two',
        peer: people[1],
      );
      return const Home();
    },
  ),
  (
    'home_offline',
    (ks) {
      ks
        ..onEvent(const PeersChanged([]))
        ..wifi.value = (
          wifi: false,
          location: true,
          connected: false,
          hotspot: false,
        );
      return const Home();
    },
  ),
  (
    'home_fault',
    (ks) {
      ks
        ..onEvent(const PeersChanged([]))
        ..fault.value = 'Address already in use';
      return const Home();
    },
  ),
  (
    'who',
    (ks) => Who([
      for (final f in _files)
        SourceItem(location: '/${f.$1}', name: f.$1, size: f.$2),
    ]),
  ),
  ('ready_receive', (ks) => _ready(ks, Purpose.host)),
  (
    'ready_receive_enough',
    (ks) => _ready(ks, Purpose.host, allowed: {Need.nearby}),
  ),
  (
    'ready_receive_android_12',
    (ks) => _ready(
      ks,
      Purpose.host,
      sdk: 31,
      allowed: {Need.location},
      location: false,
      wifi: true,
    ),
  ),
  (
    'ready_scan_refused',
    (ks) => _ready(ks, Purpose.scan, refused: Need.camera),
  ),
  (
    'ready_done',
    (ks) => _ready(ks, Purpose.scan, allowed: {Need.camera}, wifi: true),
  ),
  (
    'receive',
    (ks) {
      ks.onEvent(InviteChanged(link));
      return const Receive();
    },
  ),
  (
    'receive_hotspot',
    (ks) {
      Ks.os = 'android';
      ks
        ..wifi.value = (
          wifi: true,
          location: true,
          connected: true,
          hotspot: true,
        )
        ..onEvent(InviteChanged(link));
      return const Receive();
    },
  ),
  (
    'receive_direct',
    (ks) {
      ks
        ..hosted.value = _direct
        ..onEvent(InviteChanged(link));
      return const Receive();
    },
  ),
  ('door', door),
  ('door_receive', (ks) => door(ks, files: 0)),
  (
    'door_join',
    (ks) {
      Ks.os = 'android';
      ks.hosted.value = _direct;
      return door(ks, addresses: const ['192.168.49.1:8990']);
    },
  ),
  ('door_here', (ks) => door(ks, guests: _phones.take(1).toList())),
  ('door_busy', busyDoor),
  (
    'door_full',
    (ks) {
      transfer(
        ks,
        TransferState.failed,
        done: .43,
        files: 3,
        outgoing: false,
        peer: iPhone,
        problem: Problem.storageFull,
        viaBrowser: true,
      );
      return door(ks, guests: _phones.take(1).toList());
    },
  ),
  ('door_offline', (ks) => door(ks, addresses: const [])),
  ('give_quick', (ks) => const QuickGivePage()),
  ('give_quick_hand', (ks) => const QuickGivePage(start: Giving.hand)),
  ('give_quick_theirs', (ks) => const QuickGivePage(start: Giving.theirs)),
  ('give_code', (ks) => give(ks, isHere: false)),
  (
    'give_join',
    (ks) {
      Ks.os = 'android';
      ks.hosted.value = _direct;
      return give(ks, isHere: false);
    },
  ),
  ('give_cloth', (ks) => give(ks, more: _phones.take(1).toList())),
  (
    'give_moving',
    (ks) {
      gets(ks, TransferState.active, .43);
      return give(ks, touched: 1);
    },
  ),
  (
    'give_done',
    (ks) {
      gets(ks, TransferState.completed, 1);
      return give(ks, touched: 1);
    },
  ),
  (
    't_browser_asleep',
    (ks) => TransferPage(
      transfer(
        ks,
        TransferState.reconnecting,
        done: .43,
        outgoing: false,
        peer: iPhone,
        viaBrowser: true,
      ),
    ),
  ),
  (
    't_connecting',
    (ks) => TransferPage(transfer(ks, TransferState.connecting)),
  ),
  (
    't_digits_out',
    (ks) => TransferPage(
      transfer(ks, TransferState.confirming, code: '482913', peer: people[2]),
    ),
  ),
  (
    't_digits_in',
    (ks) => TransferPage(
      transfer(
        ks,
        TransferState.confirming,
        code: '482913',
        outgoing: false,
        peer: people[2],
      ),
    ),
  ),
  ('t_waiting', (ks) => TransferPage(transfer(ks, TransferState.waiting))),
  (
    't_asking',
    (ks) => TransferPage(transfer(ks, TransferState.asking, outgoing: false)),
  ),
  (
    't_asking_digits',
    (ks) => TransferPage(
      transfer(
        ks,
        TransferState.asking,
        outgoing: false,
        code: '482913',
        peer: people[3],
      ),
    ),
  ),
  (
    't_asking_full',
    (ks) => TransferPage(
      transfer(
        ks,
        TransferState.asking,
        outgoing: false,
        problem: Problem.storageFull,
      ),
    ),
  ),
  (
    't_sending',
    (ks) => TransferPage(transfer(ks, TransferState.active, done: .43)),
  ),
  (
    't_stalled',
    (ks) =>
        TransferPage(transfer(ks, TransferState.active, done: .43, speed: 155)),
  ),
  (
    't_receiving',
    (ks) => TransferPage(
      transfer(
        ks,
        TransferState.active,
        done: .82,
        outgoing: false,
        peer: people[3],
      ),
    ),
  ),
  (
    't_paused',
    (ks) => TransferPage(
      transfer(ks, TransferState.paused, done: .43, pausedByPeer: true),
    ),
  ),
  (
    't_reconnecting',
    (ks) => TransferPage(transfer(ks, TransferState.reconnecting, done: .43)),
  ),
  (
    't_failed',
    (ks) => TransferPage(
      transfer(
        ks,
        TransferState.failed,
        done: .43,
        problem: Problem.connectionLost,
      ),
    ),
  ),
  (
    't_unreachable',
    (ks) => TransferPage(
      transfer(ks, TransferState.failed, problem: Problem.unreachable)
        ..sources = const [],
    ),
  ),
  (
    't_sent',
    (ks) => TransferPage(transfer(ks, TransferState.completed, done: 1)),
  ),
  (
    't_received',
    (ks) => TransferPage(
      transfer(ks, TransferState.completed, done: 1, outgoing: false),
    ),
  ),
  (
    't_received_part',
    (ks) => TransferPage(
      transfer(
        ks,
        TransferState.completed,
        done: 1,
        outgoing: false,
        skipped: 1,
      ),
    ),
  ),
  ('t_declined', (ks) => TransferPage(transfer(ks, TransferState.declined))),
  (
    't_cancelled',
    (ks) => TransferPage(transfer(ks, TransferState.cancelled, done: .3)),
  ),
  (
    'history',
    (ks) {
      past().reversed.forEach(ks.history.add);
      return const HistoryPage();
    },
  ),
  ('history_empty', (ks) => const HistoryPage()),
  ('past', (ks) => PastPage(past().first)),
  ('settings', (ks) => const SettingsPage()),
  ('sheet_peer', (ks) => _Opened((c) => showPeer(c, people.first))),
  (
    'sheet_guest',
    (ks) {
      busyDoor(ks);
      final by = [
        for (final p in ks.parcels.value)
          if (p.view.peerId == _phones[1].id || p.id == 'sending') p,
      ];
      return _Opened((c) => showGuest(c, _phones[1], by));
    },
  ),
  (
    'sheet_outdated',
    (ks) => _Opened(
      (c) => showPeer(c, person(31, 'Old Tecno', 'android', outdated: true)),
    ),
  ),
  ('dialog_address', (ks) => _Opened((c) => askForAddress(c))),
];

/// Opens a sheet or dialog over the home screen.
class _Opened extends StatefulWidget {
  const _Opened(this.open);
  final void Function(BuildContext) open;

  @override
  State<_Opened> createState() => _OpenedState();
}

class _OpenedState extends State<_Opened> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.open(context));
  }

  @override
  Widget build(BuildContext context) => const Home();
}

Future<void> loadFonts() async {
  final list =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final f in list.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(f['family'] as String);
    for (final a in (f['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(a['asset'] as String));
    }
    await loader.load();
  }
  for (final p in [
    _me,
    for (final p in people) p.id,
    for (final p in _phones) p.id,
    _id(31),
  ]) {
    await Weave.of(p);
  }
}

Future<Ks> madeUp() async {
  SharedPreferences.setMockInitialValues({
    'profile_name': 'Karlson',
    'welcomed': true,
  });
  final settings = await Settings.load();
  return Ks(
      settings: settings,
      history: History.inMemory(),
      saveFolder: '/home/karlson/Downloads/KarlShare',
    )
    ..onEvent(
      EngineReady(
        id: _me,
        controlPort: 8988,
        dataPort: 8989,
        addresses: const ['192.168.1.20'],
      ),
    )
    ..onEvent(PeersChanged(people));
}

/// Shows one of the [scenes] and waits until every cloth has come to rest.
Future<GlobalKey> show(
  WidgetTester tester,
  Scene scene,
  Size size, {
  required String os,
  Brightness brightness = Brightness.light,
  double scale = 1,
  double text = 1,
  EdgeInsets inset = EdgeInsets.zero,
  int frames = 170,
}) async {
  Ks.os = os;
  tester.view
    ..physicalSize = size * scale
    ..devicePixelRatio = scale
    ..padding = FakeViewPadding(
      top: inset.top * scale,
      bottom: inset.bottom * scale,
    );
  tester.platformDispatcher
    ..platformBrightnessTestValue = brightness
    ..textScaleFactorTestValue = text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final ks = (await tester.runAsync(madeUp))!;
  final page = await scene.$2(ks);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: KsScope(
        ks: ks,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ksTheme(Dyes.light, Brightness.light),
          darkTheme: ksTheme(Dyes.dark, Brightness.dark),
          home: page,
        ),
      ),
    ),
  );
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  return key;
}

Future<void> leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

/// Draws all [scenes] at [size] in both themes.
void drawAll(
  String device,
  Size size, {
  required String os,
  double scale = 2,
  EdgeInsets inset = EdgeInsets.zero,
}) {
  final only = Platform.environment['ONLY']?.split(',');
  final out = Directory('build/screens')..createSync(recursive: true);
  setUpAll(loadFonts);

  for (final scene in scenes) {
    if (only != null && !only.contains(scene.$1)) continue;
    for (final brightness in Brightness.values.reversed) {
      testWidgets('${scene.$1} on a $device, ${brightness.name}', (
        tester,
      ) async {
        final key = await show(
          tester,
          scene,
          size,
          os: os,
          brightness: brightness,
          scale: scale,
          inset: inset,
        );
        await tester.runAsync(() async {
          final box =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await box.toImage(
            pixelRatio: device == 'phone' ? 1.5 : 1,
          );
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            '${out.path}/${scene.$1}_${device}_${brightness.name}.png',
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
        await leave(tester);
      });
    }
  }
}
