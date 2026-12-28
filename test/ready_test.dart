import 'package:flutter_test/flutter_test.dart';
import 'package:karlshare/core/android.dart';
import 'package:karlshare/core/ks.dart';
import 'package:karlshare/core/needs.dart';
import 'package:karlshare/design/parts.dart';
import 'package:karlshare/design/theme.dart';
import 'package:karlshare/screens/home.dart';
import 'package:karlshare/screens/ready.dart';
import 'package:karlshare/screens/receive.dart';
import 'package:karlshare_engine/karlshare_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'scenes.dart';

/// What the phone has to allow is asked for once, in one place, and never when
/// there is nothing to ask.
void main() {
  setUpAll(loadFonts);

  late Ks ks;
  late Answers answers;
  late Set<Need> allowed;

  /// A phone with one button, that opens a page for [purpose].
  Future<List<Object?>> phone(
    WidgetTester tester,
    Purpose purpose, {
    int sdk = 36,
    bool wifi = false,
    bool location = true,
    bool connected = false,
    bool hotspot = false,
    Set<Need> has = const {},
    Widget? home,
  }) async {
    Ks.os = 'android';
    tester.view
      ..physicalSize = const Size(375, 812)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    allowed = {...has};
    answers = Answers(allowed: allowed, next: true);
    ks = (await tester.runAsync(madeUp))!
      ..androidVersion = sdk
      ..permissions = answers
      ..wifi.value = (
        wifi: wifi,
        location: location,
        connected: connected || hotspot,
        hotspot: hotspot,
      )
      ..onEvent(const PeersChanged([]));
    final came = <Object?>[];
    await tester.pumpWidget(
      KsScope(
        ks: ks,
        child: MaterialApp(
          theme: ksTheme(Dyes.light, Brightness.light),
          home:
              home ??
              Builder(
                builder: (context) => TextButton(
                  onPressed: () async => came.add(
                    await whenReady<String>(
                      context,
                      purpose,
                      (context) => TextButton(
                        onPressed: () => Navigator.pop(context, 'code'),
                        child: const Text('the page'),
                      ),
                    ),
                  ),
                  child: const Text('go'),
                ),
              ),
        ),
      ),
    );
    return came;
  }

  void switched({required bool wifi, bool location = true}) => ks.wifi.value = (
    wifi: wifi,
    location: location,
    connected: false,
    hotspot: false,
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await settle(tester);
  }

  Kind kindOf(WidgetTester tester, String label) =>
      tester.widget<KsButton>(find.widgetWithText(KsButton, label)).kind;

  testWidgets('nobody sees it when nothing is missing', (tester) async {
    final came = await phone(
      tester,
      Purpose.scan,
      wifi: true,
      has: {Need.camera},
    );
    await tester.tap(find.text('go'));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byType(Ready), findsNothing);
    }
    await tap(tester, 'the page');
    expect(came, ['code']);
    await leave(tester);
  });

  testWidgets('yellow moves to the next one, and the last one goes on', (
    tester,
  ) async {
    final came = await phone(tester, Purpose.scan);
    await tap(tester, 'go');
    expect(find.text('Get ready to scan'), findsOneWidget);
    expect(kindOf(tester, 'Allow'), Kind.ask);
    expect(kindOf(tester, 'Turn on'), Kind.tone);

    await tap(tester, 'Allow');
    expect(find.text('Allowed'), findsOneWidget);
    expect(kindOf(tester, 'Turn on'), Kind.ask);
    expect(find.text('the page'), findsNothing);

    await tap(tester, 'Turn on');
    expect(answers.opened, ['wifi']);
    switched(wifi: true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('On'), findsOneWidget);
    await settle(tester);
    await settle(tester);

    // What the page answers reaches whoever asked, and Ready is not behind it.
    await tap(tester, 'the page');
    expect(came, ['code']);
    expect(find.text('go'), findsOneWidget);
    expect(find.byType(Ready), findsNothing);
    await leave(tester);
  });

  testWidgets('going back opens nothing', (tester) async {
    final came = await phone(tester, Purpose.scan);
    await tap(tester, 'go');
    await tester.tap(find.byTooltip('Back'));
    await settle(tester);
    expect(came, [null]);
    expect(find.text('the page'), findsNothing);
    await leave(tester);
  });

  testWidgets('after a no only the settings help', (tester) async {
    await phone(tester, Purpose.scan, wifi: true);
    answers
      ..next = false
      ..settled = true;
    await tap(tester, 'go');
    await tap(tester, 'Allow');
    await tap(tester, 'Open settings');
    expect(answers.opened, ['app']);

    // Allowed there, and back.
    allowed.add(Need.camera);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    await settle(tester);
    expect(find.text('the page'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('it waits under the switch of the phone', (tester) async {
    await phone(tester, Purpose.scan, has: {Need.camera});
    await tap(tester, 'go');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    switched(wifi: true);
    await settle(tester);
    await settle(tester);
    expect(find.text('the page'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    await settle(tester);
    expect(find.text('the page'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('receiving works without Wi-Fi, but says so first', (
    tester,
  ) async {
    await phone(tester, Purpose.host);
    await tap(tester, 'go');
    const label = 'Continue without Wi-Fi';
    KsButton skip() => tester.widget(find.widgetWithText(KsButton, label));
    expect(skip().onPressed, isNull);
    await tap(tester, 'Allow');
    expect(find.text('the page'), findsNothing);
    await tap(tester, label);
    expect(find.text('the page'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('Android 12 wants a yes for Location, then its switch', (
    tester,
  ) async {
    await phone(tester, Purpose.host, sdk: 31, wifi: true, location: false);
    await tap(tester, 'go');
    expect(find.text('Nearby devices'), findsNothing);
    await tap(tester, 'Allow');
    expect(find.text('the page'), findsNothing);
    await tap(tester, 'Turn on');
    expect(answers.opened, ['location']);
    switched(wifi: true);
    await settle(tester);
    await settle(tester);
    expect(find.text('the page'), findsOneWidget);
    await leave(tester);
  });

  group('with the hotspot of the phone on, and its Wi-Fi off,', () {
    testWidgets('home does not ask for Wi-Fi, nor does Receive', (
      tester,
    ) async {
      await phone(tester, Purpose.host, hotspot: true, home: const Home());
      await settle(tester);
      expect(find.text('Wi-Fi is off'), findsNothing);
      expect(find.text('Turn on Wi-Fi'), findsNothing);
      await tap(tester, 'Receive');
      expect(find.byType(Ready), findsNothing);
      expect(find.byType(Receive), findsOneWidget);
      expect(find.text('Making a Wi-Fi'), findsNothing);
      // Without its Wi-Fi the phone could not make one next to the hotspot.
      expect(find.text('Make a separate Wi-Fi'), findsNothing);
      expect(find.textContaining('turn your hotspot off first'), findsOne);
      await leave(tester);
    });

    testWidgets('scanning asks for the camera alone', (tester) async {
      await phone(tester, Purpose.scan, hotspot: true);
      await tap(tester, 'go');
      expect(find.text('Turn on'), findsNothing);
      await tap(tester, 'Allow');
      await settle(tester);
      expect(find.text('the page'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('joining a Wi-Fi someone made does need the switch', (
      tester,
    ) async {
      await phone(tester, Purpose.join, hotspot: true);
      await tap(tester, 'go');
      expect(find.text('Turn on'), findsOneWidget);
      await leave(tester);
    });
  });

  group('with the hotspot of the phone on, and its Wi-Fi too,', () {
    Future<List<Hosted>> receive(WidgetTester tester, Hosted answer) async {
      await phone(
        tester,
        Purpose.host,
        wifi: true,
        hotspot: true,
        has: {Need.nearby},
        home: const Receive(),
      );
      final asked = <Hosted>[];
      ks.makeWifi = () async {
        asked.add(answer);
        return answer;
      };
      await settle(tester);
      return asked;
    }

    testWidgets('Receive points to the hotspot, and makes nothing by itself', (
      tester,
    ) async {
      final asked = await receive(tester, const Hosted.no('refused'));
      expect(find.textContaining('Your cloth then hangs'), findsOne);
      expect(find.text('Connect without a router'), findsNothing);
      expect(find.text('Make a separate Wi-Fi'), findsOne);
      expect(asked, isEmpty);
      await leave(tester);
    });

    testWidgets('a no is said once, and gone with the hotspot', (tester) async {
      final asked = await receive(tester, const Hosted.no('refused'));
      await tap(tester, 'Make a separate Wi-Fi');
      expect(asked, hasLength(1));
      expect(find.text('Your hotspot stayed on'), findsOne);
      expect(find.text('The Wi-Fi is busy'), findsNothing);
      expect(kindOf(tester, 'Try again'), Kind.tone);

      switched(wifi: true);
      await settle(tester);
      expect(find.text('Your hotspot stayed on'), findsNothing);
      expect(find.text('Connect without a router'), findsOne);
      expect(asked, hasLength(1));
      await leave(tester);
    });

    testWidgets('a yes shows the new Wi-Fi', (tester) async {
      await receive(
        tester,
        const Hosted(ssid: 'DIRECT-ks-KarlShare-7wq2', password: 'k7wq2m9xp3'),
      );
      await tap(tester, 'Make a separate Wi-Fi');
      expect(find.textContaining('Your cloth then hangs'), findsNothing);
      expect(find.textContaining('It joins this one by itself'), findsOne);
      await leave(tester);
    });
  });
}
