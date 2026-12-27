import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:karlshare_engine/src/model.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Needs about 5 GB of free space: KS_BIG=1 dart test test/big_test.dart
void main() {
  const gb = 1 << 30;

  group('a file larger than 4 GB', () {
    useTempFolder();

    test(
      'arrives whole, survives a restart, and never sits in memory',
      () async {
        final a = await Device.start('ama'), wire = await Wire.start();
        var b = await Device.start('kofi', data: wire);
        await introduce(a, b);

        // Mostly holes, so it costs little to make; the marks are what a wrong
        // offset would misplace.
        final file = File('${temp.path}/big.img');
        final out = file.openSync(mode: FileMode.write)
          ..truncateSync(4 * gb + gb ~/ 2 + 123);
        final random = Random(5);
        for (var i = 0; i < 400; i++) {
          out
            ..setPositionSync((random.nextDouble() * out.lengthSync()).floor())
            ..writeFromSync(Uint8List(300)..fillRange(0, 300, i & 255));
        }
        out.closeSync();

        final before = ProcessInfo.currentRss;
        var peak = 0;
        void watch() => peak = max(peak, ProcessInfo.currentRss);

        final id = send(a, ToPeer(b.engine.id), [file.path]);
        while ((a.transfers[id]?.doneBytes ?? 0) < 2 * gb) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          watch();
        }
        await b.stop();
        b = await Device.start('kofi', data: wire);
        expect(b.transfers[id]!.doneBytes, greaterThanOrEqualTo(gb));
        a.does(Connect(1, b.address));
        while (b.transfers[id]!.state != TransferState.completed) {
          expect(b.transfers[id]!.problem, isNull);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          watch();
        }
        await a.reaches(id, TransferState.completed);
        await expectSame(file, File('${b.inbox.path}/big.img'));
        final used = (peak - before) >> 20;
        print(
          'memory grew by $used MB, for both devices and the wire together',
        );
        expect(used, lessThan(700));
      },
      timeout: const Timeout(Duration(minutes: 8)),
    );
  }, skip: Platform.environment['KS_BIG'] == null ? 'set KS_BIG=1' : false);
}
