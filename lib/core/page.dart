import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:karlshare_engine/karlshare_engine.dart';

import 'android.dart';

/// The page a phone without KarlShare opens in its browser. It travels inside
/// the app, so that nobody needs the internet for it.
Future<Map<String, PageFile>> loadPage() async {
  const files = {
    'index.html': ('assets/web/index.html', 'text/html; charset=utf-8'),
    'page.css': ('assets/web/page.css', 'text/css; charset=utf-8'),
    'page.js': ('assets/web/page.js', 'text/javascript; charset=utf-8'),
    'cloth.js': ('assets/web/cloth.js', 'text/javascript; charset=utf-8'),
    'icon.png': ('assets/web/icon.png', 'image/png'),
    'onest.ttf': ('assets/fonts/Onest.ttf', 'font/ttf'),
  };
  return {
    for (final MapEntry(:key, value: (asset, type)) in files.entries)
      key: PageFile(type, Uint8List.sublistView(await rootBundle.load(asset))),
  };
}

Future<void> _drawing = Future.value();

/// A small picture of [item] for that page, or null when it cannot be drawn.
/// One at a time: a photo from a good camera takes 50 MB while it is open.
Future<Uint8List?> smallPicture(SourceItem item) {
  final done = Completer<Uint8List?>();
  _drawing = _drawing.then((_) async {
    try {
      done.complete(
        item.location.startsWith('content:')
            ? await Android.instance.small(item.location)
            : await _draw(item.location),
      );
    } on Object {
      done.complete(null); // It is shown by its name.
    }
  });
  return done.future;
}

Future<Uint8List?> _draw(String path) async {
  const side = 280;
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromFilePath(path),
    getTargetSize: (w, h) => w < h
        ? ui.TargetImageSize(width: side < w ? side : w)
        : ui.TargetImageSize(height: side < h ? side : h),
  );
  final image = (await codec.getNextFrame()).image;
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  codec.dispose();
  return png == null ? null : Uint8List.sublistView(png);
}
