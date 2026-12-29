import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karlshare/screens/choose.dart';
import 'package:photo_manager/photo_manager.dart';

import 'scenes.dart';

/// Choosing photos and videos on a phone that decides what may be seen.
void main() {
  setUpAll(loadFonts);

  const photos = 9, videos = 32; // As permission_handler counts them.
  const no = 0, yes = 1, some = 3;

  /// What the phone allows for each, and what it was asked for since.
  late Map<int, int> allowed;
  late List<List<int>> asked;
  late List<int> askedGallery;
  late bool saysYes;

  Future<void> open(WidgetTester tester, {int sdk = 36}) async {
    asked = [];
    askedGallery = [];
    saysYes = true;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async {
        if (call.method == 'checkPermissionStatus') {
          return allowed[call.arguments as int];
        }
        final which = (call.arguments as List<Object?>).cast<int>();
        asked.add(which);
        for (final w in which) {
          if (saysYes) allowed[w] = yes;
        }
        return {for (final w in which) w: allowed[w]};
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.fluttercandies/photo_manager'),
      (call) async {
        final arguments = call.arguments as Map<Object?, Object?>?;
        switch (call.method) {
          case 'requestPermissionExtend':
            final type =
                (arguments!['androidPermission']! as Map)['type'] as int;
            askedGallery.add(type);
            // Like the real one: once anything may be seen, it does not ask.
            if (allowed.values.every((a) => a == no) && saysYes) {
              if (type & 1 != 0) allowed[photos] = yes;
              if (type & 2 != 0) allowed[videos] = yes;
            }
            final states = [
              if (type & 1 != 0) allowed[photos]!,
              if (type & 2 != 0) allowed[videos]!,
            ];
            if (states.every((s) => s == yes)) {
              return PermissionState.authorized.index;
            }
            return states.every((s) => s == no)
                ? PermissionState.denied.index
                : PermissionState.limited.index;
          case 'getAssetPathList':
            final type = arguments!['type']! as int;
            final sees = allowed[type == 1 ? photos : videos] == yes;
            return {
              'data': [
                {
                  'id': 'isAll',
                  'name': 'Recent',
                  'assetCount': sees ? 1 : 0,
                  'isAll': true,
                },
              ],
            };
          case 'getAssetCountFromPath':
            return 1;
          case 'getAssetListRange':
            return {
              'data': [
                {
                  'id': '7',
                  'type': arguments!['type'],
                  'width': 640,
                  'height': 360,
                  'duration': 65,
                  'createDt': 1798000000,
                },
              ],
            };
        }
        return null;
      },
    );
    await show(
      tester,
      (
        'choose',
        (ks) {
          ks.androidVersion = sdk;
          return const ChoosePage();
        },
      ),
      const Size(375, 812),
      os: 'android',
      frames: 30,
    );
  }

  Future<void> to(WidgetTester tester, String tab) async {
    await tester.tap(find.text(tab));
    await _settle(tester);
  }

  testWidgets('the first question is about both', (tester) async {
    allowed = {photos: no, videos: no};
    await open(tester);
    await to(tester, 'Photos');
    expect(askedGallery.first, RequestType.common.value);
    await to(tester, 'Videos');
    expect(find.text('Choose all'), findsOne);
    expect(find.text('1:05'), findsOne);
    expect(asked, isEmpty);
    await leave(tester);
  });

  testWidgets('where only photos were asked for, videos come back by '
      'themselves', (tester) async {
    allowed = {photos: yes, videos: some};
    await open(tester);
    await to(tester, 'Videos');
    expect(asked, [
      [videos],
    ]);
    expect(find.text('1:05'), findsOne);
    expect(find.textContaining('Only the videos'), findsNothing);
    await leave(tester);
  });

  testWidgets('who picked some is not asked every time', (tester) async {
    allowed = {photos: some, videos: some};
    await open(tester);
    await to(tester, 'Videos');
    expect(asked, isEmpty);
    // It is not that there are none.
    expect(find.text('No videos on this phone'), findsNothing);
    expect(find.text('You have not allowed any videos yet'), findsOne);
    // The phone's own question comes up here, on phones only.
    allowed = {photos: yes, videos: yes};
    await tester.tap(find.text('Allow more'));
    await _settle(tester);
    expect(find.text('1:05'), findsOne);
    await leave(tester);
  });

  testWidgets('older phones have one permission for all files', (tester) async {
    allowed = {photos: yes, videos: no};
    await open(tester, sdk: 32);
    await to(tester, 'Videos');
    expect(asked, isEmpty);
    await leave(tester);
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 45; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}
