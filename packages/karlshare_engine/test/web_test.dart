import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:karlshare_engine/src/model.dart';
import 'package:karlshare_engine/src/web.dart';
import 'package:karlshare_engine/src/web_transfers.dart';
import 'package:karlshare_engine/src/zip.dart';
import 'package:test/test.dart';

import 'support.dart';

/// A browser, as far as the server can tell.
class Browser {
  Browser(this.door, {this.agent = _iPhone});

  static const _iPhone =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 '
      'Safari/604.1';

  final DoorView door;
  final String agent;
  late final HttpClient client = HttpClient()..userAgent = agent;
  String base = '';

  Uri at(String path) => Uri.parse(
    'http://127.0.0.1:${door.addresses.first.split(':').last}$path',
  );

  Future<Answer> ask(
    String method,
    String path, {
    List<int>? body,
    Map<String, String> headers = const {},
  }) async {
    final r = await client.openUrl(method, at(path));
    r.followRedirects = false;
    headers.forEach(r.headers.set);
    if (body != null) {
      r
        ..contentLength = body.length
        ..add(body);
    }
    final a = await r.close();
    final bytes = await a.fold(BytesBuilder(), (b, p) => b..add(p));
    return Answer(a, bytes.takeBytes());
  }

  /// Scans the code and lets the page say hello.
  Future<Map<String, Object?>> enter() async {
    final a = await ask('GET', '/${door.secret}');
    expect(a.status, 303);
    base = a.header('location')!;
    expect((await ask('GET', base)).text, 'the page');
    return now();
  }

  Future<Map<String, Object?>> now([String query = '']) async =>
      (await ask('GET', '${base}now$query')).json;

  Future<String> begin(List<(String, int)> files) async {
    final a = await ask(
      'POST',
      '${base}send',
      body: utf8.encode(
        jsonEncode({
          'files': [
            for (final (n, s) in files) [n, s, 1700000000000],
          ],
        }),
      ),
    );
    expect(a.status, 200);
    return a.json['id']! as String;
  }

  Future<Answer> send(String id, int file, List<int> bytes, [int at = 0]) =>
      ask('POST', '${base}send/$id/$file?at=$at', body: bytes);
}

class Answer {
  Answer(this._r, this.bytes);
  final HttpClientResponse _r;
  final Uint8List bytes;
  int get status => _r.statusCode;
  String? header(String name) => _r.headers.value(name);
  String get text => utf8.decode(bytes);
  Map<String, Object?> get json => jsonDecode(text) as Map<String, Object?>;
}

Uint8List noise(int length, [int seed = 1]) {
  final r = Random(seed);
  return Uint8List.fromList([for (var i = 0; i < length; i++) r.nextInt(256)]);
}

final page = {
  'index.html': PageFile('text/html', utf8.encode('the page')),
  'page.js': PageFile('text/javascript', utf8.encode('run()')),
};

