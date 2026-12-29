import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karlshare/core/ks.dart';
import 'package:karlshare/design/drape.dart';
import 'package:karlshare/design/loose.dart';
import 'package:karlshare/screens/door.dart';
import 'package:karlshare/screens/give.dart';
import 'package:karlshare/screens/give_quick.dart';
import 'package:karlshare_engine/karlshare_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'scenes.dart';

/// Giving KarlShare itself to a phone that does not have it.
void main() {
  setUpAll(loadFonts);

  group('the cloth', () {
    Drape cloth() =>
        Drape(width: 260, height: 312, cols: 25, rows: 18)..settle();

    /// The corners of the box it is in.
    (double, double, double, double) box(Drape d) {
      var (l, t, r, b) = (1e9, 1e9, -1e9, -1e9);
      for (var row = 0; row < d.rows; row++) {
        for (var c = 0; c < d.cols; c++) {
          final x = d.x(c, row), y = d.y(c, row);
          expect(x.isFinite && y.isFinite && d.z(c, row).isFinite, true);
          (l, t, r, b) = (min(l, x), min(t, y), max(r, x), max(b, y));
        }
      }
      return (l, t, r, b);
    }

    test('lets go nearest to the fingers first', () {
      final d = cloth()..grab(20, 150);
      expect(d.tear(d.cols), 0);
      expect(d.tear(d.cols - 5), 5);
      expect(d.pinned, d.cols - 5);
      for (var i = 0; i < 30; i++) {
        d
          ..carry(20, 150 + i * 4)
          ..settle(1);
      }
      expect(
        d.y(1, 0),
        greaterThan(8),
        reason: 'the near corner has come down',
      );
      expect(d.y(d.cols - 1, 0), 0, reason: 'the far one has not');
      expect(d.tear(0), d.cols - 5);
    });

    test('goes wherever the hand goes, in one piece', () {
      final d = cloth()
        ..grab(130, 120)
        ..tear(0);
      for (var i = 0; i < 90; i++) {
        d
          ..carry(130 + 300 * sin(i / 9), 120 + i * 5)
          ..settle(1);
      }
      d.settle(120);
      final (l, t, r, b) = box(d);
      final x = 130 + 300 * sin(89 / 9), y = 120 + 89 * 5.0;
      // Held by its middle, no part is further away than the cloth is long.
      expect(l, greaterThan(x - 330));
      expect(r, lessThan(x + 330));
      expect(t, greaterThan(y - 160));
      expect(b, lessThan(y + 400));
      expect(d.asleep, false, reason: 'a hand is never still');
    });

    test('flies back when it is let go too early, and comes to rest', () {
      final d = cloth()..grab(130, 150);
      d.tear(9);
      for (var i = 0; i < 20; i++) {
        d
          ..carry(130, 150 + i * 5)
          ..settle(1);
      }
      d.release();
      expect(d.isAway, true);
      d.settle(60);
      expect((d.isAway, d.pinned), (false, d.cols));
      d.settle(900);
      expect(d.asleep, true);
      final (l, t, r, b) = box(d);
      expect(l, greaterThan(-12));
      expect(t, 0);
      expect(r, lessThan(272));
      expect(b, closeTo(312, 14));
    });

    test('can be caught on its way back', () {
      final d = cloth()
        ..grab(130, 150)
        ..tear(4)
        ..carry(130, 260)
        ..settle(12)
        ..release();
      d
        ..settle(5)
        ..grab(130, 200);
      expect(d.pinned, lessThan(d.cols));
      d
        ..tear(0)
        ..carry(130, 400)
        ..settle(60);
      box(d);
      d
        ..release()
        ..settle(60);
      expect(d.pinned, d.cols);
    });
  });

  group('the gesture', () {
    late Ks ks;
    final felt = <Object?>[];

    Future<void> open(
      WidgetTester tester, {
      bool isHere = true,
      Size size = const Size(375, 812),
    }) async {
      felt.clear();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
          return null;
        },
      );
      await show(
        tester,
        (
          'give',
          (k) {
            ks = k;
            return give(k, isHere: isHere);
          },
        ),
        size,
        os: 'android',
        frames: 60,
      );
    }

    testWidgets('pulled off, carried over, put down', (tester) async {
      await open(tester);
      expect(find.text('Pull it off'), findsOne);
      final at = tester.getCenter(find.byType(LooseCloth));
      final finger = await tester.startGesture(at);
      for (var i = 0; i < 40; i++) {
        await finger.moveBy(const Offset(0, 6));
        await tester.pump(const Duration(milliseconds: 16));
        // Once it covers the words, it is still the cloth that is on top.
        if (i == 24) {
          expect(felt, contains('HapticFeedbackType.selectionClick'));
          expect(felt.last, 'HapticFeedbackType.mediumImpact');
        }
      }
      expect(find.text('Pull it off'), findsOne, reason: 'still on the glass');
      await finger.up();
      await _settle(tester);
      expect(find.text('It is in your hand'), findsOne);

      // They touch the other phone, and its page says so.
      felt.clear();
      give(ks, hand: 1);
      await _settle(tester);
      expect(find.text('It is in your hand'), findsOne);
      give(ks, hand: 1, touched: 1);
      await _settle(tester);
      expect(felt, ['HapticFeedbackType.heavyImpact']);
      expect(find.text('It landed'), findsOne);

      gets(ks, TransferState.active, .5);
      await _settle(tester);
      expect(find.text('Getting KarlShare, 50%'), findsOne);
      gets(ks, TransferState.completed, 1);
      await _settle(tester);
      expect(find.text('They have it'), findsOne);
      expect(find.text('Has KarlShare'), findsOne);

      // It is installed, and shows itself.
      ks.onEvent(
        PeersChanged([...ks.peers.value, person(77, 'Yaw', 'android')]),
      );
      await _settle(tester);
      expect(find.text('Yaw is ready'), findsOne);
      await leave(tester);
    });

    testWidgets('let go too early, it stays here', (tester) async {
      await open(tester);
      final at = tester.getCenter(find.byType(LooseCloth));
      final finger = await tester.startGesture(at);
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(3, 7));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(felt, isNotEmpty);
      expect(felt, isNot(contains('HapticFeedbackType.mediumImpact')));
      await finger.up();
      await _settle(tester);
      expect(find.text('Pull it off'), findsOne);

      // Taken away by the system, however far it was.
      final other = await tester.startGesture(at);
      await other.moveBy(const Offset(0, 220));
      await tester.pump(const Duration(milliseconds: 16));
      await other.cancel();
      await _settle(tester);
      expect(find.text('Pull it off'), findsOne);
      await leave(tester);
    });

    testWidgets('with three fingers it does not jump', (tester) async {
      await open(tester);
      final at = tester.getCenter(find.byType(LooseCloth));
      final a = await tester.startGesture(at, pointer: 1);
      final b = await tester.startGesture(
        at + const Offset(60, 20),
        pointer: 2,
      );
      final c = await tester.startGesture(
        at + const Offset(-60, 30),
        pointer: 3,
      );
      expect(felt, ['HapticFeedbackType.selectionClick']);
      for (final f in [a, b, c]) {
        await f.moveBy(const Offset(0, 200));
      }
      expect(felt.last, 'HapticFeedbackType.mediumImpact');
      await a.up();
      await b.up();
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('Pull it off'), findsOne);
      await c.up();
      await _settle(tester);
      expect(find.text('It is in your hand'), findsOne);
      await leave(tester);
    });

    testWidgets('nobody touched: it falls back on the rod', (tester) async {
      await open(tester);
      await tester.tap(find.text('Pick it up'));
      await _settle(tester);
      expect(find.text('It is in your hand'), findsOne);
      await tester.pump(GivePage.grip);
      await _settle(tester);
      expect(find.text('Pull it off'), findsOne);

      await tester.tap(find.text('Pick it up'));
      await _settle(tester);
      await tester.tap(find.text('Put it back'));
      await _settle(tester);
      expect(find.text('Pull it off'), findsOne);
      await leave(tester);
    });

    testWidgets('one more phone, by the same code', (tester) async {
      await open(tester);
      give(ks, touched: 1);
      gets(ks, TransferState.completed, 1);
      await _settle(tester);
      await tester.tap(find.text('Give it to someone else'));
      await _settle(tester);
      expect(find.text('Scan this with their phone'), findsOne);
      await tester.tap(find.text('Back to the cloth'));
      await _settle(tester);
      expect(find.text('They have it'), findsOne);
      await tester.tap(find.text('Give it to someone else'));
      await _settle(tester);
      give(
        ks,
        touched: 1,
        more: [
          GuestView(
            id: person(41, '', '').id,
            name: 'Android phone 2',
            os: 'android',
            here: true,
          ),
        ],
      );
      await _settle(tester);
      expect(find.byType(LooseCloth), findsOne);
      await leave(tester);
    });

    testWidgets('with less movement a tap is enough', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await open(tester);
      expect(find.textContaining('Tap the cloth'), findsOne);
      await tester.tap(find.byType(LooseCloth));
      await _settle(tester);
      expect(find.text('It is in your hand'), findsOne);
      await leave(tester);
    });

    testWidgets('files take its place, and their page stays open', (
      tester,
    ) async {
      await open(tester, isHere: false);
      expect(find.text('Scan this with their phone'), findsOne);
      openDoor(tester.element(find.byType(GivePage)), [
        const SourceItem(location: '/a.jpg', name: 'a.jpg', size: 9),
      ]);
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(DoorPage), findsOne);
      expect([for (final i in ks.offered) i.name], ['a.jpg']);
      await leave(tester);
    });
  });

  group('through Quick Share', () {
    late Ks ks;
    var opened = 0;

    Future<void> open(WidgetTester tester, {bool opens = true}) async {
      opened = 0;
      await show(
        tester,
        (
          'quick',
          (k) {
            ks = k
              ..quick.value = true
              ..giveAway = () async {
                opened++;
                return opens;
              };
            return const QuickGivePage();
          },
        ),
        const Size(375, 1000),
        os: 'android',
        frames: 60,
      );
    }

    Future<void> comesBack(WidgetTester tester) async {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await _settle(tester);
    }

    testWidgets('pulled off, it goes in there', (tester) async {
      await open(tester);
      expect(find.text('Pull it off'), findsOne);
      final at = tester.getCenter(find.byType(LooseCloth));
      final finger = await tester.startGesture(at);
      for (var i = 0; i < 40; i++) {
        await finger.moveBy(const Offset(0, 6));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(opened, 0, reason: 'it is still on the glass');
      await finger.up();
      await tester.pump(const Duration(milliseconds: 100));
      expect(opened, 0, reason: 'it goes up into the hand first');
      await _settle(tester);
      expect(opened, 1);
      expect(find.text('Pick their phone'), findsOne);

      await comesBack(tester);
      expect(find.text('Their turn now'), findsOne);
      expect(find.text('Tap Accept'), findsOne);
      // Leaving and coming back later changes nothing.
      await comesBack(tester);
      expect(find.text('Their turn now'), findsOne);

      await tester.tap(find.text('Give it again'));
      await _settle(tester);
      expect(find.text('Pull it off'), findsOne);
      expect(opened, 1);
      await leave(tester);
    });

    testWidgets('another app in between is not Quick Share', (tester) async {
      await open(tester);
      await comesBack(tester);
      expect(find.text('Pull it off'), findsOne);
      await leave(tester);
    });

    testWidgets('when it does not open, it says what to do', (tester) async {
      await open(tester, opens: false);
      await tester.tap(find.text('Pick it up'));
      await _settle(tester);
      expect(opened, 1);
      expect(find.text('Quick Share did not open'), findsOne);
      await comesBack(tester);
      expect(find.text('Quick Share did not open'), findsOne);
      await tester.tap(find.text('Pick it up'));
      await tester.pump();
      expect(find.text('Pick their phone'), findsOne);
      // Put back before it opened.
      await tester.tap(find.text('Put it back'));
      await _settle(tester);
      expect(opened, 1);
      expect(find.text('Pull it off'), findsOne);
      await leave(tester);
    });

    testWidgets('the code is one tap away, and only then is it open', (
      tester,
    ) async {
      await open(tester);
      expect(find.byType(GivePage, skipOffstage: false), findsNothing);
      await tester.tap(find.text('Show the code'));
      await _settle(tester);
      expect(find.byType(GivePage), findsOne);
      await leave(tester);
    });

    testWidgets('it is the way that opens, where there is one', (tester) async {
      await open(tester);
      final context = tester.element(find.byType(QuickGivePage));
      openGive(context);
      await _settle(tester);
      expect(find.byType(QuickGivePage), findsOne);
      Navigator.of(context).pop();
      await _settle(tester);
      ks.quick.value = false;
      openGive(context);
      await _settle(tester);
      expect(find.byType(GivePage), findsOne);
      await leave(tester);
    });
  });

  test('the page goes through the same motions', () {
    // Both sides fly to the rod in the same way, or the hand-over would look
    // like two different things.
    final page = File('assets/web/cloth.js').readAsStringSync();
    final app = File('lib/design/drape.dart').readAsStringSync();
    for (final same in ['.42', '-.5 * ', '.006 * memory', '1900']) {
      expect(page, contains(same));
      expect(app, contains(same));
    }
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 45; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}
