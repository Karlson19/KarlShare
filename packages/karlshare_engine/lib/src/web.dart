import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'crypto.dart';
import 'engine.dart';
import 'model.dart';
import 'paths.dart';
import 'sources.dart';
import 'web_transfers.dart';
import 'zip.dart';

/// A small web server on this device, for phones that do not have KarlShare.
///
/// Whoever scans the code gets a page to take what is offered and to send
/// something back. It is plain HTTP: a browser only accepts HTTPS from names
/// with a certificate, and a phone on a local network has neither. What keeps
/// others out is that every address holds a long random word. See
/// docs/PROTOCOL.md, "Devices without KarlShare".
class WebDoor {
  WebDoor._(this._engine, this._server, this._page, this._first) {
    _server
      ..autoCompress = false
      ..serverHeader = null
      ..idleTimeout = const Duration(minutes: 1)
      ..defaultResponseHeaders.clear();
    _server.listen((r) => unawaited(_answer(r)), onError: (Object _) {});
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  static Future<WebDoor> open(Engine engine, OpenDoor c) async {
    HttpServer server;
    try {
      server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        engine.config.webPort,
      );
    } on SocketException {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    return WebDoor._(engine, server, c.page, c.addresses);
  }

  final Engine _engine;
  final HttpServer _server;
  final Map<String, PageFile> _page;
  List<String> _first;
  late final Timer _ticker;

  final String _secret = _word(12);
  String _digits = _sixDigits();
  int _wrong = 0;
  DateTime _shutUntil = DateTime(0);

  final Map<String, Guest> _guests = {};
  bool _ended = false;
  bool _leaving = false;

  // ---- what the app sees ---------------------------------------------------

  DoorView view() => DoorView(
    addresses: [
      for (final a in {..._first, ..._engine.addresses}) '$a:${_server.port}',
    ],
    secret: _secret,
    digits: _digits,
    guests: [
      for (final g in _guests.values)
        if (g.seen case final _?)
          GuestView(
            id: g.id,
            name: g.name,
            os: g.os,
            here: g.here,
            touched: g.touched,
          ),
    ],
    fileCount: _offered.length,
    totalBytes: _offered.fold(0, (n, o) => n + o.entry.size),
    missing: _missing,
    reading: _reading > 0,
    hand: _hand,
  );

  void changed() {
    if (!_ended) _engine.doorChanged(this);
  }

  // ---- what is on offer ----------------------------------------------------

  List<Offered> _offered = const [];
  int _missing = 0;
  int _reading = 0;
  int _offers = 0;
  int _numbers = 0;
  int _revision = 0;

  Future<void> offer(OpenDoor c) async {
    _leaving = false;
    _first = c.addresses;
    final turn = ++_offers;
    _reading++;
    changed();
    final read = await Sources.read(c.items);
    final own = c.app == null ? null : await Sources.read([c.app!]);
    _reading--;
    if (_ended || turn != _offers) return;
    _isGift = c.isGift;
    if (own != null && own.missing.isEmpty) {
      final entry = own.entries.single;
      if (_app?.entry != entry) {
        _app = Offered(_numbers++, entry, own.items.single);
      }
    } else {
      _app = null;
    }
    final before = {for (final o in _offered) (o.item.location, o.entry): o};
    _missing = read.missing.length;
    _offered = [
      for (var i = 0; i < read.entries.length; i++)
        if (!read.missing.containsKey(i))
          before[(read.items[i].location, read.entries[i])] ??
              Offered(_numbers++, read.entries[i], read.items[i]),
    ];
    _revision++;
    changed();
  }

  Offered? _app;
  bool _isGift = false;

  Offered? _numbered(String n) {
    final number = int.tryParse(n);
    if (_app case final app? when app.number == number) return app;
    for (final o in _offered) {
      if (o.number == number) return o;
    }
    return null;
  }

  // ---- from hand to hand ---------------------------------------------------

  /// Which time it was taken into the hand, or 0 when nothing is in it.
  int _hand = 0;
  int _hands = 0;

  void hold(bool held) {
    if (held == (_hand > 0)) return;
    _hand = held ? ++_hands : 0;
    for (final g in _guests.values) {
      g.tell('$_hand');
    }
    changed();
  }

  /// The page hears of it at once through this, and not when it asks next: the
  /// hand is on its way.
  Future<void> _live(HttpRequest r, Guest g) async {
    r.response
      ..bufferOutput = false
      ..headers.set(HttpHeaders.contentTypeHeader, 'text/event-stream');
    await r.response.addStream(g.listen('$_hand'));
  }

  // ---- coming and going ----------------------------------------------------

  void _tick() {
    final now = DateTime.now();
    var news = false;
    for (final g in _guests.values.toList()) {
      final silent = now.difference(g.seen ?? g.since);
      if (g.seen == null) {
        // A link that was opened, but not by a page that then spoke to us.
        if (silent > const Duration(minutes: 2)) _guests.remove(g.key);
        continue;
      }
      g.check(silent);
      final here = silent < const Duration(seconds: 12) || g.isTaking;
      if (here != g.here) {
        g.here = here;
        news = true;
      }
    }
    if (news) changed();
    if (_leaving && !_guests.values.any((g) => g.isBusy)) unawaited(close());
  }

  /// The person here has left the screen. What is moving may finish.
  void closeWhenIdle() {
    _leaving = true;
    _tick();
  }

  Future<void> close() async {
    if (_ended) return;
    _ended = true;
    _ticker.cancel();
    for (final g in _guests.values) {
      g.end();
    }
    _engine.doorClosed(this);
    // Long enough for every open page to hear that it is over.
    _goodbye = Timer(const Duration(seconds: 4), () => unawaited(shut()));
  }

  Timer? _goodbye;

  /// Lets go of the port.
  Future<void> shut() async {
    _goodbye?.cancel();
    await _server.close(force: true);
  }

  /// The engine is stopping, and nobody will wait for a timer.
  Future<void> stop() async {
    await close();
    await shut();
  }

  Guest _welcome(HttpRequest r) {
    // Made anew for every visit, so there is nothing to keep in a cookie.
    if (_guests.length >= 60) {
      final idle = _guests.values
          .where((g) => !g.here && !g.isBusy)
          .firstOrNull;
      if (idle == null) throw const _Refused(HttpStatus.serviceUnavailable);
      _guests.remove(idle.key);
    }
    final g = Guest(
      _engine,
      key: _word(22),
      id: toHex(randomBytes(32)),
      agent: r.headers.value(HttpHeaders.userAgentHeader) ?? '',
    );
    _guests[g.key] = g;
    return g;
  }

  /// "iPhone 2", when there is an "iPhone" already.
  void _name(Guest g, {required bool touch}) {
    final (name, os) = browserName(g.agent, touch: touch);
    final taken = {
      for (final other in _guests.values)
        if (other != g) other.name,
    };
    var n = 1;
    var full = name;
    while (taken.contains(full)) {
      full = '$name ${++n}';
    }
    g
      ..name = full
      ..os = os;
  }

  // ---- answering -----------------------------------------------------------

  Future<void> _answer(HttpRequest r) async {
    final out = r.response;
    try {
      out.headers
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('Cross-Origin-Resource-Policy', 'same-origin')
        ..set(HttpHeaders.cacheControlHeader, 'no-store');
      // Always reached by number. A name here means that some website has made
      // its own name point at us.
      if (InternetAddress.tryParse(r.headers.host ?? '') == null) {
        throw const _Refused(HttpStatus.forbidden);
      }
      await _route(r, r.uri.pathSegments);
    } on _Refused catch (e) {
      out.statusCode = e.status;
    } on Object catch (_) {
      // Too late to say so when the answer is on its way: the length will not
      // be right, and the browser sees that the file is not whole.
      try {
        out.statusCode = HttpStatus.badRequest;
      } on StateError {
        // It was on its way.
      }
    }
    try {
      await out.close();
    } on Object {
      // The browser left, or got less than it was told.
    }
  }

  Future<void> _route(HttpRequest r, List<String> path) async {
    switch (path) {
      case [] || ['']:
        return _servePage(r);
      case ['a', final name]:
        final f = _page[name];
        if (f == null) throw const _Refused(HttpStatus.notFound);
        // The same address with other content would be another version of us.
        r.response.headers.set(
          HttpHeaders.cacheControlHeader,
          'private, max-age=600',
        );
        return _bytes(r, f.type, f.bytes);
      case ['digits']:
        return _tryDigits(r);
      case ['g', final key, ...final rest]:
        final g = _ended ? null : _guests[key];
        if (g != null) return _forGuest(r, g, rest);
        if (rest case ['']) return _servePage(r, HttpStatus.gone);
        throw const _Refused(HttpStatus.gone);
      case [final word] when word == _secret && !_ended:
        _expect(r, 'GET');
        final g = _welcome(r);
        r.response
          ..statusCode = HttpStatus.seeOther
          ..headers.set(HttpHeaders.locationHeader, '/g/${g.key}/');
      case [_]:
        return _servePage(r, HttpStatus.gone);
      default:
        throw const _Refused(HttpStatus.notFound);
    }
  }

  Future<void> _forGuest(HttpRequest r, Guest g, List<String> path) async {
    switch (path) {
      case ['']:
        return _servePage(r);
      case ['now']:
        _expect(r, 'GET');
        return _now(r, g);
      case ['live']:
        _expect(r, 'GET');
        return _live(r, g);
      case ['touched']:
        _expect(r, 'POST');
        if (_hand == 0) throw const _Refused(HttpStatus.conflict);
        g.touched = _hand;
        return changed();
      case ['bye']:
        _expect(r, 'POST');
        g.leave();
        return changed();
      case ['file', final n, _]:
        final o = _numbered(n);
        if (o == null) throw const _Refused(HttpStatus.gone);
        return g.give(r, o, inline: false);
      case ['show', final n]:
        final o = _numbered(n);
        if (o == null || !isPicture(o.name)) {
          throw const _Refused(HttpStatus.gone);
        }
        return g.give(r, o, inline: true);
      case ['small', final n]:
        final bytes = await _numbered(n)?.small(_engine);
        if (bytes == null) throw const _Refused(HttpStatus.notFound);
        r.response.headers.set(
          HttpHeaders.cacheControlHeader,
          'private, max-age=600',
        );
        return _bytes(r, bytes[0] == 0x89 ? 'image/png' : 'image/jpeg', bytes);
      case ['all', _]:
        return _giveAll(r, g);
      case ['send']:
        _expect(r, 'POST');
        return _startSending(r, g);
      case ['send', final id, final n]:
        final t = g.sending[id];
        if (t == null) throw const _Refused(HttpStatus.gone);
        return _json(r, await t.receive(r, int.tryParse(n) ?? -1));
      case ['stop', final id]:
        _expect(r, 'POST');
        g.sending[id]?.cancelled(null);
        return;
      case ['again', final id]:
        _expect(r, 'POST');
        g.sending[id]?.retry();
        return;
      default:
        throw const _Refused(HttpStatus.notFound);
    }
  }

  void _expect(HttpRequest r, String method) {
    if (r.method != method) throw const _Refused(HttpStatus.methodNotAllowed);
  }

  Future<void> _servePage(HttpRequest r, [int status = HttpStatus.ok]) async {
    final page = _page['index.html'];
    if (page == null) throw const _Refused(HttpStatus.notFound);
    r.response
      ..statusCode = status
      ..headers.set(
        'Content-Security-Policy',
        "default-src 'none'; script-src 'self'; style-src 'self'; "
            "img-src 'self' blob:; font-src 'self'; connect-src 'self'; "
            "base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
      );
    return _bytes(r, page.type, page.bytes);
  }

  Future<void> _bytes(HttpRequest r, String type, List<int> bytes) async {
    r.response
      ..headers.set(HttpHeaders.contentTypeHeader, type)
      ..contentLength = bytes.length;
    if (r.method == 'HEAD') return;
    r.response.add(bytes);
  }

  Future<void> _json(HttpRequest r, Map<String, Object?> j) async {
    final status = j.remove('status');
    if (status is int) r.response.statusCode = status;
    return _bytes(r, 'application/json', utf8.encode(jsonEncode(j)));
  }

  // ---- typing the address instead of scanning ------------------------------

  Future<void> _tryDigits(HttpRequest r) async {
    _expect(r, 'POST');
    final said = await _text(r, 64);
    if (_ended) throw const _Refused(HttpStatus.gone);
    final now = DateTime.now();
    if (now.isBefore(_shutUntil)) {
      final wait = _shutUntil.difference(now).inSeconds + 1;
      return _json(r, {'status': HttpStatus.tooManyRequests, 'wait': wait});
    }
    if (said.replaceAll(RegExp(r'\s'), '') == _digits) {
      _wrong = 0;
      return _json(r, {'go': '/g/${_welcome(r).key}/'});
    }
    if (++_wrong >= 8) {
      // Someone is guessing. New digits make what they learned worthless.
      _wrong = 0;
      _digits = _sixDigits();
      _shutUntil = now.add(const Duration(seconds: 30));
      changed();
    }
    return _json(r, {'status': HttpStatus.forbidden});
  }

  /// A short body as text.
  static Future<String> _text(HttpRequest r, int most) async {
    final b = BytesBuilder(copy: false);
    await for (final part in r) {
      b.add(part);
      if (b.length > most) {
        throw const _Refused(HttpStatus.requestEntityTooLarge);
      }
    }
    return utf8.decode(b.takeBytes());
  }

  // ---- how things stand ----------------------------------------------------

  Future<void> _now(HttpRequest r, Guest g) async {
    final q = r.uri.queryParameters;
    final isNew = g.seen == null;
    final wasHere = g.here;
    if (isNew) _name(g, touch: q['touch'] == '1');
    g
      ..heard()
      ..here = true;
    if (isNew || !wasHere) changed();
    final taking = g.taking;
    return _json(r, {
      'from': _engine.deviceName,
      'os': _engine.config.os,
      'id': _engine.id,
      'me': g.id,
      'rev': _revision,
      if (q['rev'] != '$_revision')
        'files': [
          for (final o in _offered)
            [o.number, o.name, o.entry.size, isPicture(o.name) ? 1 : 0],
        ],
      if (_reading > 0) 'reading': true,
      if (_app case final app?) 'app': [app.number, app.name, app.entry.size],
      if (_isGift) 'gift': true,
      'hand': _hand,
      if (taking != null) ...taking.toJson(have: q['have']),
      'sends': {
        for (final t in g.sending.values)
          t.id: {
            'state': t.state.name,
            if (t.problem != null) 'why': t.problem!.name,
          },
      },
    });
  }

  // ---- all of it in one file -----------------------------------------------

  Future<void> _giveAll(HttpRequest r, Guest g) async {
    // `n=3,5` leaves out what they have already.
    final only = r.uri.queryParameters['n']?.split(',').toSet();
    final all = [
      for (final o in _offered)
        if (only == null || only.contains('${o.number}')) o,
    ];
    if (all.isEmpty) throw const _Refused(HttpStatus.gone);
    final used = <String>{};
    final layout = ZipLayout([
      for (final o in all)
        (
          () {
            final name = freeName(
              safePath(o.entry.path),
              (n) => used.contains(n.toLowerCase()),
            );
            used.add(name.toLowerCase());
            return name;
          }(),
          o.entry.size,
          DateTime.fromMillisecondsSinceEpoch(o.entry.modified),
        ),
    ]);
    r.response
      ..headers.set(HttpHeaders.contentTypeHeader, 'application/zip')
      ..headers.set(HttpHeaders.acceptRangesHeader, 'none')
      ..headers.set(
        'Content-Disposition',
        disposition('From ${_engine.deviceName}.zip', inline: false),
      )
      ..contentLength = layout.length;
    if (r.method == 'HEAD') return;
    _expect(r, 'GET');
    await g.giveZip(r, all, layout);
  }

  // ---- being sent something ------------------------------------------------

  Future<void> _startSending(HttpRequest r, Guest g) async {
    final j = jsonDecode(await _text(r, 8 << 20));
    final files = <FileEntry>[];
    if (j case {'files': final List<Object?> list} when list.length <= 20000) {
      for (final f in list) {
        final e = FileEntry.fromJson(f);
        if (e == null || e.path.length > 4000) throw const FormatException();
        files.add(e);
      }
    }
    if (files.isEmpty || g.sending.values.where((t) => t.isOpen).length >= 4) {
      throw const _Refused(HttpStatus.badRequest);
    }
    final t = WebIncoming(_engine, newTransferId(), g);
    final (problem, _) = await t.begin(files) ?? (null, null);
    if (problem != null) {
      return _json(r, {
        'status': HttpStatus.insufficientStorage,
        'why': problem.name,
      });
    }
    g.sending[t.id] = t;
    return _json(r, {'id': t.id});
  }
}

class _Refused implements Exception {
  const _Refused(this.status);
  final int status;
}

/// One browser that was let in.
class Guest {
  Guest(
    this._engine, {
    required this.key,
    required this.id,
    required this.agent,
  });

