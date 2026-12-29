import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'drape.dart';
import 'hanging.dart';
import 'theme.dart';
import 'weave.dart';

/// A cloth that can be pulled off its rod. It lets go thread by thread, stays
/// between the fingers wherever they go, and is in the hand once they leave
/// the glass. Let go too early, and it flies back.
class LooseCloth extends StatefulWidget {
  const LooseCloth(
    this.id, {
    super.key,
    required this.width,
    required this.height,
    required this.away,
    required this.onTaken,
  });

  final String id;
  final double width;
  final double height;

  /// It is in the hand, and the rod is bare.
  final bool away;
  final VoidCallback onTaken;

  /// How far it is pulled until the first and until the last thread lets go.
  static const slack = 22.0, reach = 150.0;

  @override
  State<LooseCloth> createState() => _LooseClothState();
}

class _LooseClothState extends State<LooseCloth>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _repaint = ValueNotifier(0);
  final _air = OverlayPortalController();
  final _anchor = LayerLink();
  final _fingers = <int, Offset>{};
  late Drape _drape;
  Weave? _weave;
  Duration _last = Duration.zero;
  double _shown = 0;

  /// The middle of the fingers, and what makes up for one that comes or goes.
  Offset _hand = Offset.zero, _jump = Offset.zero, _start = Offset.zero;

  /// 0 on the glass, 1 gone up into the hand. Null while it is not on its way.
  double? _lift;
  bool _started = false;

  int get _strips => max(3, (widget.width / 44).round());

  @override
  void initState() {
    super.initState();
    _make();
    _load();
  }

  void _make() {
    final per = max(3, (widget.width / _strips / 11).round());
    _drape = Drape(
      width: widget.width,
      height: widget.height,
      cols: _strips * per + 1,
      rows: max(8, (widget.height / 17).round()),
      seed: widget.id.hashCode,
    );
  }

  void _load() {
    _weave = Weave.ready(widget.id);
    if (_weave != null) return;
    Weave.of(widget.id).then((w) {
      if (!mounted) return;
      _weave = w;
      _wake();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    widget.away ? _lift = 1 : _drop();
  }

  @override
  void didUpdateWidget(LooseCloth old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _load();
    if (old.width != widget.width || old.height != widget.height) {
      _make();
      _drape.settle(60);
    }
    if (old.away == widget.away) return;
    if (!widget.away) {
      _drop();
    } else if (_lift == null) {
      _rise(); // By the button, with no fingers on it.
    }
  }

  void _drop() {
    _lift = null;
    _shown = 0;
    _make();
    context.isStill ? _drape.settle() : _drape.gather();
    _wake();
  }

  void _rise() {
    if (!_drape.isHeld) {
      _hand = Offset(widget.width / 2, widget.height * .3);
      _drape
        ..grab(_hand.dx, _hand.dy)
        ..tear(0);
    }
    _lift = 0;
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
    final still = context.isStill;
    if (_weave != null) {
      _shown = min(1, _shown + dt / .18);
      if (!still) _drape.advance(dt);
      if (_lift case final lift?) _lift = min(1, lift + dt / .3);
    }
    final flies = _drape.isAway || _lift != null && _lift! < 1;
    if (flies != _air.isShowing) flies ? _air.show() : _air.hide();
    _repaint.value++;
    final rests = _lift == 1 || _drape.asleep || still && _lift == null;
    if (rests && _shown >= 1) _ticker.stop();
  }

  // ---- fingers --------------------------------------------------------------

  Offset get _middle =>
      _fingers.values.fold(Offset.zero, (a, b) => a + b) /
      _fingers.length.toDouble();

  void _down(PointerDownEvent e) {
    if (widget.away || _lift != null) return;
    final before = _fingers.isEmpty ? null : _hand;
    _fingers[e.pointer] = e.localPosition;
    if (before != null) {
      _jump = before - _middle; // One more finger does not move it.
      return;
    }
    _jump = Offset.zero;
    _hand = _start = e.localPosition;
    if (context.isStill) return;
    HapticFeedback.selectionClick();
    _drape.grab(_hand.dx, _hand.dy);
    _wake();
  }

  void _move(PointerMoveEvent e) {
    if (!_fingers.containsKey(e.pointer)) return;
    _fingers[e.pointer] = e.localPosition;
    _hand = _middle + _jump;
    if (!_drape.isHeld) return;
    _drape.carry(_hand.dx, _hand.dy);
    if (_drape.pinned == 0) return _wake();
    final pulled = (_hand - _start).distance - LooseCloth.slack;
    final part = pulled / (LooseCloth.reach - LooseCloth.slack);
    if (_drape.tear((_drape.cols * (1 - part)).ceil()) > 0) {
      _drape.pinned == 0
          ? HapticFeedback.mediumImpact()
          : HapticFeedback.selectionClick();
    }
    _wake();
  }

  void _up(PointerEvent e) {
    if (!_fingers.containsKey(e.pointer)) return;
    if (_fingers.length > 1) {
      _fingers.remove(e.pointer);
      _jump = _hand - _middle;
      return;
    }
    _fingers.clear();
    final taken =
        e is PointerUpEvent &&
        (_drape.isHeld ? _drape.pinned == 0 : context.isStill);
    if (taken) {
      _rise();
      widget.onTaken();
    } else {
      _drape.release();
      _wake();
    }
  }

  void _hover(PointerHoverEvent e) {
    if (context.isStill || widget.away || _drape.isHeld) return;
    final at = e.localPosition;
    _drape.push(at.dx, at.dy, e.delta.dx, e.delta.dy);
    _wake();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    CustomPaint paint({required bool inAir}) => CustomPaint(
      size: Size(widget.width, widget.height),
      painter: _LoosePainter(this, _repaint, dark, inAir),
    );
    return CompositedTransformTarget(
      link: _anchor,
      child: OverlayPortal(
        controller: _air,
        // Above everything else on the screen: it is nearer to the fingers.
        overlayChildBuilder: (_) => Positioned(
          left: 0,
          top: 0,
          child: IgnorePointer(
            child: CompositedTransformFollower(
              link: _anchor,
              child: paint(inAir: true),
            ),
          ),
        ),
        child: RawGestureDetector(
          gestures: {
            // Nothing below may take a finger that has hold of it, to scroll.
            EagerGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                  EagerGestureRecognizer.new,
                  (_) {},
                ),
          },
          child: MouseRegion(
            cursor: widget.away ? MouseCursor.defer : SystemMouseCursors.grab,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _up,
              onPointerHover: _hover,
              child: paint(inAir: false),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty('threads on the rod', _drape.pinned))
      ..add(DoubleProperty('on its way into the hand', _lift));
  }
}

class _LoosePainter extends CustomPainter {
  _LoosePainter(this.state, Listenable repaint, this.dark, this.inAir)
    : super(repaint: repaint);

  final _LooseClothState state;
  final bool dark;
  final bool inAir;

  @override
  void paint(Canvas canvas, Size size) {
    final s = state, weave = s._weave;
    if (weave == null || s._shown == 0 || inAir != s._air.isShowing) return;
    final lift = s._lift;
    if (lift == 1) return;
    var opacity = s._shown;
    if (lift != null) {
      // Up from the glass, towards whoever looks at it.
      final t = 1 - pow(1 - lift, 2).toDouble(), scale = 1 + .35 * t;
      opacity *= 1 - lift * lift;
      canvas
        ..translate(s._hand.dx, s._hand.dy - 40 * t)
        ..scale(scale)
        ..translate(-s._hand.dx, -s._hand.dy);
    }
    paintDrape(
      canvas,
      s._drape,
      weave,
      strips: s._strips,
      upright: true,
      dark: dark,
      opacity: opacity,
      shadow: inAir ? 0 : 1,
    );
  }

  @override
  bool shouldRepaint(_LoosePainter old) =>
      old.state != state || old.dark != dark || old.inAir != inAir;
}
