import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:karlshare/screens/choose.dart';
import 'package:karlshare/core/history.dart';
import 'package:karlshare/core/ks.dart';
import 'package:karlshare/core/settings.dart';
import 'package:karlshare/core/words.dart';
import 'package:karlshare/screens/settings.dart';
import 'package:karlshare_engine/karlshare_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the app says and remembers. What it looks like is in the screen tests,
/// and how files travel in the tests of the engine.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  String plain(String s) => s.replaceAll('\u00A0', ' ');

  group('words', () {
    test('sizes', () {
      for (final (bytes, text) in const [
        (0, '0 B'),
        (999, '999 B'),
        (1000, '1 KB'),
        (999499, '999 KB'),
        (999600, '1 MB'),
        (1500000, '1.5 MB'),
        (12340000, '12.3 MB'),
        (4294967296, '4.29 GB'),
        (2000000000000, '2 TB'),
      ]) {
        expect(plain(sizeText(bytes)), text);
      }
      expect(plain(partText(1240000000, 4100000000)), '1.24 of 4.1 GB');
      expect(plain(partText(500000, 4100000000)), '500 KB of 4.1 GB');
    });

    test('speeds', () {
      expect(plain(speedText(71400000)), '71 MB/s');
      expect(plain(speedText(2540000)), '2.5 MB/s');
      expect(plain(speedText(4000)), '4 KB/s');
    });

    test('time left and time taken', () {
      expect(leftText(null), 'Working out the time');
      expect(leftText(1), 'Almost done');
      expect(leftText(59), '59 seconds left');
      expect(leftText(80), '1 minute left');
      expect(leftText(3600), '1 hour left');
      expect(leftText(5400), '1 h 30 min left');
      expect(tookText(.4), 'under a second');
      expect(tookText(1), '1 second');
      expect(tookText(59.7), '1 minute');
      expect(tookText(119.7), '2 minutes');
      expect(tookText(125), '2 min 5 s');
      expect(tookText(7260), '2 h 1 min');
    });

    test('days', () {
      final now = DateTime(2026, 12, 27, 9);
      expect(dayText(DateTime(2026, 12, 27), now: now), 'Today');
      expect(dayText(DateTime(2026, 12, 26, 23, 59), now: now), 'Yesterday');
      expect(dayText(DateTime(2026, 12, 22), now: now), 'Tuesday');
      expect(dayText(DateTime(2026, 12, 20), now: now), '20 December');
      expect(dayText(DateTime(2025, 3, 1), now: now), '1 March 2025');
    });

    test('every problem says what happened and what to do', () {
      for (final problem in Problem.values) {
        for (final outgoing in [true, false]) {
          for (final peer in ['', 'Ama']) {
            final t = Trouble.of(problem, peer: peer, outgoing: outgoing);
            expect(t.title, isNotEmpty, reason: '$problem');
            expect(t.title[0], t.title[0].toUpperCase(), reason: '$problem');
            expect(t.title, isNot(endsWith('.')), reason: '$problem');
            expect(t.help, endsWith('.'), reason: '$problem');
            expect('${t.title}${t.help}', isNot(contains('  ')));
          }
        }
      }
    });

    test('a full disk says how much is missing', () {
      final t = Trouble.of(
        Problem.storageFull,
        peer: 'Ama',
        outgoing: false,
        detail: '5000000000/2000000000',
      );
      expect(
        plain(t.help),
        'It needs 3 GB more. Delete something, then carry on.',
      );
    });
  });

  group('history', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('ks_history'));
    tearDown(() async {
      await Hive.close();
      folder.deleteSync(recursive: true);
    });

    Past past(String id, DateTime at) => Past(
      id: id,
      peerId: 'ab',
      peerName: 'Ama',
      peerOs: 'android',
      outgoing: false,
      at: at,
      state: TransferState.completed,
      bytes: 7,
      fileCount: 1,
      seconds: 1.5,
      files: const [PastFile('a.txt', 7, '/x/a.txt')],
    );

    test('is still there the next time, newest first', () async {
      final h = await History.open(folder.path, folder.path);
      h
        ..add(past('old', DateTime(2026, 1, 1)))
        ..add(past('new', DateTime(2026, 1, 2)));
      await Hive.close();
      final again = await History.open(folder.path, folder.path);
      expect([for (final p in again.all) p.id], ['new', 'old']);
      expect(again.all.first.files.single.path, '/x/a.txt');
      expect(again.all.first.seconds, 1.5);
    });

    test('takes over what version 1 wrote, damaged entries apart', () async {
      final old = await Hive.openBox<Object?>(
        'transfers_v1',
        path: folder.path,
      );
      await old.put('1', {
        'id': '1',
        'device': {'id': 'x', 'name': 'Kofi'},
        'direction': 'sent',
        'status': 'completed',
        'timestamp': '2025-11-02T10:00:00.000',
        'files': [
          {'name': 'song.mp3', 'sizeBytes': 5000000},
        ],
      });
      await old.put('2', {'id': '2', 'timestamp': 'not a date'});
      await old.close();
      final h = await History.open(folder.path, folder.path);
      expect(h.all, hasLength(1));
      expect(h.all.single.peerName, 'Kofi');
      expect(h.all.single.outgoing, isTrue);
      expect(h.all.single.bytes, 5000000);
    });
  });

  group('transfers', () {
    TransferView view(TransferState state, {int done = 0}) => TransferView(
      id: 't',
      outgoing: false,
      peerId: 'ab',
      peerName: 'Ama',
      peerOs: 'android',
      state: state,
      fileCount: 1,
      totalBytes: 10,
      doneBytes: done,
      doneFiles: done == 10 ? 1 : 0,
      startedAt: DateTime(2026),
    );

    late Ks ks;
    late List<TransferState> shown;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      ks = Ks(
        settings: await Settings.load(model: 'Test'),
        history: History.inMemory(),
      );
      shown = [];
      ks.onShow = (p) => shown.add(p.view.state);
    });

    test('keep the list of files that came before the first state', () {
      ks
        ..onEvent(TransferListed('t', [FileEntry('a.txt', 10, 0)]))
        ..onEvent(TransferChanged(view(TransferState.asking), const []));
      expect(ks.parcels.value.single.files.single.path, 'a.txt');
      expect(ks.parcels.value.single.needsAnswer, isTrue);
      expect(shown, [TransferState.asking]);
    });

    test('go into the history once, when they are done', () {
      ks
        ..onEvent(TransferListed('t', [FileEntry('a.txt', 10, 0)]))
        ..onEvent(TransferChanged(view(TransferState.asking), const []))
        ..onEvent(TransferChanged(view(TransferState.active), const []))
        ..onEvent(
          TransferChanged(view(TransferState.completed, done: 10), const [
            FileChange(0, 10, FileStatus.done, savedAs: '/x/a.txt'),
          ]),
        );
      expect(ks.history.all.single.files.single.path, '/x/a.txt');
      ks.onEvent(const TransferRemoved('t'));
      expect(ks.parcels.value, isEmpty);
      expect(ks.history.all, hasLength(1));
    });

    test('that were declined leave nothing behind', () {
      ks
        ..onEvent(TransferListed('t', [FileEntry('a.txt', 10, 0)]))
        ..onEvent(TransferChanged(view(TransferState.asking), const []))
        ..onEvent(TransferChanged(view(TransferState.declined), const []));
      expect(ks.history.all, isEmpty);
    });
  });

  test('the version in the app is the version of the app', () {
    final line = File(
      'pubspec.yaml',
    ).readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.split(':').last.trim().split('+').first, appVersion);
  });

  test('a picked file that is not there is left out', () {
    final folder = Directory.systemTemp.createTempSync('ks');
    addTearDown(() => folder.deleteSync(recursive: true));
    final real = File('${folder.path}/film.mkv')..writeAsStringSync('x');
    final items = itemsFromPaths([
      real.path,
      '${folder.path}/film.film.mkv',
      folder.path,
      '',
    ]);
    expect(items.map((i) => i.location), [real.path, folder.path]);
  });
}