  final Engine _engine;

  /// The part of its address that only this browser knows.
  final String key;

  /// Looks like the id of any device, so it gets a cloth of its own.
  final String id;
  final String agent;
  final DateTime since = DateTime.now();

  String name = '';
  String os = '';
  DateTime? seen;
  bool here = false;

  WebOutgoing? _taking;
  final Map<String, WebIncoming> sending = {};

  /// Null once the app has forgotten it: then the next one is new.
  WebOutgoing? get taking =>
      _taking != null && _engine.holds(_taking!) ? _taking : null;

  bool get isTaking => taking?.isMoving ?? false;
  bool get isBusy => isTaking || sending.values.any((t) => t.state.isLive);

  void heard() {
    seen = DateTime.now();
    _left = false;
    for (final t in sending.values) {
      t.back();
    }
  }

  void check(Duration silent) {
    for (final t in sending.values) {
      if (silent > const Duration(seconds: 8)) t.away();
      // The page has to stay open to send, so it is not coming back.
      if (silent > (_left ? const Duration(seconds: 10) : patience)) {
        t.cancelled(Problem.connectionLost);
      }
    }
  }

  static Duration patience = const Duration(minutes: 3);

  /// The last time something was put down on it.
  int touched = 0;

  StreamController<List<int>>? _ears;

