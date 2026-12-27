import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// The mark of KarlShare: one whole, cut once, each half slid past the other.
/// Two flat shapes and nothing else. No shade, no texture, no outline.
///
/// Drawn here once. The app's icon (`tool/draw_icon_test.dart`) and the opening
/// use this same picture. Lengths are parts of the half circle's radius.
abstract final class Mark {
  /// What it stands on. Also what the system shows before the first picture.
  static const ground = Color(0xFF1B2583);
  static const upper = Color(0xFFFFFFFF);
  static const lower = Color(0xFFFFB92E);

  /// Each half has moved this far along the cut: half a radius, so that the
  /// halves share exactly one radius of it.
  static const slide = .5;

  /// The cut runs up to the right.
  static const turn = pi / 4;

  /// From the middle to the furthest point.
  static const reach = 1 + slide;

  /// [apart] is how far the halves have moved: 0 for the whole circle, 1 for
  /// the mark. [gap] keeps them apart where there is only one colour.
  static void paint(
    Canvas canvas,
    Offset middle,
    double radius, {
    double apart = 1,
    double turned = turn,
    double gap = 0,
    Color upper = upper,
    Color lower = lower,
  }) {
    final away = slide * apart * radius;
    void half(double side, Color color) => canvas.drawArc(
      Rect.fromCircle(
        center: Offset(side * gap * radius / 2, side * away),
        radius: radius,
      ),
      -pi / 2,
      side * pi,
      true,
      Paint()
        ..color = color
        ..isAntiAlias = true,
    );
    canvas
      ..save()
      ..translate(middle.dx, middle.dy)
      ..rotate(turned);
    half(1, lower);
    if (gap == 0) {
      // Under the seam, or the ground shines through it as a hair line.
      canvas.drawRect(
        Rect.fromLTRB(-.75, away - radius, .75, radius - away),
        Paint()..color = lower,
      );
    }
    half(-1, upper);
    canvas.restore();
  }
}

/// The mark as a tile, the way it looks on a home screen.
class MarkTile extends StatelessWidget {
  const MarkTile({super.key, this.size = 44});
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(size * .225),
      child: CustomPaint(
        size: Size.square(size),
        painter: const _TilePainter(),
      ),
    ),
  );
}

class _TilePainter extends CustomPainter {
  const _TilePainter();

  /// The radius of the halves in a tile one wide.
  static const radius = .26;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Mark.ground);
    Mark.paint(canvas, size.center(Offset.zero), size.width * radius);
  }

  @override
  bool shouldRepaint(_TilePainter old) => false;
}
