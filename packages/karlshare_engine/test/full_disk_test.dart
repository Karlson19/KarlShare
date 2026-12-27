import 'dart:io';

import 'package:karlshare_engine/src/model.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Needs a small disk of its own: run tool/test_full_disk.sh.
void main() {
  final small = Platform.environment['KS_SMALL_DISK'];
  const mb = 1 << 20;

  group('a full disk', () {
    useTempFolder();

    test('is noticed before anything is sent', () async {
      final a = await Device.start('ama');
      final b = await Device.start('kofi', folder: '$small/one');
      await introduce(a, b);
      final id = send(a, ToPeer(b.engine.id), [
        randomFile('big', 200 * mb).path,
      ]);
      await b.until(() => b.transfers[id]?.problem != null);
      expect(b.transfers[id]!.problem, Problem.storageFull);
      expect(b.transfers[id]!.state, TransferState.asking);
      expect(Directory('$small/one').listSync(), isEmpty);
    });

    test('in the middle stops, keeps what arrived, and can continue', () async {
      final a = await Device.start('ama'), wire = await Wire.start();
      final b = await Device.start('kofi', data: wire, folder: '$small/two');
      await introduce(a, b);
      wire.limit = 10 * mb;
      final file = randomFile('big', 60 * mb);
      final id = send(a, ToPeer(b.engine.id), [file.path]);
      await a.hasMoved(id, 10 * mb);
      // Something else takes the space.
      final hog = File('$small/hog');
      final r = Process.runSync('sh', [
        '-c',
        'cat /dev/zero > ${hog.path} 2>/dev/null',
      ]);
      expect(r.exitCode, isNot(0), reason: 'the disk really is full');
      wire.limit = 0;
      final there = await b.reaches(id, TransferState.failed);
      final here = await a.reaches(id, TransferState.failed);
      expect(there.problem, Problem.storageFull);
      expect(here.problem, Problem.storageFull);

      hog.deleteSync();
      b.does(Resume(id));
      final v = await b.reaches(id, TransferState.completed);
      expect(v.doneBytes, 60 * mb);
      await expectSame(file, File('$small/two/big'));
    });
  }, skip: small == null ? 'run tool/test_full_disk.sh' : false);
}