  /// Everything it is told from now on, starting with [first]. A page has one
  /// of these; when it opens another, the one before is dead.
  Stream<List<int>> listen(String first) {
    unawaited(_ears?.close());
    Timer? pulse;
    late final StreamController<List<int>> ears;
    ears = _ears = StreamController(
      onListen: () {
        tell(first);
        // Finds out about a connection that is dead without knowing it.
        pulse = Timer.periodic(
          const Duration(seconds: 10),
          (_) => ears.add(utf8.encode(':\n\n')),
        );
      },
      onCancel: () {
        pulse?.cancel();
        if (_ears == ears) _ears = null;
      },
    );
    return ears.stream;
  }

  void tell(String what) => _ears?.add(utf8.encode('data: $what\n\n'));

  bool _left = false;

  /// The page was closed, or something else was opened in its place. A download
  /// goes on without it. Sending does not, but it may be back in a moment.
  void leave() {
    here = false;
    _left = true;
  }

  void end() {
    unawaited(_ears?.close());
    for (final t in sending.values) {
      t.cancelled(Problem.connectionLost);
    }
    taking?.stop();
  }

  WebOutgoing _take() {
    if (taking case final t?) return t;
    final t = _taking = WebOutgoing(_engine, newTransferId(), this);
    _engine.take(t);
    return t;
  }