void main() {
  useTempFolder();

  Future<(Device, Browser)> open(
    List<File> files, {
    String? agent,
    String? name,
  }) async {
    final d = await Device.start('Ama');
    d.engine.handle(
      OpenDoor(
        page: page,
        items: [
          for (final f in files)
            SourceItem(location: f.path, name: name ?? f.uri.pathSegments.last),
        ],
      ),
    );
    await d.until(() => d.door != null && !d.door!.reading);
    return (d, Browser(d.door!, agent: agent ?? Browser._iPhone));
  }

  File file(String name, List<int> bytes) =>
      File('${temp.path}/$name')..writeAsBytesSync(bytes);

  List<String> left(Device d) => [
    for (final e in d.inbox.listSync(recursive: true)) e.path,
  ];

  group('taking', () {
    test('a file arrives whole, and the app sees who took it', () async {
      final bytes = noise(3 * blockSize + 77);
      // Windows has no files with quotes, but the name can come from elsewhere.
      final (d, b) = await open([file('a', bytes)], name: 'Ama ✓ "1".bin');
      expect(d.door!.link, startsWith('http://'));
      final hello = await b.enter();
      expect(hello['from'], 'Ama');
      expect(hello['files'], [
        [0, 'Ama ✓ "1".bin', bytes.length, 0],
      ]);
      // Told once: the list can be long.
      expect((await b.now('?rev=${hello['rev']}')).containsKey('files'), false);
      expect(d.door!.guests.single.name, 'iPhone');
      expect(d.door!.guests.single.os, 'ios');

      final a = await b.ask('GET', '${b.base}file/0/whatever');
      expect(a.status, 200);
      expect(a.bytes, bytes);
      expect(
        a.header('content-disposition'),
        'attachment; filename="Ama _ _1_.bin"; '
        "filename*=UTF-8''Ama%20%E2%9C%93%20%221%22.bin",
      );
      expect(a.header('content-type'), 'application/octet-stream');
      await d.until(
        () => d.transfers.values.single.state == TransferState.completed,
      );
      final v = d.transfers.values.single;
      expect(v.outgoing, true);
      expect(v.viaBrowser, true);
      expect(v.peerName, 'iPhone');
      expect((v.doneFiles, v.doneBytes, v.fileCount), (1, bytes.length, 1));
      expect((await b.now('?have=0'))['have'], [0]);
    });

    test('a second file later belongs to the same transfer', () async {
      final (d, b) = await open([
        file('a.jpg', noise(10)),
        file('b.jpg', noise(blockSize + 1)),
        file('c.txt', const []),
      ]);
      await b.enter();
      await b.ask('GET', '${b.base}file/0/a.jpg');
      await d.until(
        () => d.transfers.values.single.state == TransferState.completed,
      );
      await b.ask('GET', '${b.base}file/1/b.jpg');
      await b.ask('GET', '${b.base}file/2/c.txt');
      await d.until(() {
        final v = d.transfers.values.single;
        return v.state == TransferState.completed && v.doneFiles == 3;
      });
      expect(d.transfers.values.single.totalBytes, blockSize + 11);
      expect(d.files.values.single.values.map((f) => f.status).toSet(), {
        FileStatus.done,
      });
    });

    test('a part can be asked for, and a changed file starts again', () async {
      final bytes = noise(2 * blockSize);
      final (_, b) = await open([file('a.bin', bytes)]);
      await b.enter();
      Future<Answer> part(String range, [String? tag]) => b.ask(
        'GET',
        '${b.base}file/0/a.bin',
        headers: {'range': range, 'if-range': ?tag},
      );
      final first = await part('bytes=0-99');
      expect(first.status, 206);
      expect(first.bytes, bytes.sublist(0, 100));
      expect(first.header('content-range'), 'bytes 0-99/${bytes.length}');
      final tag = first.header('etag')!;
      final rest = await part('bytes=100-', tag);
      expect(rest.status, 206);
      expect(rest.bytes, bytes.sublist(100));
      expect((await part('bytes=-5')).bytes, bytes.sublist(bytes.length - 5));
      expect((await part('bytes=100-', '"other"')).status, 200);
      expect((await part('bytes=${bytes.length}-')).status, 416);
    });

    test('a browser that hangs up leaves no loose ends', () async {
      final (d, b) = await open([file('a.bin', noise(40 * blockSize))]);
      WebOutgoing.patience = const Duration(seconds: 1);
      addTearDown(() => WebOutgoing.patience = const Duration(seconds: 8));
      await b.enter();
      final r = await b.client.openUrl('GET', b.at('${b.base}file/0/a'));
      final a = await r.close();
      await a.first;
      b.client.close(force: true);
      await d.until(
        () => d.transfers.values.single.state == TransferState.cancelled,
      );
      expect(d.transfers.values.single.problem, Problem.connectionLost);
      // The same page may ask again.
      final again = Browser(b.door)..base = b.base;
      expect(
        (await again.ask('GET', '${b.base}file/0/a')).bytes.length,
        40 * blockSize,
      );
      await d.until(
        () => d.transfers.values.single.state == TransferState.completed,
      );
    });

    test('pausing here makes the browser wait', () async {
      final (d, b) = await open([file('a.bin', noise(60 * blockSize))]);
      await b.enter();
      final r = await b.client.openUrl('GET', b.at('${b.base}file/0/a'));
      final a = await r.close();
      var got = 0;
      final all = Completer<void>();
      // Reads nothing until the pause is there: a fast computer would have it
      // all by then.
      final reading = a.listen(
        (c) => got += c.length,
        onDone: all.complete,
        onError: all.completeError,
      )..pause();
      await d.until(() => (d.transfers.values.firstOrNull?.doneBytes ?? 0) > 0);
      final id = d.transfers.keys.single;
      d.engine.handle(Pause(id));
      await d.until(() => d.transfers[id]!.state == TransferState.paused);
      reading.resume();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final held = d.transfers[id]!.doneBytes;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(d.transfers[id]!.doneBytes, held);
      expect(held, lessThan(60 * blockSize));
      expect((await b.now())['taking'], 'paused');
      d.engine.handle(Resume(id));
      await all.future;
      expect(got, 60 * blockSize);
    });

    test('all of it, as a zip that others can open', () async {
      final folder = Directory('${temp.path}/Trip/deep')
        ..createSync(recursive: true);
      final photo = noise(blockSize + 5);
      File('${folder.path}/é.jpg').writeAsBytesSync(photo);
      File('${temp.path}/Trip/note.txt').writeAsStringSync('hi');
      File('${temp.path}/Trip/empty').createSync();
      final d = await Device.start('Ama');
      d.engine.handle(
        OpenDoor(
          page: page,
          items: [
            SourceItem(location: '${temp.path}/Trip', name: 'Trip'),
            // The same name twice.
            SourceItem(
              location: '${temp.path}/Trip/note.txt',
              name: 'Trip/note.txt',
            ),
          ],
        ),
      );
      await d.until(() => d.door != null && !d.door!.reading);
      final b = Browser(d.door!);
      await b.enter();
      final a = await b.ask('GET', '${b.base}all/x.zip');
      expect(a.bytes.length, int.parse(a.header('content-length')!));
      expect(
        a.header('content-disposition'),
        contains('filename="From Ama.zip"'),
      );
      final zip = file('all.zip', a.bytes);
      final out = await Process.run(
        'python3',
        [
          '-c',
          'import sys,zipfile\n'
              'z=zipfile.ZipFile(sys.argv[1]);assert z.testzip() is None\n'
              'print("\\n".join(sorted(f"{i.filename} {i.file_size}" '
              'for i in z.infolist())))',
          zip.path,
        ],
        environment: {'PYTHONIOENCODING': 'utf8'},
        stdoutEncoding: utf8,
      );
      expect(out.stderr, '');
      expect(LineSplitter.split(out.stdout as String), [
        'Trip/deep/é.jpg ${photo.length}',
        'Trip/empty 0',
        'Trip/note (1).txt 2',
        'Trip/note.txt 2',
      ]);
      await d.until(
        () => d.transfers.values.single.state == TransferState.completed,
      );
      expect(d.transfers.values.single.doneFiles, 4);
    });

    test('the zip leaves out what they have already', () async {
      final (d, b) = await open([
        file('a.txt', noise(9)),
        file('b.txt', noise(8)),
        file('c.txt', noise(7)),
      ]);
      final files = (await b.enter())['files']! as List;
      final [_, second, third] = [for (final f in files) (f as List)[0]];
      final a = await b.ask('GET', '${b.base}all/x.zip?n=$second,$third,99');
      final names = latin1.decode(a.bytes);
      expect(names, isNot(contains('a.txt')));
      expect(names, allOf(contains('b.txt'), contains('c.txt')));
      await d.until(
        () => d.transfers.values.single.state == TransferState.completed,
      );
      expect(d.transfers.values.single.doneFiles, 2);
      for (final none in ['', '99', 'x']) {
        final a = await b.ask('GET', '${b.base}all/x.zip?n=$none');
        expect(a.status, 410, reason: none);
      }
    });

    test('files can be added while the page is open', () async {
      final one = file('1.txt', [1]), two = file('2.txt', [2]);
      final (d, b) = await open([one]);
      final first = await b.enter();
      d.engine.handle(
        OpenDoor(
          items: [
            for (final f in [two, one])
              SourceItem(location: f.path, name: f.uri.pathSegments.last),
          ],
        ),
      );
      await d.until(() => d.door!.fileCount == 2);
      // The first keeps its number, so a download of it is not disturbed.
      expect((await b.now('?rev=${first['rev']}'))['files'], [
        [1, '2.txt', 1, 0],
        [0, '1.txt', 1, 0],
      ]);
      expect(d.door!.secret, b.door.secret);
    });
  });

  group('from hand to hand', () {
    final app = noise(2 * blockSize + 5, 9);

    Future<(Device, Browser)> give() async {
      final f = file('installed.apk', app);
      final d = await Device.start('Ama');
      d.engine.handle(
        OpenDoor(
          page: page,
          app: SourceItem(location: f.path, name: 'KarlShare.apk'),
          isGift: true,
        ),
      );
      await d.until(() => d.door != null && !d.door!.reading);
      return (d, Browser(d.door!));
    }

    test('it is offered by its name, apart from the files', () async {
      final (d, b) = await give();
      final hello = await b.enter();
      expect(hello['files'], isEmpty);
      expect(hello['gift'], true);
      expect(hello['hand'], 0);
      final [number, name, size] = hello['app']! as List;
      expect((name, size), ('KarlShare.apk', app.length));
      expect(d.door!.fileCount, 0);

      final a = await b.ask('GET', '${b.base}file/$number/$name');
      expect(a.bytes, app);
      // Android only offers to install what is called this.
      expect(
        a.header('content-type'),
        'application/vnd.android.package-archive',
      );
      expect(a.header('content-disposition'), contains('KarlShare.apk'));
    });

    test('a page hears at once what is in the hand', () async {
      final (d, b) = await give();
      await b.enter();
      final heard = <String>[];
      final r = await b.client.getUrl(b.at('${b.base}live'));
      final a = await r.close();
      expect(a.headers.contentType?.mimeType, 'text/event-stream');
      final ears = a.transform(utf8.decoder).listen(heard.add);
      Future<void> hears(String last) async {
        final since = Stopwatch()..start();
        while (!heard.join().endsWith(last)) {
          expect(since.elapsed, lessThan(const Duration(seconds: 2)));
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
      }

      await hears('data: 0\n\n');
      d.engine.handle(const HoldInHand(true));
      await hears('data: 1\n\n');
      expect(d.door!.hand, 1);
      d.engine.handle(const HoldInHand(true));
      d.engine.handle(const HoldInHand(false));
      await hears('data: 0\n\n');
      d.engine.handle(const HoldInHand(true));
      await hears('data: 2\n\n');
      expect((await b.now())['hand'], 2);
      await ears.cancel();
      // One that has left is no trouble for the next time.
      d.engine.handle(const HoldInHand(false));
      expect((await b.now())['hand'], 0);
    });

    test('it is put down where the screen is touched, and only then', () async {
      final (d, b) = await give();
      await b.enter();
      final other = Browser(d.door!);
      await other.enter();
      expect((await b.ask('POST', '${b.base}touched')).status, 409);
      d.engine.handle(const HoldInHand(true));
      expect((await b.ask('GET', '${b.base}touched')).status, 405);
      expect((await b.ask('POST', '${b.base}touched')).status, 200);
      expect([for (final g in d.door!.guests) g.touched], [1, 0]);
      // It stays known who has it.
      d.engine.handle(const HoldInHand(false));
      expect([for (final g in d.door!.guests) g.touched], [1, 0]);
      d.engine.handle(const HoldInHand(true));
      expect((await other.ask('POST', '${other.base}touched')).status, 200);
      expect([for (final g in d.door!.guests) g.touched], [1, 2]);
    });

    test('an open ear does not keep a closed page alive', () async {
      final (d, b) = await give();
      await b.enter();
      final r = await b.client.getUrl(b.at('${b.base}live'));
      final a = await r.close();
      final over = a.drain<void>();
      d.engine.handle(const CloseDoor());
      await over.timeout(const Duration(seconds: 5));
      expect((await b.ask('GET', '${b.base}now')).status, 410);
    });
  });

  group('sending', () {
    test('files are saved with their name and date', () async {
      final (d, b) = await open([]);
      await b.enter();
      final photo = noise(2 * blockSize + 9);
      final id = await b.begin([('IMG_1.HEIC', photo.length), ('none', 0)]);
      expect(d.transfers[id]!.state, TransferState.active);
      expect(d.transfers[id]!.outgoing, false);
      final a = (await b.send(id, 0, photo)).json;
      expect(a, {'at': photo.length, 'state': 'active', 'saved': true});
      await b.send(id, 1, []);
      await d.until(() => d.transfers[id]!.state == TransferState.completed);
      final saved = File('${d.inbox.path}/IMG_1.HEIC');
      expect(saved.readAsBytesSync(), photo);
      expect(saved.lastModifiedSync().millisecondsSinceEpoch, 1700000000000);
      expect(d.files[id]![0]!.savedAs, saved.path);
      expect(File('${d.inbox.path}/none').lengthSync(), 0);
      expect(((await b.now())['sends']! as Map)[id], {'state': 'completed'});
      // No unfinished parts stay behind.
      await d.until(() => left(d).length == 2);
    });

    test('carries on where it stopped', () async {
      final (d, b) = await open([]);
      await b.enter();
      final film = noise(3 * blockSize);
      final id = await b.begin([('film.mov', film.length)]);
      // The connection breaks after a part of it.
      final s = await Socket.connect('127.0.0.1', b.at('').port);
      s.write(
        'POST ${b.base}send/$id/0?at=0 HTTP/1.1\r\nHost: 127.0.0.1\r\n'
        'Content-Length: ${film.length}\r\n\r\n',
      );
      s.add(film.sublist(0, blockSize + 500));
      await s.flush();
      await d.until(() => d.transfers[id]!.doneBytes == blockSize);
      s.destroy();
      final stands = (await b.ask('GET', '${b.base}send/$id/0')).json;
      final at = stands['at']! as int;
      expect(at, greaterThanOrEqualTo(blockSize));
      // Not from where we say, so nothing is written.
      final wrong = await b.send(id, 0, film.sublist(5), 5);
      expect((wrong.status, wrong.json['at']), (409, at));
      expect((await b.send(id, 0, film.sublist(at), at)).json['saved'], true);
      expect(File('${d.inbox.path}/film.mov').readAsBytesSync(), film);
    });

    test('names cannot leave the folder or replace anything', () async {
      final (d, b) = await open([]);
      File('${d.inbox.path}/mine.txt').writeAsStringSync('keep me');
      await b.enter();
      final id = await b.begin([
        ('../../evil.txt', 1),
        ('/etc/passwd', 1),
        ('mine.txt', 1),
        (r'C:\con', 1),
      ]);
      for (var i = 0; i < 4; i++) {
        await b.send(id, i, [65]);
      }
      await d.until(() => d.transfers[id]!.state == TransferState.completed);
      expect(File('${d.inbox.path}/mine.txt').readAsStringSync(), 'keep me');
      final root = d.inbox.resolveSymbolicLinksSync();
      for (final f in d.files[id]!.values) {
        expect(File(f.savedAs!).resolveSymbolicLinksSync(), startsWith(root));
      }
      expect(File('${temp.path}/evil.txt').existsSync(), false);
    });

    test('one the browser cannot read is left out, the rest arrives', () async {
      final (d, b) = await open([]);
      await b.enter();
      final id = await b.begin([('gone.jpg', 50), ('here.jpg', 5)]);
      await b.send(id, 0, noise(20));
      final a = await b.ask('POST', '${b.base}send/$id/0?skip=1');
      expect(a.json['left'], isNotNull);
      await b.send(id, 1, noise(5));
      await d.until(() => d.transfers[id]!.state == TransferState.completed);
      expect(d.transfers[id]!.skippedFiles, 1);
      expect(d.files[id]![0]!.problem, Problem.sourceMissing);
      await d.until(() => left(d).length == 1);
      // What has arrived is not taken back.
      await b.ask('POST', '${b.base}send/$id/1?skip=1');
      expect(File('${d.inbox.path}/here.jpg').readAsBytesSync(), noise(5));
    });

    test('more than was said is not taken', () async {
      final (d, b) = await open([]);
      await b.enter();
      final id = await b.begin([('a', 10), ('b', 3)]);
      expect((await b.send(id, 0, noise(5000))).json['left'], 'sourceChanged');
      await b.send(id, 1, [1, 2, 3]);
      await d.until(() => d.transfers[id]!.state == TransferState.completed);
      expect(
        (d.transfers[id]!.doneFiles, d.transfers[id]!.skippedFiles),
        (1, 1),
      );
      expect(File('${d.inbox.path}/a').existsSync(), false);
    });

    test('either side can stop it, and nothing is left', () async {
      final (d, b) = await open([]);
      await b.enter();
      final one = await b.begin([('a', 5 * blockSize)]);
      d.engine.handle(Cancel(one));
      expect((await b.send(one, 0, noise(5))).status, 409);
      expect(((await b.now())['sends']! as Map)[one], {'state': 'cancelled'});
      final two = await b.begin([('a', 5 * blockSize)]);
      await b.ask('POST', '${b.base}stop/$two');
      expect(d.transfers[two]!.state, TransferState.cancelled);
      await d.until(() => left(d).isEmpty);
    });

    test('a page that went away is waited for, then given up', () async {
      Guest.patience = const Duration(seconds: 10);
      addTearDown(() => Guest.patience = const Duration(minutes: 3));
      final (d, b) = await open([]);
      await b.enter();
      final id = await b.begin([('a', 5)]);
      await d.until(() => d.transfers[id]!.state == TransferState.reconnecting);
      await b.now();
      expect(d.transfers[id]!.state, TransferState.active);
      await d.until(() => d.transfers[id]!.state == TransferState.cancelled);
      expect(d.transfers[id]!.problem, Problem.connectionLost);
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('nonsense is refused', () async {
      final (d, b) = await open([]);
      await b.enter();
      for (final body in [
        '',
        '{}',
        '{"files":[]}',
        '{"files":[["a",-1,0]]}',
        '{"files":[["a",1]]}',
        '[1]',
      ]) {
        final a = await b.ask('POST', '${b.base}send', body: utf8.encode(body));
        expect(a.status, 400, reason: body);
      }
      final id = await b.begin([('a', 1)]);
      expect((await b.send(id, 7, [1])).status, 400);
      expect((await b.send('nobody', 0, [1])).status, 410);
      expect(d.transfers.length, 1);
    });
  });

  group('who gets in', () {
    test('only those who know the word', () async {
      final (d, b) = await open([
        file('a.txt', [1]),
      ]);
      await b.enter();
      for (final path in [
        '/wrong',
        '/g/wrong/now',
        '/g/wrong/file/0/a.txt',
        '/g//now',
      ]) {
        expect((await b.ask('GET', path)).status, 410, reason: path);
      }
      for (final path in [
        '/a/../../ks.dart',
        '/a/%2e%2e%2fks.dart',
        '/a/none',
        '${b.base}what',
        '/%ff',
      ]) {
        expect(
          (await b.ask('GET', path)).status,
          isIn([400, 404, 410]),
          reason: path,
        );
      }
      expect(d.transfers, isEmpty);
    });

    test('a name that points at us is not us', () async {
      final (_, b) = await open([]);
      final a = await b.ask('GET', '/', headers: {'host': 'evil.example:80'});
      expect(a.status, 403);
    });

    test('the page may only talk to us', () async {
      final (_, b) = await open([]);
      final a = await b.ask('GET', '/');
      expect(
        a.header('content-security-policy'),
        allOf(contains("default-src 'none'"), isNot(contains('unsafe'))),
      );
      expect(a.header('x-content-type-options'), 'nosniff');
      expect(a.header('server'), null);
    });

    test('six digits let someone in who typed the address', () async {
      final (d, b) = await open([]);
      final digits = d.door!.digits;
      Future<Answer> say(String s) =>
          b.ask('POST', '/digits', body: utf8.encode(s));
      final wrong = digits == '000000' ? '000001' : '000000';
      expect((await say(wrong)).status, 403);
      final a = await say('${digits.substring(0, 3)} ${digits.substring(3)}');
      b.base = a.json['go']! as String;
      expect((await b.now())['from'], 'Ama');
      // Guessing changes them, and costs time.
      for (var i = 0; i < 8; i++) {
        await say(wrong);
      }
      await d.until(() => d.door!.digits != digits);
      expect((await say(d.door!.digits)).status, 429);
    });

    test('a page or a script is never shown as one', () {
      for (final n in ['a.html', 'a.svg', 'a.js', 'a.xhtml', 'a', 'a.JS']) {
        expect(typeOf(n), 'application/octet-stream', reason: n);
        expect(isPicture(n), false);
      }
      expect(typeOf('A.JPG'), 'image/jpeg');
    });
  });

  test('it closes when the last one is done, and says so', () async {
    // Enough that it cannot be over before it is closed.
    final bytes = Uint8List(200 * blockSize);
    final (d, b) = await open([file('a.bin', bytes)]);
    await b.enter();
    final got = b.ask('GET', '${b.base}file/0/a');
    await d.until(() => (d.transfers.values.firstOrNull?.doneBytes ?? 0) > 0);
    d.engine.handle(const CloseDoor());
    expect(d.door, isNotNull);
    expect((await got).bytes.length, bytes.length);
    await d.until(() => d.door == null);
    expect((await b.ask('GET', '${b.base}now')).status, 410);
    expect((await b.ask('GET', b.base)).status, 410);
    // Opened again: another word, and the old one is worth nothing.
    d.engine.handle(OpenDoor(page: page));
    await d.until(() => d.door != null);
    expect(d.door!.secret, isNot(b.door.secret));
    final next = Browser(d.door!);
    expect((await next.ask('GET', '/${b.door.secret}')).status, 410);
    await next.enter();
  });

  test('two of the same get a number', () async {
    final (d, b) = await open([]);
    await b.enter();
    await Browser(b.door).enter();
    final mac = Browser(b.door, agent: 'Mozilla/5.0 (Macintosh; Intel Mac OS)');
    await mac.enter();
    final a = await mac.ask('GET', '/${b.door.secret}');
    mac.base = a.header('location')!;
    await mac.now('?touch=1');
    expect(d.door!.guests.map((g) => g.name), [
      'iPhone',
      'iPhone 2',
      'Mac',
      'iPad',
    ]);
  });

  test('ranges', () {
    expect(parseRange('bytes=0-0', 10), (0, 1));
    expect(parseRange('bytes=5-', 10), (5, 10));
    expect(parseRange('bytes=5-99', 10), (5, 10));
    expect(parseRange('bytes=-3', 10), (7, 10));
    expect(parseRange('bytes=-30', 10), (0, 10));
    for (final bad in [
      'bytes=10-',
      'bytes=-0',
      'bytes=-',
      'bytes=3-1',
      'bytes=0-1,3-4',
      'lines=0-1',
      'bytes=0-',
    ]) {
      expect(parseRange(bad, bad == 'bytes=0-' ? 0 : 10), null, reason: bad);
    }
  });

  test('the checksum is the one everybody uses', () {
    final c = Crc32()..add(utf8.encode('123456789'));
    expect(c.value, 0xCBF43926);
    final whole = noise(1000), parts = Crc32();
    for (var i = 0; i < 1000; i += 7) {
      parts.add(Uint8List.sublistView(whole, i, min(i + 7, 1000)));
    }
    expect(parts.value, (Crc32()..add(whole)).value);
  });
}
