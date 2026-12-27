import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:karlshare_engine/src/blocks.dart';
import 'package:karlshare_engine/src/crypto.dart';
import 'package:karlshare_engine/src/invite.dart';
import 'package:karlshare_engine/src/link.dart';
import 'package:karlshare_engine/src/model.dart';
import 'package:karlshare_engine/src/paths.dart';
import 'package:karlshare_engine/src/xxh64.dart';
import 'package:test/test.dart';

import 'support.dart';

String hash(List<int> b) =>
    BigInt.from(xxh64(Uint8List.fromList(b))).toUnsigned(64).toRadixString(16);

void main() {
  group('xxHash64 matches the published values for', () {
    // From the reference implementation (xxhsum -H1).
    const known = {
      '': 'ef46db3751d8e999',
      'a': 'd24ec4f1a98c6e5b',
      'abc': '44bc2cf5ad770999',
      'Nobody inspects the spammish repetition': 'fbcea83c8a378bf1',
    };
    for (final MapEntry(key: text, value: expected) in known.entries) {
      test('"$text"', () => expect(hash(utf8.encode(text)), expected));
    }

    test('data that does not start on an 8-byte boundary', () {
      final whole = Uint8List.fromList(List.generate(200, (i) => i * 7 & 255));
      for (var at = 0; at < 9; at++) {
        final view = Uint8List.sublistView(whole, at, at + 101);
        expect(xxh64(view), xxh64(Uint8List.fromList(view)));
      }
    });
  });

  group('a name from another device', () {
    const cases = {
      'photo.jpg': 'photo.jpg',
      'Trip/Day 1/a.jpg': 'Trip/Day 1/a.jpg',
      '../../../etc/passwd': 'etc/passwd',
      '/etc/passwd': 'etc/passwd',
      r'..\..\Windows\evil.dll': 'Windows/evil.dll',
      r'C:\evil.exe': 'C_/evil.exe',
      'a/./b//c': 'a/b/c',
      '..': 'file',
      '': 'file',
      ' / / ': 'file',
      'nul.txt': '_nul.txt',
      'COM1': '_COM1',
      'what?*.txt': 'what__.txt',
      'ends with dot.': 'ends with dot',
      'bell\x07.txt': 'bell_.txt',
      '...': '_',
      '.hidden': '.hidden',
      'Ɛyɛ ❤️.mp3': 'Ɛyɛ ❤️.mp3',
    };
    for (final MapEntry(key: from, value: to) in cases.entries) {
      test('"$from" becomes "$to"', () => expect(safePath(from), to));
    }

    test('is never too long for the disk, and keeps its extension', () {
      final name = safePath('${'ŋ❤️' * 200}.jpeg');
      expect(utf8.encode(name).length, lessThanOrEqualTo(240));
      expect(name, endsWith('.jpeg'));
    });

    test('can never leave the folder, whatever it is', () {
      final random = Random(7);
      const bits = ['..', '.', '/', r'\', 'a', ' ', 'C:', '~', '\x00', '…', ''];
      for (var i = 0; i < 20000; i++) {
        final evil = [
          for (var n = random.nextInt(9); n >= 0; n--)
            bits[random.nextInt(bits.length)],
        ].join();
        final path = safePath(evil);
        expect(path, isNot(startsWith('/')), reason: evil);
        for (final part in path.split('/')) {
          expect(part, isNot(anyOf('', '.', '..')), reason: '"$evil"');
        }
      }
    });
  });

  group('deciding where files go', () {
    useTempFolder();

    test('never lands on something that exists, and keeps folders whole', () {
      File('${temp.path}/a.txt').writeAsStringSync('mine');
      Directory('${temp.path}/Trip').createSync();
      expect(
        planPaths([
          'a.txt',
          'b.txt',
          'B.TXT',
          'Trip/1.jpg',
          'Trip/2.jpg',
          'Trip/1.JPG',
          'new',
          'new',
        ], temp.path),
        [
          'a (1).txt',
          'b.txt',
          'B (1).TXT',
          'Trip (1)/1.jpg',
          'Trip (1)/2.jpg',
          'Trip (1)/1 (1).JPG',
          'new',
          'new (1)',
        ],
      );
    });

    test('free space is known here', () async {
      expect(await freeSpace(temp.path), greaterThan(0));
    }, testOn: 'linux || mac-os');
  });

  test('blocks keep count across files', () {
    final files = [
      const FileEntry('empty', 0, 0),
      const FileEntry('small', 10, 0),
      const FileEntry('big', blockSize * 3 + 5, 0),
      const FileEntry('empty too', 0, 0),
      const FileEntry('exact', blockSize, 0),
    ];
    final b = Blocks(files);
    expect(b.length, 6);
    expect([for (var i = 0; i < 6; i++) b.fileOf(i)], [1, 2, 2, 2, 2, 4]);
    expect(b.isWhole(0), isTrue);
    expect(b.add(2, 3), isTrue);
    expect(b.add(2, 3), isFalse);
    expect(b.heldBytes, 5);
    expect(b.heldIn(2), 5);
    b.add(2, 0);
    b.add(2, 1);
    expect(b.toRuns(), [
      [2, 0, 2],
      [2, 3, 1],
    ]);
    b.add(2, 2);
    expect(b.heldIn(2), blockSize * 3 + 5);
    b.remove(2, 3);
    expect(b.heldIn(2), blockSize * 3);
    expect(b.missing(2), 1);
    for (final bad in <Object?>[
      null,
      [1],
      [
        [9, 0, 1],
      ],
      [
        [2, 3, 2],
      ],
      [
        [2, -1, 1],
      ],
      [
        [1, 0, 1 << 40],
      ],
    ]) {
      expect(() => b.parseRuns(bad).toList(), throwsFormatException);
    }
  });

  group('a name the system refuses', () {
    Never refuse(String name, int code) =>
        throw FileSystemException('no', name, OSError('', code));
    // EEXIST and EPERM, or what Windows calls them.
    final codes = Platform.isWindows ? const [80, 5] : const [17, 1];

    test('though it looked free is followed by the next', () {
      final tried = <String>[];
      final got = putFree('Trip/a.jpg', (n) => n == 'Trip/a (1).jpg', (n) {
        tried.add(n);
        if (tried.length <= 2) refuse(n, codes[tried.length - 1]);
      });
      expect(tried, ['Trip/a.jpg', 'Trip/a (2).jpg', 'Trip/a (3).jpg']);
      expect(got, 'Trip/a (3).jpg');
    });

    test('every time is reported in the end', () {
      var tries = 0;
      expect(
        () => putFree('a.jpg', (_) => false, (n) {
          tries++;
          refuse(n, codes[1]);
        }),
        throwsA(isA<FileSystemException>()),
      );
      expect(tries, lessThan(30));
    });

    test('because the disk is full is not tried again', () {
      var tries = 0;
      expect(
        () => putFree('a.jpg', (_) => false, (n) {
          tries++;
          refuse(n, Platform.isWindows ? 112 : 28);
        }),
        throwsA(isA<FileSystemException>()),
      );
      expect(tries, 1);
    });
  });

  group('the picture of what has arrived', () {
    test('one small file covers everything at once', () {
      final b = Blocks([const FileEntry('note', 10, 0)]);
      expect(b.picture(), everyElement(0));
      b.add(0, 0);
      expect(b.picture(), everyElement(255));
      b.remove(0, 0);
      expect(b.picture(), everyElement(0));
    });

    test('shows the places, by size and not by number of files', () {
      final b = Blocks([
        for (var i = 0; i < 1000; i++) FileEntry('tiny$i', 100, 0),
        const FileEntry('film', blockSize * 240, 0),
      ]);
      for (var i = 0; i < 1000; i++) {
        b.add(i, 0);
      }
      // A thousand tiny files are still next to nothing.
      expect(b.picture()[0], inInclusiveRange(1, 20));
      expect(b.picture().skip(1), everyElement(0));
      for (var n = 120; n < 240; n++) {
        b.add(1000, n);
      }
      expect(b.picture().sublist(2, 59), everyElement(0));
      expect(b.picture().sublist(61), everyElement(255));
      for (var n = 0; n < 120; n++) {
        b.add(1000, n);
      }
      expect(b.picture(), everyElement(255));
    });

    test('odd sizes add up', () {
      final random = Random(7);
      final files = [
        for (var i = 0; i < 300; i++)
          FileEntry('$i', random.nextInt(blockSize * 5), 0),
      ];
      final b = Blocks(files);
      final all = [
        for (var f = 0; f < files.length; f++)
          for (var n = 0; n < b.count(f); n++) (f, n),
      ]..shuffle(random);
      for (final (f, n) in all) {
        b.add(f, n);
      }
      expect(b.picture(), everyElement(255));
      for (final (f, n) in all) {
        b.remove(f, n);
      }
      expect(b.picture(), everyElement(0));
    });
  });

  group('records', () {
    final key = randomBytes(32), prefix = randomBytes(16);
    for (final c in Cipher.values) {
      RecordCipher make([int stream = 0]) =>
          RecordCipher(c, key, prefix, Uint8List.fromList([stream]));

      List<Uint8List> seal(RecordCipher s, List<String> texts) => [
        for (final t in texts)
          using((arena) {
            final m = arena<Uint8>(200);
            final bytes = utf8.encode(t);
            m.asTypedList(200).setAll(0, bytes);
            final n = s.seal(m, bytes.length);
            return Uint8List.fromList(m.asTypedList(n));
          }),
      ];

      String? open(RecordCipher s, Uint8List record) => using((arena) {
        final m = arena<Uint8>(200);
        m.asTypedList(200).setAll(0, record);
        final n = s.open(m, record.length);
        return n < 0 ? null : utf8.decode(m.asTypedList(n));
      });

      test('${c.name}: go through in order', () {
        final r = seal(make(), ['one', 'two', '']);
        final receiver = make();
        expect(r.map((x) => open(receiver, x)), ['one', 'two', '']);
      });

      test('${c.name}: a changed bit is noticed', () {
        final r = seal(make(), ['hello']).single;
        for (var i = 0; i < r.length; i++) {
          final bad = Uint8List.fromList(r)..[i] ^= 1;
          expect(open(make(), bad), isNull);
        }
      });

      test('${c.name}: swapped, repeated and moved records are noticed', () {
        final r = seal(make(), ['one', 'two']);
        expect(open(make(), r[1]), isNull);
        final receiver = make();
        expect(open(receiver, r[0]), 'one');
        expect(open(receiver, r[0]), isNull);
        expect(open(make(1), r[0]), isNull);
      });
    }
  });

  group('QR codes', () {
    final invite = Invite(
      id: toHex(randomBytes(32)),
      secret: randomBytes(16),
      addresses: const ['192.168.49.1', '10.0.0.2'],
      port: 8988,
      name: "Ama's phone & co",
      ssid: 'DIRECT-ks-KarlShare',
      password: r'p&ss=w?rd#1',
    );

    test('survive the trip', () {
      final back = Invite.parse(invite.encode())!;
      expect(back.id, invite.id);
      expect(back.secret, invite.secret);
      expect(back.addresses, invite.addresses);
      expect(back.name, invite.name);
      expect(back.ssid, invite.ssid);
      expect(back.password, invite.password);
    });

    test('that are something else are not understood', () {
      for (final bad in [
        '',
        'https://example.com',
        'WIFI:S:x;T:WPA;P:y;;',
        'karlshare://join',
        'karlshare://join?v=5&i=abc&k=abc&p=1',
        invite.encode().replaceFirst('v=5', 'v=6'),
        invite.encode().replaceFirst('p=8988', 'p=99999'),
        'karlshare://join?v=5&%',
      ]) {
        expect(Invite.parse(bad), isNull, reason: bad);
      }
    });
  });

  test('typed addresses', () {
    expect(parseAddress(' 192.168.1.20 '), ('192.168.1.20', 8988));
    expect(parseAddress('192.168.1.20:9000'), ('192.168.1.20', 9000));
    for (final bad in [
      '',
      'x',
      '1.2.3',
      '1.2.3.256',
      '1.2.3.4:0',
      '1.2.3.4:',
    ]) {
      expect(parseAddress(bad), isNull, reason: bad);
    }
  });

  test('names shown on screen cannot play tricks', () {
    expect(cleanName('Kofi\u202Egpj.exe\n'), 'Kofigpj.exe');
    expect(cleanName('x' * 100).length, 40);
    expect(cleanName(12), '');
    expect(cleanName("Ama's phone 📱"), "Ama's phone 📱");
  });
}