  Future<void> give(HttpRequest r, Offered o, {required bool inline}) async {
    final size = o.entry.size;
    final tag = '"$size-${o.entry.modified}-${o.number}"';
    final out = r.response;
    out.headers
      ..set(HttpHeaders.contentTypeHeader, typeOf(o.name))
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.etagHeader, tag)
      ..set('Content-Disposition', disposition(o.name, inline: inline));
    var from = 0, to = size;
    final wanted = r.headers.value(HttpHeaders.rangeHeader);
    final onlyIf = r.headers.value(HttpHeaders.ifRangeHeader);
    if (wanted != null && (onlyIf == null || onlyIf == tag)) {
      final range = parseRange(wanted, size);
      if (range == null) {
        out
          ..statusCode = HttpStatus.requestedRangeNotSatisfiable
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes */$size');
        return;
      }
      (from, to) = range;
      out
        ..statusCode = HttpStatus.partialContent
        ..headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $from-${to - 1}/$size',
        );
    }
    out.contentLength = to - from;
    if (r.method == 'HEAD') return;
    if (r.method != 'GET') {
      throw const _Refused(HttpStatus.methodNotAllowed);
    }
    final reader = await SourceReader.open(o.item, _engine.openUri);
    if (reader == null) {
      // Nothing has been sent yet, so the browser can still be told.
      out.contentLength = -1;
      throw const _Refused(HttpStatus.gone);
    }
    try {
      final t = _take();
      await t.moving([o], () => out.addStream(t.read(o, reader, from, to)));
    } finally {
      await reader.close();
    }
  }

  Future<void> giveZip(
    HttpRequest r,
    List<Offered> all,
    ZipLayout layout,
  ) async {
    final t = _take();
    Stream<List<int>> pieces() async* {
      for (final (i, part) in layout.parts.indexed) {
        yield part.head();
        final reader = await SourceReader.open(all[i].item, _engine.openUri);
        if (reader == null) throw const FileSystemException('gone');
        try {
          await for (final bytes in t.read(all[i], reader, 0, part.size)) {
            part.sum.add(bytes);
            yield bytes;
          }
        } finally {
          await reader.close();
        }
        yield part.tail();
      }
      yield layout.end();
    }

    await t.moving(all, () => r.response.addStream(pieces()));
  }
}

