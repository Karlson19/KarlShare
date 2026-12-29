import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import 'drape.dart';
import 'hanging.dart';
import 'theme.dart';
import 'off.dart';
import 'weave.dart';

/// A transfer, drawn as the cloth of the device it comes from: woven where
/// blocks have arrived, bare threads where they have not.
class Cloth extends StatefulWidget {
  const Cloth({
    super.key,
    required this.id,
    this.picture,
    this.strips = 5,
    this.gap = 3,
    this.searching = false,
    this.resting = false,
    this.finished = false,
  });

  /// Whose cloth it is.
  final String id;

  /// How much of each slice has arrived, 0 to 255. Null for a whole cloth.
  final Uint8List? picture;

  /// Narrow strips, one below the other, filled like lines of writing.
  final int strips;
  final double gap;

  /// A shuttle goes back and forth: we are waiting for something.
  final bool searching;

  /// Nothing is moving on purpose.
  final bool resting;

  /// Off the loom: the strips are sewn together and the cloth hangs free.
  final bool finished;

  @override
  State<Cloth> createState() => _ClothState();
}

class _ClothState extends State<Cloth> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _repaint = ValueNotifier(0);
  Weave? _weave;
  late Float32List _shown = _target();
  Duration _last = Duration.zero;
  double _shuttle = 0;

  /// 0 while the strips are apart, 1 when they are sewn together.
  double _sewn = 0;

  /// Once it is off the loom.
  Drape? _drape;
  Size _size = Size.zero;
  double _dim = 1;

  Float32List _target() {
    final p = widget.picture;
    final out = Float32List(p?.length ?? 1);
    for (var i = 0; i < out.length; i++) {
      out[i] = p == null ? 1 : p[i] / 255;
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    _dim = widget.resting ? .5 : 1;
    _load();
  }

  void _load() {
    _weave = Weave.ready(widget.id);
    if (_weave != null) return;
    final id = widget.id;
    Weave.of(id).then((w) {
      if (mounted && id == widget.id) setState(() => _weave = w);
    });
  }

  bool _first = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Opened after it was done: it already hangs.
    if (_first && widget.finished) _sewn = 1;
    _first = false;
    _wake();
  }

  void _release() {
    // Points have to fall on the seams.
    final per = max(2, (_size.height / widget.strips / 16).round());
    final drape = _drape = Drape(
      width: _size.width,
      height: _size.height,
      cols: (_size.width / 17).round().clamp(12, 44),
      rows: widget.strips * per + 1,
      fullness: 1.09,
      seed: widget.id.hashCode,
    );
    if (context.isStill) {
      drape.settle();
    } else {
      drape
        ..flat()
        ..gust(2.6);
    }
  }

  void _touch(PointerEvent e) {
    if (_drape == null || context.isStill || e.delta == Offset.zero) return;
    final d = e.delta;
    _drape!.push(e.localPosition.dx, e.localPosition.dy, d.dx, d.dy, reach: 70);
    _wake();
  }

  @override
  void didUpdateWidget(Cloth old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _load();
    final target = _target();
    if (target.length != _shown.length) {
      _shown = target;
      _painted = Float32List.fromList(target);
    }
    if (!widget.finished && old.finished) {
      _sewn = 0;
      _drape = null;
    }
    _wake();
  }

  /// Weaving goes in beats, as it does on a loom. A transfer can take an hour,
  /// and a screen that redraws itself 60 or 120 times a second all that time
  /// takes the battery, and on a small phone the speed, with it.
  Timer? _beat;
  static const _beatTime = Duration(milliseconds: 40);
  late Float32List _painted = Float32List.fromList(_shown);

  /// Moves by itself, and needs every frame.
  bool get _lively => widget.searching || widget.finished;

  void _wake() {
    if (_lively) {
      _beat?.cancel();
      _beat = null;
      if (_ticker.isActive) return;
      _last = Duration.zero;
      _ticker.start();
    } else {
      _ticker.stop();
      _beat ??= Timer.periodic(_beatTime, (_) => _onBeat());
    }
  }

  void _onBeat() {
    final (moved, busy) = _follow(_beatTime.inMilliseconds / 1000);
    if (moved) {
      // Less than a pixel is not worth a frame.
      final pixel =
          _shown.length /
          max(1, widget.strips) /
          max(1, _size.width * MediaQuery.devicePixelRatioOf(context));
      var most = busy ? 0.0 : 1.0;
      if (_dim != 1 && _dim != .5) most = 1;
      for (var i = 0; i < _shown.length && most < pixel; i++) {
        most = max(most, (_shown[i] - _painted[i]).abs());
      }
      if (most >= pixel) {
        _painted = Float32List.fromList(_shown);
        _repaint.value++;
      }
    }
    if (!busy) {
      _beat?.cancel();
      _beat = null;
    }
  }

  /// Follows the engine, which speaks five times a second, without steps.
  (bool moved, bool busy) _follow(double dt) {
    final still = context.isStill;
    var moved = false, busy = false;
    final p = widget.picture;
    final follow = still ? 1.0 : 1 - exp(-dt / .12);
    for (var i = 0; i < _shown.length; i++) {
      final to = p == null ? 1.0 : p[i] / 255;
      final gap = to - _shown[i];
      if (gap == 0) continue;
      moved = true;
      if (gap.abs() < .004) {
        _shown[i] = to;
      } else {
        _shown[i] += gap * follow;
        busy = true;
      }
    }
    final dim = widget.resting ? .5 : 1.0;
    if (_dim != dim) {
      moved = true;
      _dim = (_dim - dim).abs() < .01 ? dim : _dim + (dim - _dim) * follow;
      busy = busy || _dim != dim;
    }
    return (moved, busy);
  }

  void _tick(Duration now) {
    final dt = min((now - _last).inMicroseconds / 1e6, .1);
    _last = now;
    final still = context.isStill;
    final p = widget.picture;
    var (moved, busy) = _follow(dt);
    if (widget.searching && !still) {
      _shuttle = (_shuttle + dt / 3.6) % 1;
      moved = busy = true;
    }
    if (widget.finished && !_size.isEmpty) {
      final whole = _shown.every((v) => v == 1);
      if (_sewn < 1 && (whole || p == null)) {
        _sewn = still ? 1 : min(1, _sewn + dt / .34);
        moved = busy = true;
      }
      // With files left out there are holes, and it stays on the loom.
      if (_sewn >= 1 && _drape == null && (whole || p == null)) {
        _release();
        moved = true;
      }
      if (_drape case final drape? when !still) {
        if (!drape.asleep) {
          drape.advance(dt);
          moved = busy = true;
        }
      }
    }
    if (moved) _repaint.value++;
    if (!busy) _ticker.stop();
  }

  @override
  void dispose() {
    _beat?.cancel();
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.biggest != _size) {
        _size = box.biggest;
        if (_drape != null) _release();
      }
      return Listener(
        onPointerMove: _touch,
        onPointerHover: _touch,
        child: _paint(context),
      );
    },
  );

  Widget _paint(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _ClothPainter(
        this,
        _repaint,
        _weave,
        widget,
        Theme.of(context).brightness == Brightness.dark,
      ),
      size: Size.infinite,
    ),
  );
}

