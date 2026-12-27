import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// The cloth of one device: a strip pattern made from its key, so the same
/// device always has the same one. See DESIGN.md.
class Weave {
  Weave._(this.cloth, this._warpNight, this._warpDay);

  /// Woven, and the bare threads before weaving. Both repeat along the strip.
  final ui.Image cloth;
  final ui.Image _warpNight;
  final ui.Image _warpDay;

  ui.Image warp({required bool dark}) => dark ? _warpNight : _warpDay;

  /// Threads across a strip, picks along one repeat, and pixels for each.
  static const threads = 38;
  static const picks = 84;
  static const _px = 4;
  static const double height = 1.0 * threads * _px;
  static const double width = 1.0 * picks * _px;

  static final Map<String, Weave> _made = {};
  static final Map<String, Future<Weave>> _making = {};

  /// Null until [of] has finished once for this device.
  static Weave? ready(String id) => _made[id];

  static Future<Weave> of(String id) => _making[id] ??= _weave(id);

  static Future<Weave> _weave(String id) async {
    final design = WeaveDesign.of(id);
    final weave = Weave._(
      await _image(design.paintCloth()),
      await _image(design.paintWarp(washed: WeaveDesign.washed)),
      await _image(design.paintWarp(washed: WeaveDesign.indigo)),
    );
    _made[id] = weave;
    return weave;
  }

  static Future<ui.Image> _image(Uint8List pixels) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      picks * _px,
      threads * _px,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }
}

/// Which colour every thread has. Always the same on both halves, the way a
/// strip is warped on a loom.
class WeaveDesign {
  WeaveDesign._(this.warp, this.bars, this._noise);

  /// Colour of each thread across the strip.
  final List<Color> warp;

  /// Colour of the weft where it shows on top, for each pick along the
  /// repeat; null where the warp covers it, as it mostly does.
  final List<Color?> bars;
  final int _noise;

  static const vat = Color(0xFF131B52);
  static const indigo = Color(0xFF3B4FB4);
  static const washed = Color(0xFF6F84DB);
  static const sky = Color(0xFFABBDF4);
  static const cotton = Color(0xFFF4F5FC);

  /// One coloured thread each. No yellow: in the app, yellow asks a question.
  static const accents = [
    Color(0xFFD8455C), // madder
    Color(0xFF3AA876), // leaf
    Color(0xFFD9772B), // kola
    Color(0xFF29A9BD), // sky water
    Color(0xFFB07BE4), // bean flower
    Color(0xFFF08FA0), // hibiscus tea
  ];

  factory WeaveDesign.of(String id) {
    // Any text will do; a real id is the hex of a public key.
    var seed = 0x811C9DC5;
    for (final c in id.codeUnits) {
      seed = (seed ^ c) * 0x01000193 & 0xFFFFFFFF;
    }
    final random = _Dice(seed);
    T pick<T>(List<T> from) => from[random.nextInt(from.length)];

    const half = Weave.threads ~/ 2;
    final accent = pick(accents);
    final deep = random.nextBool() ? vat : indigo;
    final light = random.nextInt(3) == 0 ? sky : cotton;

    // From the edge to the middle: bands that swap between deep and light,
    // with one coloured line where two of them meet.
    final side = <Color>[washed];
    final accentAt = 1 + random.nextInt(3);
    var band = 0;
    var isDeep = random.nextBool();
    while (side.length < half) {
      final wide = isDeep ? 3 + random.nextInt(5) : 1 + random.nextInt(4);
      final colour = isDeep
          ? (band > 1 && random.nextInt(3) == 0 ? indigo : deep)
          : (random.nextInt(4) == 0 ? washed : light);
      side.addAll(List.filled(wide, colour));
      if (++band == accentAt) {
        side.addAll(List.filled(1 + random.nextInt(2), accent));
      }
      isDeep = !isDeep;
    }
    final kept = side.sublist(0, half);
    final warp = [...kept, ...kept.reversed];

    // Some weavers let the weft show at even steps.
    final bars = List<Color?>.filled(Weave.picks, null);
    final step = pick(const [0, 21, 28, 28, 42]);
    if (step > 0) {
      final wide = 2 + random.nextInt(4);
      final colour = pick([light, light, washed, accent]);
      final twin = random.nextBool();
      for (var p = 0; p < Weave.picks; p += step) {
        for (var i = 0; i < wide; i++) {
          final at = p + step ~/ 3 + i;
          bars[at % Weave.picks] = colour;
          if (twin) bars[(at + wide + 3) % Weave.picks] = colour;
        }
      }
    }
    return WeaveDesign._(warp, bars, seed);
  }