/// `bytes=0-499`, `bytes=500-` or `bytes=-500` as (from, to). Null when it
/// asks for something that is not there. Several ranges at once is something
/// no browser asks for when it saves a file.
(int, int)? parseRange(String header, int size) {
  final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(header.trim());
  if (m == null) return null;
  final a = int.tryParse(m[1]!), b = int.tryParse(m[2]!);
  if (a == null && b == null) return null;
  final from = a ?? max(0, size - b!);
  final to = a == null || b == null ? size : min(b + 1, size);
  return from >= to ? null : (from, to);
}

/// A name that is safe in a header, and the real one next to it.
String disposition(String path, {required bool inline}) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  final plain = name.replaceAll(RegExp(r'[^ -~]|["\\%]'), '_');
  // Everything RFC 5987 does not let through unwritten.
  final full = utf8
      .encode(name)
      .map(
        (b) =>
            RegExp(r'[A-Za-z0-9.!#$&+^_`|~-]').hasMatch(String.fromCharCode(b))
            ? String.fromCharCode(b)
            : '%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}',
      )
      .join();
  return '${inline ? 'inline' : 'attachment'}; '
      'filename="$plain"; filename*=UTF-8\'\'$full';
}

const _types = {
  'apk': 'application/vnd.android.package-archive',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'avif': 'image/avif',
  'mp4': 'video/mp4',
  'm4v': 'video/x-m4v',
  'mov': 'video/quicktime',
  '3gp': 'video/3gpp',
  'webm': 'video/webm',
  'mkv': 'video/x-matroska',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'wav': 'audio/wav',
  'ogg': 'audio/ogg',
  'opus': 'audio/ogg',
  'flac': 'audio/flac',
  'pdf': 'application/pdf',
  'zip': 'application/zip',
  'txt': 'text/plain; charset=utf-8',
  'csv': 'text/csv; charset=utf-8',
  'vcf': 'text/vcard',
  'epub': 'application/epub+zip',
  'doc': 'application/msword',
  'docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
};

