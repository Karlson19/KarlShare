import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karlshare/core/ks.dart';
import 'package:karlshare/design/mark.dart';
import 'package:karlshare/design/theme.dart';
import 'package:karlshare/screens/opening.dart';
import 'package:material_ui/material_ui.dart';

import 'scenes.dart';

/// The opening must never keep anyone from the app.
void main() {
  setUpAll(loadFonts);

  Future<void> open(
    WidgetTester tester, {
    required Future<int> Function() start,
    bool hurry = false,
    bool still = false,
    Size size = const Size(375, 812),
    GlobalKey? key,
    Widget? behind,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: still);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: Opening<int>(
          start: start,
          hurry: (_) => hurry,
          app: (n) =>
              behind ??
              ColoredBox(
                color: const Color(0xFFD9E1F6),
                child: Center(child: Text('app $n')),
              ),
        ),
      ),
    );
  }

  Finder painted() => find.byWidgetPredicate(
    (w) => w is CustomPaint && '${w.painter}'.contains('_OpeningPainter'),
  );

  Future<int> after(WidgetTester tester, int limit) async {
    for (var ms = 0; ms <= limit; ms += 16) {
      if (painted().evaluate().isEmpty) return ms;
      await tester.pump(const Duration(milliseconds: 16));
    }
    return limit + 1;
  }

  testWidgets('is over in a second and a half', (tester) async {
    await open(tester, start: () async => 1);
    expect(find.text('app 1'), findsNothing);
    expect(await after(tester, 3000), lessThan(1650));
    expect(find.text('app 1'), findsOneWidget);
  });

  testWidgets('a tap ends it', (tester) async {
    await open(tester, start: () async => 1);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(const Offset(100, 100));
    expect(await after(tester, 3000), lessThan(620));
  });

  testWidgets('is short when files wait', (tester) async {
    await open(tester, start: () async => 1, hurry: true);
    expect(await after(tester, 3000), lessThan(620));
  });

  testWidgets('waits for a slow phone, then goes at once', (tester) async {
    final ready = Completer<int>();
    await open(tester, start: () => ready.future);
    expect(await after(tester, 4000), greaterThan(4000));
    ready.complete(2);
    expect(await after(tester, 3000), lessThan(620));
    expect(find.text('app 2'), findsOneWidget);
  });

  testWidgets('does not skip its motion when frames are slow', (tester) async {
    await open(tester, start: () async => 1);
    final seen = <double>{};
    for (var i = 0; i < 60 && painted().evaluate().isNotEmpty; i++) {
      final painter = tester.widget<CustomPaint>(painted()).painter!;
      // ignore: avoid_dynamic_calls
      seen.add((painter as dynamic).part.value as double);
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(painted(), findsNothing);
    expect(seen.length, greaterThan(8), reason: 'the screen opens in steps');
  });

  testWidgets('offers another try when nothing starts', (tester) async {
    var tries = 0;
    await runZonedGuarded(
      () => open(
        tester,
        start: () async => ++tries == 1 ? throw StateError('no') : 3,
      ),
      (_, _) {},
    );
    await tester.pump(const Duration(seconds: 2));
    tester.takeException();
    await tester.tap(find.text('Try again'));
    await after(tester, 3000);
    expect(find.text('app 3'), findsOneWidget);
  });

  for (final (name, size) in const [
    ('phone', Size(375, 812)),
    ('desktop', Size(1440, 900)),
  ]) {
    testWidgets('frame by frame on a $name', (tester) async {
      final key = GlobalKey();
      Ks.os = name == 'phone' ? 'android' : 'linux';
      final ks = (await tester.runAsync(madeUp))!;
      final home = await scenes
          .firstWhere((s) => s.$1 == 'home_history')
          .$2(ks);
      await open(
        tester,
        start: () async => 1,
        size: size,
        key: key,
        behind: KsScope(
          ks: ks,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ksTheme(Dyes.light, Brightness.light),
            home: home,
          ),
        ),
      );
      final shots = <ui.Image>[];
      for (var ms = 0; ms <= 1600; ms += 50) {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        shots.add((await tester.runAsync(box.toImage))!);
        await tester.pump(const Duration(milliseconds: 25));
        await tester.pump(const Duration(milliseconds: 25));
      }
      await tester.runAsync(() async {
        final out = Directory('build/screens')..createSync(recursive: true);
        for (final (i, s) in shots.indexed) {
          final png = await s.toByteData(format: ui.ImageByteFormat.png);
          File(
            '${out.path}/opening_${name}_${(i * 50).toString().padLeft(4, '0')}.png',
          ).writeAsBytesSync(png!.buffer.asUint8List());
        }
      });
      // The first picture is the one the system has been showing.
      final first = (await tester.runAsync(() => shots.first.toByteData()))!;
      int at(double x, double y) =>
          first.getUint32((y.toInt() * size.width.toInt() + x.toInt()) * 4);
      final c = size.center(Offset.zero);
      const white = 0xFFFFFFFF;
      final ground = (Mark.ground.toARGB32() << 8 & 0xFFFFFF00) | 0xFF;
      expect(at(c.dx - 62, c.dy), white);
      expect(at(c.dx + 61, c.dy), white);
      expect(at(c.dx - 66, c.dy), ground);
      expect(at(c.dx, c.dy + 66), ground);
      await leave(tester);
    });
  }

  testWidgets('stands still for those who asked for it', (tester) async {
    await open(tester, start: () async => 1, still: true);
    expect(await after(tester, 3000), lessThan(620));
  });
}