class _ClothPainter extends CustomPainter {
  _ClothPainter(
    this.state,
    Listenable repaint,
    this.weave,
    this.look,
    this.dark,
  ) : super(repaint: repaint);

  final _ClothState state;
  final Weave? weave;
  final Cloth look;
  final bool dark;

  @override
  bool shouldRepaint(_ClothPainter old) => true;

  ui.ImageShader _thread(ui.Image image, double scale, double x, double y) =>
      ui.ImageShader(
        image,
        TileMode.repeated,
        TileMode.clamp,
        Matrix4.diagonal3Values(scale, scale, 1).storage
          ..[12] = x
          ..[13] = y,
        filterQuality: FilterQuality.medium,
      );

  @override
  void paint(Canvas canvas, Size size) {
    final weave = this.weave;
    if (weave == null || size.isEmpty || off('cloth')) return;
    final strips = look.strips;
    if (state._drape case final drape?) {
      paintDrape(
        canvas,
        drape,
        weave,
        strips: strips,
        upright: false,
        dark: dark,
      );
      return;
    }
    final gap = look.gap * (1 - Ease.inOut.transform(state._sewn));
    final cells = state._shown;
    final perStrip = max(1, cells.length ~/ strips);
    final h = (size.height - gap * (strips - 1)) / strips;
    final scale = h / Weave.height;
    final repeat = Weave.width * scale;
    final wide = size.width / perStrip;
    final paint = Paint();
    final front = Paint()..color = const Color(0xCCFFFFFF);

    for (var s = 0; s < strips; s++) {
      final y = s * (h + gap);
      // Strips cut from one long band never line up exactly.
      final shift = -((s * .37) % 1) * repeat;
      final from = cells.length == 1 ? 0 : s * perStrip;
      final to = cells.length == 1 ? 1 : from + perStrip;

      if (cells.sublist(from, to).any((c) => c < 1)) {
        paint
          ..shader = _thread(weave.warp(dark: dark), scale, shift, y)
          ..color = Color.fromRGBO(255, 255, 255, .45 + .55 * state._dim);
        canvas.drawRect(Rect.fromLTWH(0, y, size.width, h), paint);
      }

      paint
        ..shader = _thread(weave.cloth, scale, shift, y)
        ..color = Color.fromRGBO(255, 255, 255, state._dim);
      double? start;
      for (var c = from; c < to; c++) {
        final left = (c - from) * wide;
        final part = cells[c];
        if (part > 0) start ??= left;
        if (part >= 1 && c < to - 1) continue;
        if (start == null) continue;
        final end = left + wide * part;
        canvas.drawRect(Rect.fromLTRB(start, y, end, y + h), paint);
        if (part > 0 && part < 1 && state._dim == 1) {
          // Where the reed has just beaten the last thread in.
          canvas.drawRect(Rect.fromLTWH(end - 1, y, 1, h), front);
        }
        start = null;
      }
    }

    if (look.searching) _paintShuttle(canvas, size, h);
  }

