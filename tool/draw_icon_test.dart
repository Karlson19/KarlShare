// Draws the app's icons into assets/icon/ from the mark in lib/design. Run it
// after changing the design:
//
//   flutter test tool/draw_icon_test.dart
//   dart run flutter_launcher_icons
//
// It is a "test" only because that is how a script gets to use Flutter's own
// canvas without a window.
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:karlshare/design/mark.dart';

const _all = Rect.fromLTWH(0, 0, 1024, 1024);
const _middle = Offset(512, 512);

Future<void> _save(String name, void Function(Canvas) draw) async {
  final recorder = PictureRecorder();
  draw(Canvas(recorder));
  final image = await recorder.endRecording().toImage(1024, 1024);
  final png = await image.toByteData(format: ImageByteFormat.png);
  File('assets/icon/$name.png')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(png!.buffer.asUint8List());
}

void _ground(Canvas c) => c.drawRect(_all, Paint()..color = Mark.ground);

/// Systems that show the picture as it is need its corners in it.
void _tile(Canvas c, double edge) {
  final box = _all.deflate(edge);
  c.drawRRect(
    RRect.fromRectAndRadius(box, Radius.circular(box.width * .225)),
    Paint()..color = Mark.ground,
  );
  Mark.paint(c, _middle, box.width * .26);
}

void main() {
  testWidgets('draw the icons', (tester) async {
    await tester.runAsync(() async {
      // Whole square: iPhones and the shops cut the corners themselves.
      await _save('karlshare', (c) {
        _ground(c);
        Mark.paint(c, _middle, 266);
      });
      await _save('karlshare_tile', (c) => _tile(c, 0));
      await _save('karlshare_macos', (c) => _tile(c, 100));
      // Android shows the middle 72 of 108 and may cut that to a circle.
      // flutter_launcher_icons sets the layers in by another 16 percent.
      await _save('karlshare_background', _ground);
      await _save('karlshare_foreground', (c) => Mark.paint(c, _middle, 258));
      await _save(
        'karlshare_monochrome',
        (c) => Mark.paint(
          c,
          _middle,
          258,
          gap: .1,
          upper: const Color(0xFFFFFFFF),
          lower: const Color(0xFFFFFFFF),
        ),
      );
    });
  });
}
