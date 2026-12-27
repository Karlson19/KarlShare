import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scenes.dart';

/// Everyone can use every screen: large letters, a small phone, a phone on its
/// side, a screen reader, a thumb.
void main() {
  setUpAll(loadFonts);

  const phone = Size(375, 812);
  for (final scene in scenes) {
    final name = scene.$1;
    for (final (how, size, text) in const [
      ('letters twice as large', phone, 2.0),
      ('a very small phone', Size(320, 568), 1.0),
      ('a phone on its side', Size(740, 360), 1.0),
      ('a narrow window', Size(860, 600), 1.3),
    ]) {
      testWidgets('$name fits with $how', (tester) async {
        await show(tester, scene, size, os: 'android', text: text, frames: 20);
        await leave(tester);
      });
    }

    for (final brightness in Brightness.values) {
      testWidgets('$name can be read and tapped, ${brightness.name}', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await show(tester, scene, phone, os: 'android', brightness: brightness);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        semantics.dispose();
        await leave(tester);
      });
    }
  }
}
