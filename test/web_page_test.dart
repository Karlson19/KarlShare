import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karlshare/app.dart';
import 'package:karlshare/core/android.dart';
import 'package:karlshare/core/ks.dart';
import 'package:karlshare/core/needs.dart';
import 'package:karlshare/core/page.dart';
import 'package:karlshare/design/weave.dart';
import 'package:karlshare/screens/door.dart';
import 'package:karlshare/screens/receive.dart';
import 'package:karlshare/screens/transfer.dart';
import 'package:karlshare/screens/who.dart';
import 'package:karlshare_engine/karlshare_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'scenes.dart';

/// The page for devices without KarlShare, seen from the app. How files travel
/// through it is in the engine's own tests.
void main() {
  setUpAll(loadFonts);

  SourceItem file(String name) =>
      SourceItem(location: '/photos/$name', name: name, size: 1000);

  test('carries everything it asks for', () async {
    final page = await loadPage();
    String text(String name) => utf8.decode(page[name]!.bytes);
    final asked = {
      for (final from in ['index.html', 'page.css'])
        for (final m in RegExp(r'/a/([\w.]+)').allMatches(text(from))) m[1],
      for (final m in RegExp(r"from '\./([\w.]+)'").allMatches(text('page.js')))
        m[1],
    };
    expect(asked, containsAll(['page.css', 'page.js', 'onest.ttf']));
    expect(page.keys, containsAll(asked));
    // Whoever opens it may have no internet at all.
    for (final name in ['index.html', 'page.css', 'page.js', 'cloth.js']) {
      final far = RegExp(r'https?://[^\s"`)]+').allMatches(text(name));
      expect(
        {for (final m in far) m[0]}
          ..removeWhere((u) => u!.startsWith('http://www.w3.org/2000/svg')),
        isEmpty,
        reason: name,
      );
    }
  });

  test('draws the same cloth for a device as the app does', () async {
    final ids = ['', 'x', _hex(1), _hex(2), _hex(77), _hex(140), _hex(201)];
    final ProcessResult drawn;
    try {
      drawn = await Process.run('node', [
        'tool/page_cloth.mjs',
        ...ids,
      ], stdoutEncoding: null);
    } on ProcessException {
      return markTestSkipped('needs Node to run the page\'s own code');
    }
    expect(drawn.stderr, isEmpty);
    final theirs = Uint8List.fromList(drawn.stdout as List<int>);
    var at = 0;
    for (final id in ids) {
      final ours = WeaveDesign.of(id).paintCloth();
      var worst = 0;
      for (var i = 0; i < ours.length; i++) {
        final off = (ours[i] - theirs[at + i]).abs();
        if (off > worst) worst = off;
      }
      // The two round in their own way.
      expect(worst, lessThanOrEqualTo(1), reason: id);
      at += ours.length;
    }
    expect(at, theirs.length);
  });

  test('gets small pictures, and nothing for what is no picture', () async {
    final photo = await smallPicture(
      SourceItem(
        location: '${Directory.current.path}/assets/icon/karlshare.png',
        name: 'karlshare.png',
      ),
    );
    expect(photo!.take(4), [0x89, 0x50, 0x4E, 0x47]);
    final size = ByteData.sublistView(photo, 16, 24);
    expect(size.getUint32(0), 280);
    for (final path in ['pubspec.yaml', 'not/there.jpg']) {
      expect(
        await smallPicture(
          SourceItem(location: '${Directory.current.path}/$path', name: path),
        ),
        isNull,
      );
    }
  });

  test('the Wi-Fi code survives odd names', () {
    expect(
      wifiCode(const Hosted(ssid: r'Ama;s "Wi\Fi"', password: 'a:b,c')),
      r'WIFI:T:WPA;S:Ama\;s \"Wi\\Fi\";P:a\:b\,c;;',
    );
  });

  testWidgets('files for an iPhone go on the page', (tester) async {
    late Ks ks;
    await show(
      tester,
      (
        'who',
        (k) {
          ks = k;
          return Who([file('a.jpg')]);
        },
      ),
      const Size(360, 780),
      os: 'android',
      frames: 20,
    );
    await tester.tap(find.text('To an iPhone'));
    await _settle(tester);
    expect(find.byType(DoorPage), findsOne);
    expect([for (final i in ks.offered) i.name], ['a.jpg']);

    // The same file twice is still one file.
    ks.offerMore([file('a.jpg'), file('b.jpg')]);
    expect([for (final i in ks.offered) i.name], ['a.jpg', 'b.jpg']);

    await tester.pageBack();
    await _settle(tester);
    expect(find.byType(Who), findsOne);
    expect(ks.offered, isEmpty);
    await leave(tester);
  });

  testWidgets('an own Wi-Fi comes first, and stays while the page is open', (
    tester,
  ) async {
    late Ks ks;
    await show(
      tester,
      (
        'receive',
        (k) {
          ks = k
            ..wifi.value = (
              wifi: true,
              location: true,
              connected: false,
              hotspot: false,
            )
            ..permissions = Answers(allowed: {...Need.values})
            ..androidVersion = 36
            ..makeWifi = () async => const Hosted(
              ssid: 'Direct',
              password: 'secret99',
              ip: '192.168.49.1',
            );
          return const Receive();
        },
      ),
      const Size(360, 780),
      os: 'android',
      frames: 20,
    );
    expect(ks.hosted.value?.ssid, 'Direct');
    await tester.scrollUntilVisible(
      find.text('From an iPhone'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('From an iPhone'));
    await _settle(tester);
    expect(find.text('First, join this Wi-Fi'), findsOne);
    ks.tidy();
    expect(ks.hosted.value, isNotNull);

    door(ks, files: 0, addresses: const ['192.168.49.1:8990']);
    await _settle(tester);
    await tester.tap(find.text('It has joined'));
    await _settle(tester);
    expect(find.text('Scan this with the iPhone'), findsOne);

    // Whoever is here has joined, whatever was tapped.
    await tester.tap(find.text('Show the Wi-Fi code'));
    await _settle(tester);
    expect(find.text('First, join this Wi-Fi'), findsOne);
    door(
      ks,
      files: 0,
      addresses: const ['192.168.49.1:8990'],
      guests: [GuestView(id: iPhone.id, name: 'iPhone', os: 'ios', here: true)],
    );
    await _settle(tester);
    expect(find.text('iPhone is here'), findsOne);
    await leave(tester);
  });

  testWidgets('what one of them took stays to be read', (tester) async {
    late Ks ks;
    await show(
      tester,
      (
        'door',
        (k) {
          ks = k;
          transfer(
            k,
            TransferState.completed,
            done: 1,
            files: 3,
            peer: iPhone,
            viaBrowser: true,
          );
          return door(
            k,
            guests: [
              GuestView(id: iPhone.id, name: 'iPhone', os: 'ios', here: true),
            ],
          );
        },
      ),
      const Size(360, 780),
      os: 'android',
      frames: 20,
    );
    await tester.scrollUntilVisible(
      find.text('Has 3 files of yours'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Has 3 files of yours'));
    await _settle(tester);
    expect(find.byType(TransferPage), findsOne);

    // Sending more to a browser is putting more on its page.
    openDoor(tester.element(find.byType(TransferPage)), [file('more.jpg')]);
    await _settle(tester);
    expect(find.byType(TransferPage), findsNothing);
    expect(find.byType(DoorPage), findsOne);
    expect(ks.offered.last.name, 'more.jpg');
    expect(ks.offered, hasLength(9 + 1));
    await leave(tester);
  });

  testWidgets('nothing covers the code while they send', (tester) async {
    Ks.os = 'android';
    tester.view
      ..physicalSize = const Size(375, 812)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final felt = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
        return null;
      },
    );
    final ks = (await tester.runAsync(madeUp))!;
    await tester.pumpWidget(KarlShareApp(ks));
    await _settle(tester);

    void sends(String id, TransferState state, double done) => transfer(
      ks,
      state,
      id: id,
      done: done,
      files: 3,
      outgoing: false,
      peer: iPhone,
      viaBrowser: true,
    );
    openDoor(tester.element(find.byType(Navigator).last), const []);
    door(
      ks,
      files: 0,
      guests: [GuestView(id: iPhone.id, name: 'iPhone', os: 'ios', here: true)],
    );
    await _settle(tester);
    expect(find.text('Has the page open'), findsOne);

    sends('a', TransferState.active, .43);
    await _settle(tester);
    expect(find.byType(DoorPage).hitTestable(), findsOne);
    expect(find.byType(TransferPage), findsNothing);
    expect(find.text('Sending you 3 files, 43%'), findsOne);

    felt.clear();
    sends('a', TransferState.completed, 1);
    await _settle(tester);
    expect(find.byType(TransferPage), findsNothing);
    expect(find.text('Sent you 3 files'), findsOne);
    expect(felt, ['HapticFeedbackType.heavyImpact']);

    // One look at them and back does not take the line away.
    await tester.ensureVisible(find.text('Sent you 3 files'));
    await _settle(tester);
    await tester.tap(find.text('Sent you 3 files'));
    await _settle(tester);
    expect(find.text('Received'), findsOne);
    await tester.tap(find.byTooltip('Close'));
    await _settle(tester);
    expect(find.byType(TransferPage), findsNothing);
    expect(find.text('Sent you 3 files'), findsOne);

    // A second time from the same phone is on the same line.
    sends('b', TransferState.completed, 1);
    await _settle(tester);
    expect(find.text('Sent you 6 files'), findsOne);
    await tester.tap(find.text('Sent you 6 files'));
    await _settle(tester);
    expect(find.text('Sent you 3 files'), findsNWidgets(2));
    await tester.tap(find.text('Sent you 3 files').first);
    await _settle(tester);
    expect(find.byType(TransferPage), findsOne);
    await tester.tap(find.byTooltip('Close'));
    await _settle(tester);

    // Someone with KarlShare still gets an answer at once.
    transfer(ks, TransferState.asking, id: 'c', outgoing: false);
    await _settle(tester);
    expect(find.text('Accept'), findsOne);
    ks.onEvent(const TransferRemoved('c'));
    await leave(tester);
  });

  testWidgets('without the code on screen, what comes in is shown', (
    tester,
  ) async {
    Ks.os = 'android';
    final ks = (await tester.runAsync(madeUp))!;
    await tester.pumpWidget(KarlShareApp(ks));
    await _settle(tester);
    transfer(
      ks,
      TransferState.active,
      done: .1,
      outgoing: false,
      peer: iPhone,
      viaBrowser: true,
    );
    await _settle(tester);
    expect(find.byType(TransferPage), findsOne);
    await leave(tester);
  });

  testWidgets('each has one line, and it says what they did', (tester) async {
    await show(
      tester,
      ('door', busyDoor),
      const Size(375, 1600),
      os: 'android',
      frames: 40,
    );
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(find.text('3 are here'), findsOne);
    expect(find.text('Sending you 6 files, 72%'), findsOne);
    expect(find.text('Sent you 6 files, has 3 of yours'), findsOne);
    expect(find.text('Saving 3 files, 43%'), findsOne);
    expect(find.text('Has 1 file of yours'), findsOne);
    // The newest first, and who has left last.
    final order = ['iPhone 3', 'iPhone 2', 'iPhone', 'iPad'];
    expect(order.map(top), orderedEquals(order.map(top).toList()..sort()));
    await leave(tester);

    // Nobody needs to know who looked in and left again.
    await show(
      tester,
      (
        'door',
        (ks) => door(
          ks,
          guests: const [
            GuestView(id: 'x', name: 'iPad', os: 'ios', here: false),
          ],
        ),
      ),
      const Size(375, 1600),
      os: 'android',
      frames: 20,
    );
    expect(find.text('iPad'), findsNothing);
    expect(find.text('Scan this with the iPhone'), findsOne);
    await leave(tester);
  });

  testWidgets('says when there is no room for what they send', (tester) async {
    late Ks ks;
    void sends(TransferState state, double done, [Problem? problem]) =>
        transfer(
          ks,
          state,
          done: done,
          files: 3,
          outgoing: false,
          peer: iPhone,
          problem: problem,
          viaBrowser: true,
        );
    await show(
      tester,
      (
        'door',
        (k) {
          ks = k;
          sends(TransferState.failed, .43, Problem.storageFull);
          return door(
            k,
            guests: [
              GuestView(id: iPhone.id, name: 'iPhone', os: 'ios', here: true),
            ],
          );
        },
      ),
      const Size(375, 1200),
      os: 'android',
      frames: 20,
    );
    final full = troubleOf(ks.parcels.value.single.view).title;
    expect(find.text(full), findsOne);

    sends(TransferState.cancelled, 0);
    await _settle(tester);
    expect(find.text('Stopped, nothing arrived'), findsOne);
    await leave(tester);
  });
}

String _hex(int n) => [
  for (var i = 0; i < 32; i++)
    ((n * 31 + i * 57) % 256).toRadixString(16).padLeft(2, '0'),
].join();

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}
