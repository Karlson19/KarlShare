import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import 'drape.dart';
import 'theme.dart';
import 'off.dart';
import 'weave.dart';

/// The cloth of one device, hanging. It drops when it first appears, moves
/// under a finger, and is still when nobody touches it.
class HangingCloth extends StatefulWidget {
  const HangingCloth(
    this.id, {
    super.key,
    required this.width,
    required this.height,
    this.drops = true,
    this.faded = false,
    this.sway,
  });

  final String id;
  final double width;
  final double height;

  /// Narrow strips sewn side by side, as many as the width takes.
  int get strips => max(3, (width / 44).round());

  /// Falls from the rod on its first frame.
  final bool drops;
  final bool faded;

  /// Sideways speed of whatever carries the rod, in pixels a frame.
  final ValueNotifier<double>? sway;

  @override
  State<HangingCloth> createState() => _HangingClothState();
}

class _HangingClothState extends State<HangingCloth>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _repaint = ValueNotifier(0);
  late Drape _drape;
  Weave? _weave;
  Duration _last = Duration.zero;
  double _shown = 0;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _make();
    widget.sway?.addListener(_onSway);
    _load();
  }

  void _make() {
    final per = max(3, (widget.width / widget.strips / 11).round());
    _drape = Drape(
      width: widget.width,
      height: widget.height,
      cols: widget.strips * per + 1,
      rows: max(8, (widget.height / 17).round()),
      seed: widget.id.hashCode,
    );
  }

  void _load() {
    _weave = Weave.ready(widget.id);
    if (_weave != null) return;
    Weave.of(widget.id).then((w) {
      if (mounted) setState(() => _weave = w);
      _wake();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (context.isStill) {
      _drape.settle();
      _shown = 1;
    } else if (widget.drops) {
      _drape.gather();
    } else {
      _drape
        ..settle(60)
        ..gust(.25);
      _shown = 1;
    }
    _wake();
  }

  @override
  void didUpdateWidget(HangingCloth old) {
    super.didUpdateWidget(old);
    if (old.sway != widget.sway) {
      old.sway?.removeListener(_onSway);
      widget.sway?.addListener(_onSway);
    }
    if (old.width != widget.width || old.height != widget.height) {
      _make();
      _drape.settle(60);
    }
    if (old.id != widget.id) _load();
    _wake();
  }

  void _onSway() {
    if (context.isStill) return;
    _drape.shake(widget.sway!.value.clamp(-14, 14) * .35);
    _wake();
  }

  void _wake() {
    if (!mounted || _ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration now) {
    final dt = min((now - _last).inMicroseconds / 1e6, .05);
    _last = now;
    if (_weave != null) {
      _shown = min(1, _shown + dt / .18);
      if (!context.isStill) _drape.advance(dt);
    }
    _repaint.value++;
    if (_drape.asleep && _shown >= 1 || context.isStill && _shown >= 1) {
      _ticker.stop();
    }
  }

  void _touch(PointerEvent e) {
    if (context.isStill || e.delta == Offset.zero) return;
    final d = e.delta;
    _drape.push(e.localPosition.dx, e.localPosition.dy, d.dx, d.dy);
    _wake();
  }

  @override
  void dispose() {
    widget.sway?.removeListener(_onSway);
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerMove: _touch,
    onPointerHover: _touch,
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size(widget.width, widget.height),
        painter: _HangingPainter(
          this,
          _repaint,
          Theme.of(context).brightness == Brightness.dark,
          widget.faded,
        ),
      ),
    ),
  );
}

class _HangingPainter extends CustomPainter {
  _HangingPainter(this.state, Listenable repaint, this.dark, this.faded)
    : super(repaint: repaint);

  final _HangingClothState state;
  final bool dark;
  final bool faded;

  @override
  void paint(Canvas canvas, Size size) {
    final weave = state._weave;
    if (weave == null || state._shown == 0) return;
    paintDrape(
      canvas,
      state._drape,
      weave,
      strips: state.widget.strips,
      upright: true,
      dark: dark,
      opacity: state._shown * (faded ? .45 : 1),
    );
  }

  @override
  bool shouldRepaint(_HangingPainter old) =>
      old.state != state || old.dark != dark || old.faded != faded;
}

/// Draws a hanging cloth with the shadow it throws on the wall behind.
void paintDrape(
  Canvas canvas,
  Drape drape,
  Weave weave, {
  required int strips,
  required bool upright,
  required bool dark,
  double opacity = 1,
  double shadow = 1,
}) {
  final last = drape.rows - 1, middle = drape.cols ~/ 2;
  final lean = drape.x(middle, last) - drape.width / 2;
  final bottom = drape.y(middle, last);
  // Off the rod it hangs in front of everything, too far to throw one.
  if (shadow > 0 && !off('blur')) {
    canvas.drawRect(
      Rect.fromLTRB(8 + lean * .5, 8, drape.width + 6 + lean * .8, bottom + 12),
      Paint()
        ..color = (dark ? const Color(0xFF04071C) : const Color(0xFF2B3A7E))
            .withValues(alpha: (dark ? .55 : .26) * opacity * shadow)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 11),
    );
  }
  final mesh = drape.mesh(
    strips: strips,
    upright: upright,
    bandWidth: Weave.height,
    bandLength: Weave.width,
  );
  final paint = Paint()
    ..shader = ui.ImageShader(
      weave.cloth,
      TileMode.repeated,
      TileMode.clamp,
      Matrix4.identity().storage,
      filterQuality: FilterQuality.medium,
    )
    ..isAntiAlias = true;
  if (opacity < 1 && !off('layer')) {
    canvas.saveLayer(
      // In a hand it can be anywhere.
      drape.isAway
          ? null
          : Rect.fromLTWH(-30, -4, drape.width + 60, drape.height * 1.2),
      Paint()..color = Color.fromRGBO(0, 0, 0, opacity),
    );
  }
  if (!off('mesh')) canvas.drawVertices(mesh, BlendMode.modulate, paint);
  if (opacity < 1 && !off('layer')) canvas.restore();
  mesh.dispose();
}

/// The rod the cloths hang from. Runs off both sides of the screen.
class Rod extends StatelessWidget {
  const Rod({super.key});

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(double.infinity, 6),
    painter: _RodPainter(Theme.of(context).brightness == Brightness.dark),
  );
}

class _RodPainter extends CustomPainter {
  const _RodPainter(this.dark);
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    canvas
      ..drawRect(
        r,
        Paint()
          ..color = dark ? const Color(0xFF56639F) : const Color(0xFF6A78B5),
      )
      ..drawRect(
        Rect.fromLTWH(0, 1, size.width, 1.5),
        Paint()
          ..color = dark ? const Color(0xFF9AA7E0) : const Color(0xFFC3CDF2),
      )
      ..drawRect(
        Rect.fromLTWH(0, size.height - 1.5, size.width, 1.5),
        Paint()
          ..color = dark ? const Color(0xFF2B366F) : const Color(0xFF46549A),
      );
  }

  @override
  bool shouldRepaint(_RodPainter old) => old.dark != dark;
}
