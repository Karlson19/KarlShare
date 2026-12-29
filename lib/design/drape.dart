import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

/// A piece of cloth that hangs from a rod: a grid of points held together by
/// threads, moved by gravity, air and fingers.
///
/// Small on purpose. A cloth is about 200 points, takes well under a
/// millisecond a frame on a slow phone, and falls asleep when it stops moving.
class Drape {
  Drape({
    required this.width,
    required this.height,
    this.cols = 15,
    this.rows = 12,
    this.fullness = 1.17,
    int seed = 1,
  }) : _now = Float64List(cols * rows * 3),
       _before = Float64List(cols * rows * 3),
       _pin = Float64List(cols * 2),
       _dx = width * fullness / (cols - 1),
       _dy = height / (rows - 1) {
    final random = Random(seed);
    // More cloth than rod makes folds. This many waves of this depth use up
    // exactly the extra length.
    final folds = max(1.5, width / 58) + random.nextDouble() * .5;
    final k = folds * 2 * pi / width;
    final depth = 2 * sqrt(max(0, fullness - 1)) / k;
    final turn = random.nextDouble() * 2 * pi;
    for (var c = 0; c < cols; c++) {
      final x = c / (cols - 1) * width;
      _pin[c * 2] = x;
      _pin[c * 2 + 1] = depth * sin(k * x + turn);
    }
    hang();
  }

  final double width;
  final double height;
  final int cols;
  final int rows;
  final double fullness;

  final Float64List _now;
  final Float64List _before;
  final Float64List _pin;
  final double _dx;
  final double _dy;
  double _wind = 0;
  int _quiet = 0;

  bool get asleep => _quiet > 24;

  double x(int c, int r) => _now[(r * cols + c) * 3];
  double y(int c, int r) => _now[(r * cols + c) * 3 + 1];
  double z(int c, int r) => _now[(r * cols + c) * 3 + 2];

  /// Straight down, at rest.
  void hang() => _place((r) => r * _dy, 1);

  /// Rolled up at the rod, about to be let down.
  void gather() {
    _out = .06;
    _place((r) => r * _dy * _out, 1);
  }

  /// Flat, as it comes off the loom.
  void flat() => _place((r) => r * _dy, 0);