String _end(String name) => name.split('.').last.toLowerCase();

/// Pages and scripts are left out on purpose: opened from here, they could do
/// whatever our own page can.
String typeOf(String name) => _types[_end(name)] ?? 'application/octet-stream';

bool isPicture(String name) => typeOf(name).startsWith('image/');

/// What a browser says it is, as (name, system). An iPad says it is a Mac, but
/// a Mac has no [touch] screen.
(String, String) browserName(String agent, {required bool touch}) {
  bool has(String word) => agent.contains(word);
  if (has('iPhone') || has('iPod')) return ('iPhone', 'ios');
  if (has('iPad') || (has('Macintosh') && touch)) return ('iPad', 'ios');
  if (has('Macintosh')) return ('Mac', 'macos');
  if (has('Android')) return ('Android phone', 'android');
  if (has('Windows')) return ('Windows computer', 'windows');
  if (has('CrOS')) return ('Chromebook', 'linux');
  if (has('Linux')) return ('Linux computer', 'linux');
  return ('Browser', '');
}

final _random = Random.secure();

String _word(int length) {
  const letters = 'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  return [
    for (var i = 0; i < length; i++) letters[_random.nextInt(letters.length)],
  ].join();
}

String _sixDigits() => _random.nextInt(1000000).toString().padLeft(6, '0');
