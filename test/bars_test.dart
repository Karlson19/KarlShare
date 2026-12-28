import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karlshare/design/parts.dart';

import 'scenes.dart';

/// Phones with three buttons at the bottom draw them over the app.
void main() {
  setUpAll(loadFonts);

  for (final name in [
    'home_history',
    'history',
    'settings',
    'receive',
    'ready_receive',
    't_sending',
  ]) {
    testWidgets('$name keeps its words out from under the buttons', (
      tester,
    ) async {
      final scene = scenes.firstWhere((s) => s.$1 == name);
      final ground = find.byKey(UnderBars.buttons);
      const size = Size(375, 812);
      await show(
        tester,
        scene,
        size,
        os: 'android',
        inset: const EdgeInsets.only(top: 32, bottom: 48),
        frames: 20,
      );
      expect(tester.getRect(ground), const Rect.fromLTRB(0, 764, 375, 812));
      await leave(tester);
      await show(
        tester,
        scene,
        size,
        os: 'android',
        inset: const EdgeInsets.only(top: 32, bottom: 20),
        frames: 20,
      );
      expect(ground, findsNothing);
      await leave(tester);
    });
  }
}