  Uint8List _blank() =>
      Uint8List(Weave.picks * Weave._px * Weave.threads * Weave._px * 4);

  /// Plain weave: each thread goes over and under in turn. Only light and
  /// shade tell them apart, and that is what makes it look like cloth.
  Uint8List paintCloth() {
    const px = Weave._px;
    const row = Weave.picks * px * 4;
    final out = _blank();
    final random = _Dice(_noise);
    // How round a thread looks, across it.
    const round = [.80, 1.05, 1.0, .74];
    for (var t = 0; t < Weave.threads; t++) {
      // Hand-spun thread is never quite even.
      final slub = .96 + random.nextDouble() * .08;
      for (var p = 0; p < Weave.picks; p++) {
        final bar = bars[p];
        final warpOnTop = (t + p).isEven;
        // The weft floats over the dark bands and passes under the light ones,
        // so the two cross like a check and not like a cage.
        final showsBar = bar != null && (warp[t] == vat || warp[t] == indigo);
        final c = showsBar ? bar : warp[t];
        final lift = showsBar || warpOnTop ? 1.0 : .87;
        final grain = .97 + random.nextDouble() * .06;
        for (var y = 0; y < px; y++) {
          for (var x = 0; x < px; x++) {
            final across = showsBar ? round[x] : round[y];
            final along = showsBar
                ? 1.0
                : (warpOnTop ? const [.95, 1.03, 1.03, .95][x] : 1.0);
            final v = slub * lift * grain * across * along;
            final at = (t * px + y) * row + (p * px + x) * 4;
            out[at] = (c.r * 255 * v).clamp(0, 255).toInt();
            out[at + 1] = (c.g * 255 * v).clamp(0, 255).toInt();
            out[at + 2] = (c.b * 255 * v).clamp(0, 255).toInt();
            out[at + 3] = 255;
          }
        }
      }
    }
    return out;
  }

  /// The same threads, stretched on the loom with air between them.
  ///
  /// [washed] tints them, because white threads would vanish on a pale wall and
  /// dark ones on a dark wall.
  Uint8List paintWarp({required Color washed}) {
    const px = Weave._px;
    const width = Weave.picks * px;
    final out = _blank();
    for (var t = 0; t < Weave.threads; t++) {
      // Every other thread is on the lower shaft, further from the light.
      final alpha = t.isEven ? .62 : .30;
      final c = Color.lerp(warp[t], washed, t.isEven ? .4 : .6)!;
      for (var y = 1; y < 3; y++) {
        for (var x = 0; x < width; x++) {
          final at = ((t * px + y) * width + x) * 4;
          final a = alpha * (y == 1 ? 1 : .55);
          // Images are premultiplied.
          out[at] = (c.r * 255 * a).toInt();
          out[at + 1] = (c.g * 255 * a).toInt();
          out[at + 2] = (c.b * 255 * a).toInt();
          out[at + 3] = (255 * a).toInt();
        }
      }
    }
    return out;
  }
}

/// A fixed sequence of numbers. Dart's own [Random] may change between
/// versions, and two phones must draw the same cloth.
class _Dice {
  _Dice(this._state);
  int _state;

  int _next() {
    _state = (_state + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = _state;
    t = _multiply(t ^ (t >> 15), t | 1);
    t ^= (t + _multiply(t ^ (t >> 7), t | 61)) & 0xFFFFFFFF;
    return (t ^ (t >> 14)) & 0xFFFFFFFF;
  }

  static int _multiply(int a, int b) => (a * b) & 0xFFFFFFFF;

  int nextInt(int n) => _next() % n;
  bool nextBool() => _next() & 1 == 0;
  double nextDouble() => _next() / 0x100000000;
}