  void _place(double Function(int row) at, double folded) {
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final i = (r * cols + c) * 3;
        _now[i] = _before[i] = _pin[c * 2];
        _now[i + 1] = _before[i + 1] = at(r);
        _now[i + 2] = _before[i + 2] = _pin[c * 2 + 1] * folded;
      }
    }
    _hold = folded;
    _quiet = 0;
  }

  /// How far the rod's folds have formed, 0 to 1.
  double _hold = 1;

  /// How much of the length has come off the roll, 0 to 1.
  double _out = 1;

  void wake() => _quiet = 0;

  /// A breath of air from one side; -1 to 1 is gentle.
  void gust(double force) {
    _wind += force;
    _quiet = 0;
  }

  /// A finger, or a pointer, moving over it.
  void push(double px, double py, double vx, double vy, {double reach = 46}) {
    for (var i = cols * 3; i < _now.length; i += 3) {
      final dx = _now[i] - px, dy = _now[i + 1] - py;
      final near = 1 - (dx * dx + dy * dy) / (reach * reach);
      if (near <= 0) continue;
      _before[i] -= vx * near * .5;
      _before[i + 1] -= vy * near * .25;
      _before[i + 2] += near * 1.6; // Pressed away from us.
    }
    _quiet = 0;
  }

  /// The rod itself jerked sideways, as when a list of cloths is dragged.
  void shake(double vx) {
    for (var r = 1; r < rows; r++) {
      final much = vx * r / rows;
      for (var c = 0; c < cols; c++) {
        final i = (r * cols + c) * 3;
        _before[i] += much;
        _before[i + 2] += much * .3 * (c.isEven ? 1 : -1);
      }
    }
    _quiet = 0;
  }

  // ---- taken off the rod ---------------------------------------------------

  /// How well each column holds on to the rod: 1 on it, 0 let go, and in
  /// between on its way back.
  late final Float64List _on = Float64List(cols)..fillRange(0, cols, 1);

  /// Where each column started on its way back to the rod.
  late final Float64List _from = Float64List(cols * 3);

  /// The points the fingers have, each with its place next to them.
  List<(int, double, double)> _held = const [];
  double _handX = 0, _handY = 0;
  double _bunch = 1;

  /// How close together fingers get it.
  static const _grip = .5;

  bool get isHeld => _held.isNotEmpty;

  /// Not, or not only, held by the rod.
  bool get isAway => isHeld || pinned < cols;

  /// How many columns still hang on the rod.
  int get pinned => _on.where((v) => v == 1).length;

  /// Fingers close on the cloth at ([px], [py]).
  void grab(double px, double py, {double reach = 56}) {
    _handX = px;
    _handY = py;
    _bunch = 1;
    var nearest = cols, best = double.infinity;
    final held = <(int, double, double)>[];
    for (var c = 0; c < cols; c++) {
      if (_on[c] != 1) _on[c] = 0; // Caught on its way back.
    }
    for (var i = cols; i < cols * rows; i++) {
      final dx = _now[i * 3] - px, dy = _now[i * 3 + 1] - py;
      final far = dx * dx + dy * dy;
      if (far < best) {
        best = far;
        nearest = i;
      }
      if (far < reach * reach) held.add((i, dx, dy));
    }
    _held = held.isEmpty ? [(nearest, 0, 0)] : held;
    _quiet = 0;
  }

  /// The fingers go to ([px], [py]).
  void carry(double px, double py) {
    _handX = px;
    _handY = py;
    _quiet = 0;
  }

  /// Leaves [n] columns on the rod. Those nearest to the fingers go first,
  /// because that is where it is pulled hardest. Answers how many let go now.
  int tear(int n) {
    var gone = 0;
    while (pinned > max(0, n)) {
      var next = -1;
      for (var c = 0; c < cols; c++) {
        if (_on[c] != 1) continue;
        if (next < 0 ||
            (_pin[c * 2] - _handX).abs() < (_pin[next * 2] - _handX).abs()) {
          next = c;
        }
      }
      _on[next] = 0;
      gone++;
    }
    if (gone > 0) _quiet = 0;
    return gone;
  }

  /// The fingers let go. What had left the rod flies back to it.
  void release() {
    _held = const [];
    for (var c = 0; c < cols; c++) {
      if (_on[c] == 1) continue;
      for (var a = 0; a < 3; a++) {
        _from[c * 3 + a] = _now[c * 3 + a];
      }
      // One after the other, from where the fingers were.
      final far = (_pin[c * 2] - _handX).abs() / width;
      _on[c] = -.5 * min(1, far) - 1e-3;
    }
    _quiet = 0;
  }

  /// The way back to the rod: a throw that slows down as it arrives.
  static double _throw(double t) => 1 - pow(1 - t, 3).toDouble();

  void _hang() {
    final p = _now;
    for (var c = 0; c < cols; c++) {
      final i = c * 3;
      if (_held.isEmpty && _on[c] != 1) {
        _on[c] = min(1, _on[c] + _tick / .42);
      } else if (_on[c] == 0) {
        continue; // It is in the hand, with nothing to hold it up here.
      }
      final t = _throw(_on[c].clamp(0, 1)), z = _pin[c * 2 + 1] * _hold;
      p[i] = _from[i] + (_pin[c * 2] - _from[i]) * t;
      p[i + 1] = _from[i + 1] * (1 - t);
      p[i + 2] = _from[i + 2] + (z - _from[i + 2]) * t;
    }
  }

  void _follow() {
    for (final (i, dx, dy) in _held) {
      _now[i * 3] = _handX + dx * _bunch;
      _now[i * 3 + 1] = _handY + dy * _bunch;
    }
  }

  static const _tick = 1 / 60;
  static const _gravity = 1900 * _tick * _tick;
  double _left = 0;

  /// Moves on by [dt] seconds, in even steps so it feels the same on a 60 and
  /// a 120 Hz screen.
  void advance(double dt) {
    _left = min(_left + dt, _tick * 3);
    while (_left >= _tick) {
      _left -= _tick;
      _step();
    }
  }

  void settle([int steps = 160]) {
    for (var i = 0; i < steps; i++) {
      _step();
    }
  }

  void _step() {
    final p = _now, q = _before;
    if (_hold < 1) _hold = min(1, _hold + _tick / .5);
    if (_out < 1) _out = min(1, _out + _tick / .42 * (.35 + _out));
    final down = _dy * _out;
    _wind *= .965;
    final windX = _wind * .22, windZ = _wind * .5;
    var fastest = 0.0;
    // Off the rod, nothing calls it back to its old place.
    final memory = pinned / cols;
    // And it can be gathered as closely as a hand does.
    final stiff = .3 + .7 * memory;
    // Fingers that pull gather it between them.
    if (isHeld && _bunch > _grip) _bunch = max(_grip, _bunch - _tick * 2);
    for (var i = 0; i < p.length; i += 3) {
      if (i < cols * 3 && (_on[i ~/ 3] != 0 || !isHeld)) continue;
      final low = (i ~/ (cols * 3)) / rows;
      for (var a = 0; a < 3; a++) {
        final v = (p[i + a] - q[i + a]) * .975;
        q[i + a] = p[i + a];
        p[i + a] += v;
        if (v.abs() > fastest) fastest = v.abs();
      }
      // Cloth remembers how it was folded, faintly, and that is what brings it
      // back in order however roughly it was handled.
      final c = i ~/ 3 % cols;
      p[i] += windX * low + (_pin[c * 2] - p[i]) * .006 * memory;
      p[i + 1] += _gravity;
      // Thrown up to the rod, it does not go past it.
      if (memory < 1 && !isHeld && p[i + 1] < 0) p[i + 1] = q[i + 1] = 0;
      p[i + 2] +=
          windZ * low * (.6 + .4 * sin(p[i] * .05 + _wind * 3)) +
          (_pin[c * 2 + 1] * _hold - p[i + 2]) * .02;
    }
    _hang();
    _follow();
    for (var n = 0; n < 5; n++) {
      for (var r = 0; r < rows; r++) {
        final row = r * cols;
        for (var c = 0; c < cols; c++) {
          final i = row + c;
          // Down first: the thread above carries the weight.
          if (r > 0) _pull(i - cols, i, down, r > 1 || _isLoose(c) ? .35 : 0);
          if (r == 0) {
            // On the rod nothing pulls them together.
            if (c == 0 || !_isLoose(c) && !_isLoose(c - 1)) continue;
            _pull(
              i - 1,
              i,
              _dx,
              !_isLoose(c)
                  ? 1
                  : _isLoose(c - 1)
                  ? .5
                  : 0,
            );
            continue;
          }
          if (c > 0) _pull(i - 1, i, _dx, .5, stiff);
          if (c > 1 && memory > 0) _soften(i - 2, i, _dx * 2);
        }
      }
      _follow();
    }
    _quiet = fastest < .035 && _wind.abs() < .02 && _hold == 1 && _out == 1
        ? _quiet + 1
        : 0;
    if (isHeld || memory < 1) _quiet = 0;
  }

  /// In the air, held up by nothing but the rest of the cloth.
  bool _isLoose(int column) => _on[column] == 0 && isHeld;

  /// Threads do not stretch. [up] is how much of the correction the first
  /// point takes; the rest goes to the second.
  void _pull(int a, int b, double rest, double up, [double stiff = 1]) {
    final p = _now;
    final i = a * 3, j = b * 3;
    final dx = p[j] - p[i], dy = p[j + 1] - p[i + 1], dz = p[j + 2] - p[i + 2];
    final d = sqrt(dx * dx + dy * dy + dz * dz);
    if (d < 1e-6) return;
    final f = (d - rest) / d * (d < rest ? stiff : 1);
    p[i] += dx * f * up;
    p[i + 1] += dy * f * up;
    p[i + 2] += dz * f * up;
    final down = 1 - up;
    p[j] -= dx * f * down;
    p[j + 1] -= dy * f * down;
    p[j + 2] -= dz * f * down;
  }

  /// Cloth bends, but not sharply.
  void _soften(int a, int b, double rest) {
    final p = _now;
    final i = a * 3, j = b * 3;
    final dx = p[j] - p[i], dy = p[j + 1] - p[i + 1], dz = p[j + 2] - p[i + 2];
    final d = sqrt(dx * dx + dy * dy + dz * dz);
    final least = rest * .72;
    if (d >= least || d < 1e-6) return;
    final f = (d - least) / d * .25;
    p[i] += dx * f;
    p[i + 2] += dz * f;
    p[j] -= dx * f;
    p[j + 2] -= dz * f;
  }

  // ---- drawing -------------------------------------------------------------

  /// Light falls from the upper left, in front.
  static const _lx = -.60, _ly = -.20, _lz = .775;

  // The points are few so that moving them is cheap. For drawing, a curve is
  // laid through them, twice as fine each way, or the hem would show corners.
  late final int _fineCols = cols * 2 - 1;
  late final int _fineRows = rows * 2 - 1;
  late final Float64List _fine = Float64List(_fineCols * _fineRows * 3);

  void _smooth() {
    final f = _fine, wide = _fineCols * 3;
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final from = (r * cols + c) * 3, to = r * 2 * wide + c * 6;
        f[to] = _now[from];
        f[to + 1] = _now[from + 1];
        f[to + 2] = _now[from + 2];
      }
    }
    for (var r = 0; r < _fineRows; r += 2) {
      for (var c = 1; c < _fineCols; c += 2) {
        _between(r * wide + c * 3, 3, c == 1, c == _fineCols - 2);
      }
    }
    for (var r = 1; r < _fineRows; r += 2) {
      for (var c = 0; c < _fineCols; c++) {
        _between(r * wide + c * 3, wide, r == 1, r == _fineRows - 2);
      }
    }
  }

  /// The point half way along the curve through its four neighbours, which are
  /// one and three [step]s to either side.
  void _between(int at, int step, bool first, bool last) {
    final f = _fine;
    for (var i = at; i < at + 3; i++) {
      final b = f[i - step], c = f[i + step];
      final a = first ? 2 * b - c : f[i - step * 3];
      final d = last ? 2 * c - b : f[i + step * 3];
      f[i] = (9 * (b + c) - a - d) / 16;
    }
  }

  double _fx(int c, int r) => _fine[(r * _fineCols + c) * 3];
  double _fy(int c, int r) => _fine[(r * _fineCols + c) * 3 + 1];
  double _fz(int c, int r) => _fine[(r * _fineCols + c) * 3 + 2];

  double _light(int c, int r) {
    final l = max(0, c - 1), o = min(_fineCols - 1, c + 1);
    final u = max(0, r - 1), d = min(_fineRows - 1, r + 1);
    final ax = _fx(o, r) - _fx(l, r),
        ay = _fy(o, r) - _fy(l, r),
        az = _fz(o, r) - _fz(l, r);
    final bx = _fx(c, d) - _fx(c, u),
        by = _fy(c, d) - _fy(c, u),
        bz = _fz(c, d) - _fz(c, u);
    final nx = ay * bz - az * by,
        ny = az * bx - ax * bz,
        nz = ax * by - ay * bx;
    final n = sqrt(nx * nx + ny * ny + nz * nz);
    if (n < 1e-6) return 1;
    return (nx * _lx + ny * _ly + nz * _lz) / n;
  }

  /// The cloth as triangles. It is sewn from [strips] narrow strips, each with
  /// its own place on the long band it was cut from. With [upright] they hang
  /// lengthwise, otherwise they lie across. [scale] is image pixels per pixel.
  ui.Vertices mesh({
    required int strips,
    required bool upright,
    required double bandWidth,
    required double bandLength,
    double shade = 1,
  }) {
    _smooth();
    final across = upright ? _fineCols : _fineRows;
    final along = upright ? _fineRows : _fineCols;
    final per = (across - 1) ~/ strips;
    assert(per * strips == across - 1, 'points must fall on the seams');
    final count = strips * (per + 1) * along;
    final place = Float32List(count * 2);
    final thread = Float32List(count * 2);
    final colour = Int32List(count);
    final order = Uint16List(strips * per * (along - 1) * 6);
    final cut = (upright ? width : height) / strips;
    final scale = bandWidth / cut;
    final step = (upright ? _dy : width / (cols - 1)) / 2 * scale;
    var v = 0, o = 0;
    for (var s = 0; s < strips; s++) {
      final shift = ((s * .37) % 1) * bandLength;
      for (var i = 0; i <= per; i++) {
        for (var j = 0; j < along; j++) {
          final c = upright ? s * per + i : j;
          final r = upright ? j : s * per + i;
          // A little closer looks a little larger.
          final near = 1 + _fz(c, r) / 900;
          place[v * 2] = (_fx(c, r) - width / 2) * near + width / 2;
          place[v * 2 + 1] = _fy(c, r) * near;
          thread[v * 2] = shift + j * step;
          // Half a pixel in, so that no strip borrows its neighbour's edge.
          thread[v * 2 + 1] = .5 + i / per * (bandWidth - 1);
          final lit = _light(c, r);
          // Folds that turn away fall into blue shadow.
          final b = (.26 + .84 * max(0, lit)).clamp(0.0, 1.0);
          final t = 1 + (b - 1) * shade;
          final red = (255 * t).round();
          final blue = (255 * min(1, t * .88 + .12)).round();
          colour[v] = 0xFF000000 | red << 16 | red << 8 | blue;
          if (i < per && j < along - 1) {
            final a = v, b = v + 1, c2 = v + along, d = v + along + 1;
            order[o++] = a;
            order[o++] = b;
            order[o++] = c2;
            order[o++] = b;
            order[o++] = d;
            order[o++] = c2;
          }
          v++;
        }
      }
    }
    return ui.Vertices.raw(
      ui.VertexMode.triangles,
      place,
      textureCoordinates: thread,
      colors: colour,
      indices: order,
    );
  }
}