  /// The boat that carries the thread from one hand to the other.
  void _paintShuttle(Canvas canvas, Size size, double h) {
    final strip = look.strips ~/ 2;
    final y = strip * (h + look.gap) + h / 2;
    final t = state._shuttle * 2;
    final going = t < 1;
    final along = Ease.inOut.transform(going ? t : t - 1);
    const long = 40.0;
    // Seen against bare threads, which are pale by day and dark by night.
    final boat = dark ? WeaveDesign.cotton : Dyes.light.primary;
    final x = -long + (going ? along : 1 - along) * (size.width + long * 2);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawLine(
      Offset(going ? 0 : size.width, y),
      Offset(x, y),
      Paint()
        ..color = boat
        ..strokeWidth = 1.5,
    );
    final tall = min(h * .34, 13.0);
    canvas.drawPath(
      Path()
        ..moveTo(x - long / 2, y)
        ..quadraticBezierTo(x, y - tall, x + long / 2, y)
        ..quadraticBezierTo(x, y + tall, x - long / 2, y)
        ..close(),
      Paint()..color = boat,
    );
    canvas.restore();
  }
}

/// A square cut from a device's cloth, to know it by.
class Swatch extends StatefulWidget {
  const Swatch(this.id, {super.key, this.size = 40, this.faded = false});

  final String id;
  final double size;
  final bool faded;

  @override
  State<Swatch> createState() => _SwatchState();
}

class _SwatchState extends State<Swatch> {
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(Swatch old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _load();
  }

  void _load() {
    if (Weave.ready(widget.id) != null) return;
    Weave.of(widget.id).then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: widget.size,
    child: CustomPaint(
      painter: _SwatchPainter(Weave.ready(widget.id), widget.faded),
    ),
  );
}

class _SwatchPainter extends CustomPainter {
  const _SwatchPainter(this.weave, this.faded);

  final Weave? weave;
  final bool faded;

  @override
  void paint(Canvas canvas, Size size) {
    final w = weave;
    if (w == null) return;
    canvas.drawImageRect(
      w.cloth,
      const Rect.fromLTWH(0, 0, Weave.height, Weave.height),
      Offset.zero & size,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(255, 255, 255, faded ? .4 : 1),
    );
  }

  @override
  bool shouldRepaint(_SwatchPainter old) =>
      old.weave != weave || old.faded != faded;
}
