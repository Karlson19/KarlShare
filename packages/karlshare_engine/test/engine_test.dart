import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:karlshare_engine/src/crypto.dart';
import 'package:karlshare_engine/src/discovery.dart';
import 'package:karlshare_engine/src/journal.dart';
import 'package:karlshare_engine/src/invite.dart';
import 'package:karlshare_engine/src/model.dart';
import 'package:test/test.dart';

import 'support.dart';

const mb = 1 << 20;

void main() {
  useTempFolder();

  group('meeting for the first time', () {
    test('both see the same digits, and both must agree', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      final file = randomFile('photo.jpg', 3 * mb + 17);
      final id = send(a, b.address, [file.path]);

      final here = await a.reaches(id, TransferState.confirming);
      final there = await b.reaches(id, TransferState.confirming);
      expect(here.code, matches(RegExp(r'^\d{6}$')));
      expect(there.code, here.code);
      // The other device learns nothing about the files before we agree.
      expect(there.fileCount, 0);

      a.does(ConfirmCode(id, matches: true));
      final asked = await b.reaches(id, TransferState.asking);
      expect(asked.fileCount, 1);
      expect(asked.totalBytes, 3 * mb + 17);
      expect(asked.peerName, 'ama');
      expect(Directory(b.inbox.path).listSync(), isEmpty);

      b.does(Accept(id));
      await a.reaches(id, TransferState.completed);
      await b.reaches(id, TransferState.completed);
      await expectSame(file, File('${b.inbox.path}/photo.jpg'));
      expect(
        File('${b.inbox.path}/photo.jpg')
            .lastModifiedSync()
            .millisecondsSinceEpoch,
        file.lastModifiedSync().millisecondsSinceEpoch,
      );
      expectClean(b);
      expect(a.engine.outbox.listSync(), isEmpty);
      expect(b.engine.inbox.listSync(), isEmpty);

      // Now they know each other: no digits the second time, either way.
      final back = send(b, a.address, [file.path]);
      expect((await a.reaches(back, TransferState.asking)).code, isNull);
      expect(b.history[back], isNot(contains(TransferState.confirming)));
    });

    test('digits are compared once, not again on the same link', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      final first = send(a, b.address, [randomFile('x', 10).path]);
      await a.reaches(first, TransferState.confirming);
      a.does(ConfirmCode(first, matches: true));
      // The receiver may still be comparing, so both go on showing them.
      final asked = await b.reaches(first, TransferState.asking);
      expect(asked.code, isNotNull);
      expect(a.transfers[first]!.code, asked.code);
      b.does(Accept(first));
      await a.reaches(first, TransferState.completed);

      for (final (from, to) in [(a, b), (b, a)]) {
        final id = send(from, ToPeer(to.engine.id), [randomFile('y', 9).path]);
        expect((await to.reaches(id, TransferState.asking)).code, isNull);
        expect(from.transfers[id]!.state, TransferState.waiting);
        expect(from.transfers[id]!.code, isNull);
        to.does(Accept(id));
        await from.reaches(id, TransferState.completed);
      }
    });

    test('digits that do not match stop everything', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      final id = send(a, b.address, [randomFile('x', 10).path]);
      await a.reaches(id, TransferState.confirming);
      await b.reaches(id, TransferState.confirming);
      a.does(ConfirmCode(id, matches: false));
      final here = await a.reaches(id, TransferState.cancelled);
      final there = await b.reaches(id, TransferState.cancelled);
      expect(here.problem, Problem.codeMismatch);
      expect(there.problem, Problem.codeMismatch);
      expect(a.peers.where((p) => p.paired), isEmpty);
      expect(b.peers.where((p) => p.paired), isEmpty);
    });

    test(
      'saying no leaves nothing behind, and strangers get one try a minute',
      () async {
        final a = await Device.start('ama'), b = await Device.start('kofi');
        final file = randomFile('x', 10);
        final id = send(a, b.address, [file.path]);
        await a.reaches(id, TransferState.confirming);
        a.does(ConfirmCode(id, matches: true));
        await b.reaches(id, TransferState.asking);
        b.does(Decline(id));
        await a.reaches(id, TransferState.declined);
        expect(b.inbox.listSync(), isEmpty);

        final again = send(a, b.address, [file.path]);
        await a.until(
          () =>
              a.transfers[again]?.state == TransferState.confirming ||
              a.transfers[again]?.state == TransferState.declined,
        );
        if (a.transfers[again]!.state == TransferState.confirming) {
          a.does(ConfirmCode(again, matches: true));
        }
        await a.reaches(again, TransferState.declined);
        expect(b.transfers[again], isNull, reason: 'kofi was not disturbed');
      },
    );

    test('a QR code needs no digits and is a yes for that visit', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      await introduce(a, b);
      final id = send(a, ToPeer(b.engine.id), [randomFile('x', 5000).path]);
      await b.reaches(id, TransferState.completed);
      expect(b.history[id], isNot(contains(TransferState.confirming)));

      // The one who scanned still gets to choose what it receives.
      final back = send(b, ToPeer(a.engine.id), [randomFile('y', 5000).path]);
      await a.reaches(back, TransferState.asking);
    });

    test('an old QR code still shows the digits', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      b.does(const CreateInvite());
      await b.until(() => b.invite != null);
      final old = b.invite!.replaceFirst(RegExp('a=[^&]*'), 'a=127.0.0.1');
      b.does(const RevokeInvite());
      final id = send(a, ToInvite(old), [randomFile('x', 10).path]);
      // The scanner knows who this is from the screen it saw. The other side
      // has no proof any more, so its person compares the digits.
      final here = await a.reaches(id, TransferState.waiting);
      final there = await b.reaches(id, TransferState.asking);
      expect(here.code, isNotNull);
      expect(there.code, here.code);
    });

    test('the key is readable by its owner only', () async {
      final a = await Device.start('ama');
      final s = File('${a.support.path}/identity.json').statSync();
      expect(s.mode & 0x1ff, 0x180); // rw-------
    }, testOn: 'linux || mac-os');
  });

  test('one message that could not be sent does not make it silent', () async {
    if ((await ownAddresses()).isEmpty) {
      return markTestSkipped('This computer is on no network.');
    }
    final free = await RawDatagramSocket.bind('0.0.0.0', 0);
    final port = free.port;
    free.close();
    Discovery device(String id) => Discovery(
      id: id * 32,
      name: id,
      os: 'linux',
      port: 1,
      onChanged: () {},
      onCalled: (_, _, _) {},
      listenPort: port,
    );
    final a = device('aa'), b = device('bb');
    addTearDown(a.stop);
    addTearDown(b.stop);
    await a.start();
    a.closeSockets();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await b.start();
    final late = DateTime.now().add(const Duration(seconds: 8));
    while (a.devices.isEmpty || b.devices.isEmpty) {
      expect(DateTime.now().isBefore(late), true, reason: 'still silent');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  });

  group('one that cannot be dialled', () {
    late int beacons, shut;

    setUp(() async {
      if ((await ownAddresses()).isEmpty) {
        return markTestSkipped('This computer is on no network.');
      }
      final s = await RawDatagramSocket.bind('0.0.0.0', 0);
      beacons = s.port;
      s.close();
      // Nobody listens there, which is what a firewall comes down to.
      final t = await ServerSocket.bind('127.0.0.1', 0);
      shut = t.port;
      await t.close();
    });

    Future<(Device, Device)> meet() async {
      final a = await Device.start('ama', beacons: beacons);
      final b = await Device.start('kofi', beacons: beacons, door: shut);
      await a.until(
        () => a.peers.any((p) => p.id == b.engine.id && p.nearby),
        what: 'seeing kofi',
      );
      return (a, b);
    }

    test('is asked to dial, and proves who it is', () async {
      if ((await ownAddresses()).isEmpty) return;
      final (a, b) = await meet();
      final f = randomFile('song.mp3', 3000000);
      final id = send(a, ToPeer(b.engine.id), [f.path]);
      final asked = await a.reaches(id, TransferState.confirming);
      a.does(ConfirmCode(id, matches: true));
      final offered = await b.reaches(id, TransferState.asking);
      expect(asked.code, isNotNull);
      expect(offered.code, asked.code);
      b.does(Accept(id));
      await a.reaches(id, TransferState.completed);
      await expectSame(f, File('${b.inbox.path}/song.mp3'));
    });

    test('is dialled again as soon as it can be', () async {
      if ((await ownAddresses()).isEmpty) return;
      // Neither can dial the other, until one of them comes back.
      final a = await Device.start('ama', beacons: beacons, door: shut);
      final b = await Device.start('kofi', beacons: beacons, door: shut);
      await a.until(
        () => a.peers.any((p) => p.id == b.engine.id && p.nearby),
        what: 'seeing kofi',
      );
      final id = send(a, ToPeer(b.engine.id), [randomFile('x', 10).path]);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(a.transfers[id]!.state, TransferState.connecting);
      await Wire.start(b.ready.controlPort, shut);
      await a.reaches(
        id,
        TransferState.confirming,
        limit: const Duration(seconds: 4),
      );
    });

    test('answers a stranger only while it can be seen', () async {
      if ((await ownAddresses()).isEmpty) return;
      final b = await Device.start('kofi', beacons: beacons);
      final stranger = await ServerSocket.bind('0.0.0.0', 0);
      var dialled = 0;
      stranger.listen((s) {
        dialled++;
        s.destroy();
      });
      final mouth = await RawDatagramSocket.bind('0.0.0.0', 0);
      Future<void> call({required String to}) async {
        mouth.send(
          utf8.encode(
            jsonEncode({
              'k': 'karlshare',
              'v': 5,
              't': 'call',
              'id': toHex(randomBytes(32)),
              'name': 'mallory',
              'os': 'linux',
              'port': stranger.port,
              'to': to,
            }),
          ),
          InternetAddress.loopbackIPv4,
          beacons,
        );
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }

      await call(to: toHex(randomBytes(32)));
      expect(dialled, 0, reason: 'it was not meant');
      await call(to: b.engine.id);
      expect(dialled, 1);
      b.does(const SetVisible(false));
      await call(to: b.engine.id);
      expect(dialled, 1, reason: 'it hides');
      expect(b.transfers, isEmpty);
      mouth.close();
      await stranger.close();
    });
  });

  group('who is really there', () {
    test('another device at the same address is refused', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      final c = await Device.start('mallory');
      b.does(const CreateInvite());
      await b.until(() => b.invite != null);
      final trap = b.invite!
          .replaceFirst(RegExp('a=[^&]*'), 'a=127.0.0.1')
          .replaceFirst(RegExp(r'p=\d+'), 'p=${c.ready.controlPort}');
      a.does(Connect(1, ToInvite(trap)));
      await a.until(() => a.connects.isNotEmpty);
      expect(a.connects.single.problem, Problem.wrongDevice);
      expect(c.peers, isEmpty);
    });

    test('nobody there', () async {
      final a = await Device.start('ama');
      final id = send(a, const ToAddress('127.0.0.1:1'), [
        randomFile('x', 1).path,
      ]);
      final v = await a.reaches(id, TransferState.failed);
      expect(v.problem, Problem.unreachable);
    });

    test('KarlShare 1.x is told apart', () async {
      final a = await Device.start('ama');
      // Speaks something else, as version 1 does on this port.
      final old = await ServerSocket.bind('127.0.0.1', 0);
      old.listen((s) {
        s
          ..add([0, 4, 0, 0, 0, 1])
          ..close();
      });
      a.does(Connect(1, ToAddress('127.0.0.1:${old.port}')));
      await a.until(() => a.connects.isNotEmpty);
      expect(a.connects.single.problem, Problem.outdated);
      await old.close();
    });

    test('noise on both ports hurts nobody', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      for (final port in [b.ready.controlPort, b.ready.dataPort]) {
        for (var i = 0; i < 40; i++) {
          final s = await Socket.connect('127.0.0.1', port);
          s.add(randomBytes(1 + i * 50));
          await s.flush();
          s.destroy();
        }
      }
      await introduce(a, b);
      final id = send(a, ToPeer(b.engine.id), [randomFile('x', 9999).path]);
      await b.reaches(id, TransferState.completed);
    });
  });

  group('many files', () {
    test(
      'folders, empty files and awkward names arrive as they were',
      () async {
        final a = await Device.start('ama'), b = await Device.start('kofi');
        await introduce(a, b);
        final sizes = {
          'Trip/a.jpg': 1,
          'Trip/empty': 0,
          'Trip/Day 1/ɛyɛ dɛ.jpg': mb,
          'Trip/Day 1/b.jpg': mb + 1,
          'Trip/Day 1/deep/er/c.bin': 5 * mb - 1,
          'Trip/.hidden': 12,
          'note.txt': 40,
        };
        for (final MapEntry(key: name, value: size) in sizes.entries) {
          randomFile('src/$name', size);
        }
        final id = send(a, ToPeer(b.engine.id), [
          '${temp.path}/src/Trip',
          '${temp.path}/src/note.txt',
        ]);
        final done = await a.reaches(id, TransferState.completed);
        await b.reaches(id, TransferState.completed);
        expect(done.doneFiles, sizes.length);
        expect(done.doneBytes, done.totalBytes);
        for (final name in sizes.keys) {
          await expectSame(
            File('${temp.path}/src/$name'),
            File('${b.inbox.path}/$name'),
          );
        }
        expect(
          b.files[id]!.values.map((f) => f.savedAs),
          everyElement(startsWith(b.inbox.path)),
        );
        expectClean(b);
      },
    );

    test('3,000 small files', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      await introduce(a, b);
      for (var i = 0; i < 3000; i++) {
        File('${temp.path}/many/${i % 30}/$i.txt')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('file $i ' * (i % 90));
      }
      final id = send(a, ToPeer(b.engine.id), ['${temp.path}/many']);
      final v = await b.reaches(id, TransferState.completed);
      expect(v.doneFiles, 3000);
      final r = await Process.run('diff', [
        '-r',
        '${temp.path}/many',
        '${b.inbox.path}/many',
      ]);
      expect(r.stdout, isEmpty);
      expect(r.exitCode, 0);
    });

    test('files with the same name do not replace each other', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      await introduce(a, b);
      final one = randomFile('1/x.bin', 100), two = randomFile('2/x.bin', 200);
      File('${b.inbox.path}/x.bin').writeAsStringSync('was here');
      final id = send(a, ToPeer(b.engine.id), [one.path, two.path]);
      await b.reaches(id, TransferState.completed);
      expect(File('${b.inbox.path}/x.bin').readAsStringSync(), 'was here');
      await expectSame(one, File('${b.inbox.path}/x (1).bin'));
      await expectSame(two, File('${b.inbox.path}/x (2).bin'));
    });

    test('both directions at once over one link', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      await introduce(a, b);
      final x = randomFile('x', 20 * mb), y = randomFile('y', 21 * mb);
      final out = send(a, ToPeer(b.engine.id), [x.path]);
      final back = send(b, ToPeer(a.engine.id), [y.path]);
      await a.reaches(back, TransferState.asking);
      a.does(Accept(back));
      await b.reaches(out, TransferState.completed);
      await a.reaches(back, TransferState.completed);
      await expectSame(x, File('${b.inbox.path}/x'));
      await expectSame(y, File('${a.inbox.path}/y'));
    });

    test('a hostile name cannot leave the folder', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      await introduce(a, b);
      final file = randomFile('x', 100);
      final id = newTransferId();
      a.does(
        Send(id, ToPeer(b.engine.id), [
          SourceItem(location: file.path, name: '../../../PWNED.txt'),
          SourceItem(location: file.path, name: '/etc/PWNED.txt'),
        ]),
      );
      await b.reaches(id, TransferState.completed);
      await expectSame(file, File('${b.inbox.path}/PWNED.txt'));
      await expectSame(file, File('${b.inbox.path}/etc/PWNED.txt'));
      expect(File('${temp.path}/PWNED.txt').existsSync(), isFalse);
    });
  });

  group('one device with several addresses', () {
    // A laptop on both cable and Wi-Fi, or an old address that still works.
    // Every address is dialled, and on a slow phone several answer.
    for (final (what, lag) in [('slow', 40), ('slower', 90)]) {
      test('a $what one is met once, not over and over', () async {
        final a = await Device.start('ama'), b = await Device.start('kofi');
        final wire = await Wire.start(b.ready.controlPort)
          ..lag = Duration(milliseconds: lag);
        b.does(const CreateInvite());
        await b.until(() => b.invite != null);
        final i = Invite.parse(b.invite!)!;
        final link = Invite(
          id: i.id,
          secret: i.secret,
          addresses: const ['127.0.0.1', '127.0.0.2', '127.0.0.3'],
          port: wire.port,
          name: i.name,
        ).encode();
        final file = randomFile('x', 3000000);
        final id = send(a, ToInvite(link), [file.path]);
        await a.reaches(id, TransferState.completed);
        await expectSame(file, File('${b.inbox.path}/x'));
        for (final d in [a, b]) {
          expect(d.history[id], isNot(contains(TransferState.reconnecting)));
          expect(d.history[id], isNot(contains(TransferState.cancelled)));
        }
        // Once the others have given up, both still use the same connection.
        await Future<void>.delayed(const Duration(seconds: 2));
        expect(a.engine.linkTo(b.engine.id)?.closed, isFalse);
        expect(b.engine.linkTo(a.engine.id)?.closed, isFalse);
      });
    }
  });

  group('trouble on the way', () {
    /// `a` reaches `b` only through two wires we control.
    Future<(Device, Device, Wire, Wire)> wired() async {
      final control = await Wire.start(), data = await Wire.start();
      final a = await Device.start('ama');
      final b = await Device.start('kofi', data: data);
      control.target = b.ready.controlPort;
      b.does(const CreateInvite());
      await b.until(() => b.invite != null);
      a.does(
        Connect(
          1,
          ToInvite(
            b.invite!
                .replaceFirst(RegExp('a=[^&]*'), 'a=127.0.0.1')
                .replaceFirst(RegExp(r'p=\d+'), 'p=${control.port}'),
          ),
        ),
      );
      await a.until(() => a.connects.isNotEmpty);
      expect(a.connects.single.problem, isNull);
      return (a, b, control, data);
    }

    test('data streams that break are replaced', () async {
      final (a, b, _, data) = await wired();
      data.limit = 30 * mb;
      final file = randomFile('big', 60 * mb);
      final id = send(a, ToPeer(b.engine.id), [file.path]);
      for (var i = 1; i <= 4; i++) {
        await a.hasMoved(id, i * 8 * mb);
        data.breakAll();
      }
      data.limit = 0;
      await b.reaches(id, TransferState.completed);
      await a.reaches(id, TransferState.completed);
      await expectSame(file, File('${b.inbox.path}/big'));
      expect(a.history[id], isNot(contains(TransferState.reconnecting)));
    });

    test('a lost connection continues where it was', () async {
      final (a, b, control, data) = await wired();
      data.limit = 30 * mb;
      final file = randomFile('big', 60 * mb);
      final id = send(a, ToPeer(b.engine.id), [file.path]);
      await a.hasMoved(id, 20 * mb);
      control.cut = data.cut = true;
      control.breakAll();
      data.breakAll();
      final before = await a.reaches(id, TransferState.reconnecting);
      await b.reaches(id, TransferState.reconnecting);
      expect(before.doneBytes, greaterThanOrEqualTo(20 * mb));
      await Future<void>.delayed(const Duration(milliseconds: 1500));

      final sent = data.bytes;
      control.cut = data.cut = false;
      data.limit = 0;
      await b.reaches(id, TransferState.completed);
      await a.reaches(id, TransferState.completed);
      await expectSame(file, File('${b.inbox.path}/big'));
      expect(
        data.bytes - sent,
        lessThan(60 * mb - before.doneBytes + 10 * mb),
        reason: 'only what was missing is sent again',
      );
      expect(
        b.history[id]!.where((s) => s == TransferState.asking),
        hasLength(lessThanOrEqualTo(1)),
      );
    });

    test('a peer that goes silent is noticed', () async {
      final (a, b, control, data) = await wired();
      data.limit = 30 * mb;
      final file = randomFile('big', 60 * mb);
      final id = send(a, ToPeer(b.engine.id), [file.path]);
      await a.hasMoved(id, 10 * mb);
      control.frozen = data.frozen = true;
      final silence = Stopwatch()..start();
      await a.reaches(id, TransferState.reconnecting);
      await b.reaches(id, TransferState.reconnecting);
      expect(silence.elapsed, lessThan(const Duration(seconds: 8)));
      control.frozen = data.frozen = false;
      control.breakAll();
      data.breakAll();
      data.limit = 0;
      await b.reaches(id, TransferState.completed);
      await expectSame(file, File('${b.inbox.path}/big'));
    });

    test('data changed on the way is caught and sent again', () async {
      final (a, b, _, data) = await wired();
      final file = randomFile('big', 40 * mb);
      data.corrupt = 5;
      final id = send(a, ToPeer(b.engine.id), [file.path]);
      await b.reaches(id, TransferState.completed);
      expect(data.corrupt, 0, reason: 'the damage really happened');
      await expectSame(file, File('${b.inbox.path}/big'));
    });

    test('a wire that ruins everything is given up on', () async {
      final (a, b, _, data) = await wired();
      data.corrupt = 1 << 30;
      final id = send(a, ToPeer(b.engine.id), [randomFile('x', 9 * mb).path]);
      final v = await a.reaches(id, TransferState.failed);
      expect(v.problem, Problem.corrupted);
      expect(
        (await b.reaches(id, TransferState.failed)).problem,
        Problem.corrupted,
      );
      expect(b.inbox.listSync().whereType<File>(), isEmpty);

      // And once it is repaired, the same transfer can still finish.
      data.corrupt = 0;
      a.does(Resume(id));
      await b.reaches(id, TransferState.completed);
    });

    test('a blocked data port is named as such', () async {
      final (a, b, _, data) = await wired();
      data.cut = true;
      final id = send(a, ToPeer(b.engine.id), [randomFile('x', mb).path]);
      expect(
        (await a.reaches(id, TransferState.failed)).problem,
        Problem.dataBlocked,
      );
      expect(
        (await b.reaches(id, TransferState.failed)).problem,
        Problem.dataBlocked,
      );
      data.cut = false;
      b.does(Resume(id)); // Either side can try again.
      await b.reaches(id, TransferState.completed);
      await a.reaches(id, TransferState.completed);
    });

    test('pause and resume, from either side', () async {
      final (a, b, _, data) = await wired();
      data.limit = 10 * mb;
      final file = randomFile('big', 50 * mb);
      final id = send(a, ToPeer(b.engine.id), [file.path]);
      for (final (who, other) in [(a, b), (b, a)]) {
        final start = a.transfers[id]?.doneBytes ?? 0;
        expect(start, lessThan(35 * mb), reason: 'room left to test in');
        await a.hasMoved(id, start + 5 * mb);
        who.does(Pause(id));
        final there = await other.reaches(id, TransferState.paused);
        expect(there.pausedByPeer, isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 700));
        final still = a.transfers[id]!.doneBytes;
        await Future<void>.delayed(const Duration(milliseconds: 700));
        expect(a.transfers[id]!.doneBytes, still);
        who.does(Resume(id));
        await other.reaches(id, TransferState.active);
      }
      data.limit = 0;
      await b.reaches(id, TransferState.completed);
      await expectSame(file, File('${b.inbox.path}/big'));
    });

    test('a pause survives a lost connection', () async {
      final (a, b, control, data) = await wired();
      data.limit = 20 * mb;
      final id = send(a, ToPeer(b.engine.id), [randomFile('x', 40 * mb).path]);
      await a.hasMoved(id, 5 * mb);
      a.does(Pause(id));
      await b.reaches(id, TransferState.paused);
      control.breakAll();
      data.breakAll();
      await b.reaches(id, TransferState.reconnecting);
      await b.reaches(id, TransferState.paused);
      await a.reaches(id, TransferState.paused);
      data.limit = 0;
      a.does(Resume(id));
      await b.reaches(id, TransferState.completed);
    });

    for (final byReceiver in [false, true]) {
      test('cancelled by the ${byReceiver ? 'receiver' : 'sender'}', () async {
        final (a, b, _, data) = await wired();
        data.limit = 20 * mb;
        final id = send(a, ToPeer(b.engine.id), [
          randomFile('x', 40 * mb).path,
        ]);
        await a.hasMoved(id, 5 * mb);
        (byReceiver ? b : a).does(Cancel(id));
        await a.reaches(id, TransferState.cancelled);
        await b.reaches(id, TransferState.cancelled);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(b.inbox.listSync(recursive: true), isEmpty);
        expect(b.engine.inbox.listSync(), isEmpty);
        expect(a.engine.outbox.listSync(), isEmpty);
      });
    }

    test('cancelled while the other is away: it is told later', () async {
      final (a, b, control, data) = await wired();
      data.limit = 20 * mb;
      final id = send(a, ToPeer(b.engine.id), [randomFile('x', 40 * mb).path]);
      await a.hasMoved(id, 5 * mb);
      control.cut = data.cut = true;
      control.breakAll();
      data.breakAll();
      await a.reaches(id, TransferState.reconnecting);
      await b.reaches(id, TransferState.reconnecting);
      b.does(Cancel(id));
      control.cut = data.cut = false;
      await a.reaches(id, TransferState.cancelled);
      expect(b.history[id]!.last, TransferState.cancelled);
    });
  });

  group('closing the app in the middle', () {
    test('the receiver carries on after a restart', () async {
      final a = await Device.start('ama'), wire = await Wire.start();
      var b = await Device.start('kofi', data: wire);
      await introduce(a, b);
      wire.limit = 30 * mb;
      final file = randomFile('big', 60 * mb);
      final small = randomFile('small', 1000);
      final id = send(a, ToPeer(b.engine.id), [small.path, file.path]);
      await a.hasMoved(id, 20 * mb);
      final port = b.ready.controlPort;
      await b.stop();
      await a.reaches(id, TransferState.reconnecting);

      wire.limit = 0;
      b = await Device.start('kofi', data: wire);
      expect(port, isNot(b.ready.controlPort));
      expect(b.transfers[id]!.state, TransferState.interrupted);
      expect(b.transfers[id]!.doneBytes, greaterThan(15 * mb));
      final sent = wire.bytes;
      // Its port changed, so ama cannot find it here without discovery.
      a.does(Connect(1, b.address));
      await b.reaches(id, TransferState.completed);
      await a.reaches(id, TransferState.completed);
      expect(wire.bytes - sent, lessThan(45 * mb));
      await expectSame(file, File('${b.inbox.path}/big'));
      await expectSame(small, File('${b.inbox.path}/small'));
      expectClean(b);
    });

    test('damage to the half-received file is found and repaired', () async {
      final a = await Device.start('ama'), wire = await Wire.start();
      var b = await Device.start('kofi', data: wire);
      await introduce(a, b);
      wire.limit = 30 * mb;
      final file = randomFile('big', 40 * mb);
      final id = send(a, ToPeer(b.engine.id), [file.path]);
      await a.hasMoved(id, 20 * mb);
      await b.stop();
      final part = File('${b.inbox.path}/$partsName/$id/0');
      final f = part.openSync(mode: FileMode.append)
        ..setPositionSync(3 * mb + 5)
        ..writeStringSync('damage');
      f.closeSync();
      wire.limit = 0;
      b = await Device.start('kofi', data: wire);
      a.does(Connect(1, b.address));
      await b.reaches(id, TransferState.completed);
      await expectSame(file, File('${b.inbox.path}/big'));
    });

    test('the sender carries on after a restart', () async {
      final wire = await Wire.start();
      var a = await Device.start('ama');
      final b = await Device.start('kofi', data: wire);
      await introduce(a, b);
      wire.limit = 30 * mb;
      final file = randomFile('big', 40 * mb);
      final id = send(a, ToPeer(b.engine.id), [file.path]);
      await a.hasMoved(id, 15 * mb);
      await a.stop();
      await b.reaches(id, TransferState.reconnecting);
      wire.limit = 0;
      a = await Device.start('ama');
      expect(a.transfers[id]!.state, TransferState.interrupted);
      expect(a.transfers[id]!.fileCount, 1);
      a.does(Connect(1, b.address));
      await b.reaches(id, TransferState.completed);
      await a.reaches(id, TransferState.completed);
      await expectSame(file, File('${b.inbox.path}/big'));
    });
  });

  group('files that cause trouble', () {
    test('one that vanished or changed is skipped, the rest arrive', () async {
      final wire = await Wire.start();
      final a = await Device.start('ama');
      final b = await Device.start('kofi', data: wire);
      await introduce(a, b);
      wire.limit = 20 * mb;
      final first = randomFile('first', 8 * mb);
      final gone = randomFile('gone', 8 * mb, seed: 2);
      final edited = randomFile('edited', 8 * mb, seed: 3);
      final last = randomFile('last', 8 * mb, seed: 4);
      final id = send(a, ToPeer(b.engine.id), [
        first.path,
        gone.path,
        edited.path,
        last.path,
      ]);
      await a.hasMoved(id, mb);
      gone.deleteSync();
      edited.writeAsStringSync('x', mode: FileMode.append);
      wire.limit = 0;
      final here = await a.reaches(id, TransferState.completed);
      final there = await b.reaches(id, TransferState.completed);
      expect(here.doneFiles, 2);
      expect(here.skippedFiles, 2);
      expect(there.skippedFiles, 2);
      expect(a.files[id]![1]!.problem, Problem.sourceMissing);
      expect(a.files[id]![2]!.problem, Problem.sourceChanged);
      expect(here.progress, 1);
      await expectSame(first, File('${b.inbox.path}/first'));
      await expectSame(last, File('${b.inbox.path}/last'));
      expect(File('${b.inbox.path}/gone').existsSync(), isFalse);
      expect(File('${b.inbox.path}/edited').existsSync(), isFalse);
      expectClean(b);
      // Windows deletes no file that is being sent.
    }, testOn: '!windows');

    test('one we may not read is skipped', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      await introduce(a, b);
      final ok = randomFile('ok', 10), secret = randomFile('secret', 10);
      Process.runSync('chmod', ['000', secret.path]);
      final id = send(a, ToPeer(b.engine.id), [secret.path, ok.path]);
      final v = await a.reaches(id, TransferState.completed);
      expect(v.skippedFiles, 1);
      expect(a.files[id]![0]!.problem, Problem.noPermission);
    }, testOn: 'linux || mac-os');

    test('nothing to send', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      final id = send(a, b.address, ['${temp.path}/not there']);
      final v = await a.reaches(id, TransferState.failed);
      expect(v.problem, Problem.sourceMissing);
    });

    test('a picked file that is gone is reported, not forgotten', () async {
      final a = await Device.start('ama'), b = await Device.start('kofi');
      await introduce(a, b);
      final id = send(a, ToPeer(b.engine.id), [
        '${temp.path}/not there',
        randomFile('x', 10).path,
      ]);
      expect((await a.reaches(id, TransferState.completed)).skippedFiles, 1);
      expect((await b.reaches(id, TransferState.completed)).skippedFiles, 1);
      expect(a.files[id]![0]!.problem, Problem.sourceMissing);
    });

    test('trying again after nobody answered', () async {
      final a = await Device.start('ama'), wire = await Wire.start();
      wire.cut = true;
      final id = send(a, ToAddress('127.0.0.1:${wire.port}'), [
        randomFile('x', 10).path,
      ]);
      await a.reaches(id, TransferState.failed);
      final b = await Device.start('kofi');
      wire
        ..cut = false
        ..target = b.ready.controlPort;
      a.does(Resume(id));
      await a.reaches(id, TransferState.confirming);
    });

    test('a save folder that cannot be written', () async {
      final locked = Directory('${temp.path}/locked')..createSync();
      Process.runSync('chmod', ['500', locked.path]);
      final a = await Device.start('ama');
      final b = await Device.start('kofi', folder: locked.path);
      await introduce(a, b);
      final id = send(a, ToPeer(b.engine.id), [randomFile('x', 10).path]);
      await b.until(() => b.transfers[id]?.problem != null);
      expect(b.transfers[id]!.state, TransferState.asking);
      expect(b.transfers[id]!.problem, Problem.noPermission);
      // Choosing another folder solves it.
      b
        ..does(SetSaveFolder(b.inbox.path))
        ..does(Accept(id));
      await b.reaches(id, TransferState.completed);
      Process.runSync('chmod', ['700', locked.path]);
    }, testOn: 'linux || mac-os');
  });

  test('a peer that sends nonsense after connecting is dropped', () async {
    final a = await Device.start('ama'), b = await Device.start('kofi');
    await introduce(a, b);
    final link = a.engine.linkTo(b.engine.id)!;
    for (final m in <Map<String, Object?>>[
      {'t': 'offer'},
      {'t': 'offer', 'id': 5},
      {'t': 'offer', 'id': '../../../x'},
      {'t': 'offer', 'id': newTransferId(), 'files': 'x'},
      {'t': 'got', 'id': newTransferId()},
      {'t': 'whatever', 'id': newTransferId()},
      {
        't': 'offer',
        'id': newTransferId(),
        'epoch': 1,
        'key': base64.encode(Uint8List(32)),
        'files': [
          ['x', -5, 0],
        ],
      },
    ]) {
      link.send(m);
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(b.transfers.values.where((t) => t.fileCount > 0), isEmpty);
    expect(b.inbox.listSync(), isEmpty);
    final id = send(a, ToPeer(b.engine.id), [randomFile('x', 10).path]);
    await b.reaches(id, TransferState.completed);
  });
}
