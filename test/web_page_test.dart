import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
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
