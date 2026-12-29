import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/mark.dart';
import '../design/off.dart';
import '../design/theme.dart';

/// The first second and a half. The system shows a white disc on our ground.
/// We take over from exactly that picture, cut the disc into the mark, and then
/// cut the whole screen along the same line to show the app behind it.
///
/// It costs no time: everything the app needs is started first and gets ready
/// meanwhile. A tap ends it, and it is left out when the app was opened to do
/// something, such as taking files from another app.
class Opening<T> extends StatefulWidget {
  const Opening({
    super.key,
    required this.start,
    required this.app,
    required this.hurry,
  });

  /// Gets everything ready.
  final Future<T> Function() start;
  final Widget Function(T) app;

  /// Whether someone is waiting for something particular.
  final bool Function(T) hurry;

  /// The disc, in the size the system draws it. Keep the numbers in
  /// `launch_disc.xml`, `splash_disc.xml` and the iPhone's launch picture equal.
  static const disc = 64.0;

  @override
  State<Opening<T>> createState() => _OpeningState<T>();
}

class _OpeningState<T> extends State<Opening<T>>
    with SingleTickerProviderStateMixin {
  static const _cutTime = Duration(milliseconds: 1000);
  static const _partTime = Duration(milliseconds: 520);

  /// Starting an app is when frames come late, and a clock would run on
  /// meanwhile and skip the motion. So one frame never counts for more than
  /// this, however long it took.
  static const _longest = Duration(milliseconds: 64);

  /// The app's first frames are its slowest. Flutter works on two at a time, so
  /// once a third has begun the first is on the screen.
  static const _settled = 3;

  late final Ticker _ticker = createTicker(_tick);
  final _cut = ValueNotifier<double>(0);
  final _part = ValueNotifier<double>(0);

  T? _ready;
  bool _failed = false;

  /// The app is on the screen, below us.
  bool _placed = false;
  bool _hurried = false;
  bool _over = false;

  Duration _last = Duration.zero;
  int _frames = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.isStill) _cut.value = 1;
    if (!_ticker.isActive && !_over) _ticker.start();
  }

  Future<void> _start() async {
    try {
      final ready = await widget.start();
      if (!mounted) return;
      _ready = ready;
      _hurried = _hurried || widget.hurry(ready);
    } on Object catch (e, s) {
      if (!mounted) return;
      setState(() => _failed = true);
      Zone.current.handleUncaughtError(e, s);
    }
  }

  void _tick(Duration now) {
    final gap = now - _last;
    _last = now;
    final counted = min(gap.inMicroseconds, _longest.inMicroseconds);
    double on(double from, Duration all, double haste) =>
        min(1, from + counted * (_hurried ? haste : 1) / all.inMicroseconds);

    if (_cut.value < 1) _cut.value = on(_cut.value, _cutTime, 4);
    if (!_placed) {
      // The mark is at rest from here on, so nobody sees the frames that
      // building the app takes.
      if (_ready == null || (_cut.value < .8 && !_hurried)) return;
      setState(() => _placed = true);
      return;
    }
    if (_part.value == 0) {
      _frames++;
      if (_cut.value < .92 || _frames < _settled) return;
    }
    _part.value = on(_part.value, _partTime, 1.5);
    if (_part.value < 1) return;
    _ticker.stop();
    setState(() => _over = true);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _cut.dispose();
    _part.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Stack(
      fit: StackFit.expand,
      children: [
        // The key keeps the app's state when the opening goes away.
        if (_placed)
          KeyedSubtree(
            key: const ValueKey('app'),
            child: widget.app(_ready as T),
          ),
        if (!_over)
          ValueListenableBuilder(
            // Taps are for the app as soon as it can be seen.
            valueListenable: _part,
            builder: (_, part, child) =>
                IgnorePointer(ignoring: part > 0, child: child),
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle.light.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarContrastEnforced: false,
              ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () => _hurried = true,
                child: ExcludeSemantics(
                  child: CustomPaint(
                    painter: _OpeningPainter(
                      cut: _cut,
                      part: _part,
                      wide: context.isWide,
                      still: context.isStill,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (_failed) _Failed(onRetry: _again),
      ],
    ),
  );

  void _again() {
    setState(() => _failed = false);
    _start();
  }
}

class _Failed extends StatelessWidget {
  const _Failed({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Align(
    alignment: const Alignment(0, .78),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'KarlShare could not start',
          style: Type.name.copyWith(color: Mark.upper),
        ),
        const SizedBox(height: 14),
        Semantics(
          button: true,
          child: GestureDetector(
            onTap: onRetry,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              decoration: BoxDecoration(
                color: Mark.upper,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                'Try again',
                style: Type.name.copyWith(color: Mark.ground),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _OpeningPainter extends CustomPainter {
  _OpeningPainter({
    required this.cut,
    required this.part,
    required this.wide,
    required this.still,
  }) : super(repaint: Listenable.merge([cut, part]));

  final ValueListenable<double> cut;
  final ValueListenable<double> part;
  final bool wide;
  final bool still;

  late final _name = TextPainter(
    text: TextSpan(
      text: 'KarlShare',
      style: (wide ? Type.huge : Type.big).copyWith(
        color: Mark.upper,
        fontSize: wide ? 44 : 35,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  static double _between(double t, double from, double to) =>
      ((t - from) / (to - from)).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    final leaving = part.value;
    if (off('opening')) return;
    if (off('parting') && leaving > 0) return;
    if (still) {
      // No travelling: it is there, and then it fades.
      canvas.saveLayer(
        Offset.zero & size,
        Paint()
          ..color = Color.fromRGBO(0, 0, 0, 1 - Ease.out.transform(leaving)),
      );
      _picture(canvas, size, 1);
      canvas.restore();
      return;
    }
    if (leaving == 0) return _picture(canvas, size, cut.value);

    // The screen opens along the cut of the mark. Its halves move away from
    // each other and a little past each other, each with its half of the mark.
    final far = size.width + size.height;
    final way = Ease.inOut.transform(leaving) * (far * .36 + 80);
    final middle = size.center(Offset.zero);
    for (final side in const [-1.0, 1.0]) {
      canvas
        ..save()
        ..translate(middle.dx, middle.dy)
        ..rotate(Mark.turn)
        ..translate(side * way, side * way * .6)
        ..clipRect(
          side < 0
              ? Rect.fromLTRB(-far, -far * 2, 0, far * 2)
              : Rect.fromLTRB(0, -far * 2, far, far * 2),
        )
        ..rotate(-Mark.turn)
        ..translate(-middle.dx, -middle.dy);
      _picture(canvas, size, cut.value, bleed: far);
      canvas.restore();
    }
  }

  void _picture(Canvas canvas, Size size, double t, {double bleed = 0}) {
    canvas.drawRect(
      (Offset.zero & size).inflate(bleed),
      Paint()..color = Mark.ground,
    );
    final middle = size.center(Offset.zero);
    final slid = Ease.inOut.transform(_between(t, .06, .6));
    final grown = wide ? 1 + slid * .35 : 1.0;
    final radius = Opening.disc * grown;
    Mark.paint(
      canvas,
      middle,
      radius,
      apart: slid,
      turned: Mark.turn - (1 - slid) * pi / 2,
      lower: Color.lerp(Mark.upper, Mark.lower, _between(slid, 0, .35))!,
    );

    final said = Ease.out.transform(_between(t, .44, .8));
    if (said == 0) return;
    final at = Offset(
      middle.dx - _name.width / 2,
      middle.dy + radius * 1.35 + 22,
    );
    // It comes up from behind an edge that is not there.
    canvas
      ..save()
      ..clipRect((at & _name.size).inflate(2));
    _name.paint(canvas, at + Offset(0, (1 - said) * _name.height));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OpeningPainter old) =>
      old.wide != wide || old.still != still;
}
