import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'blocks.dart';
import 'identity.dart';
import 'model.dart';
import 'xxh64.dart';

/// What a receiver must remember to carry on after being closed: the offer, and
/// the hash of every block it has written.
class IncomingRecord {
  IncomingRecord({
    required this.id,
    required this.peerId,
    required this.peerName,
    required this.peerOs,
    required this.folder,
    required this.files,
    required this.names,
    required this.startedAt,
  });

  final String id;
  final String peerId;
  final String peerName;
  final String peerOs;
  final String folder;
  final List<FileEntry> files;

  /// Where each file will go, relative to [folder].
  final List<String> names;
  final DateTime startedAt;

  String get partFolder => '$folder/$partsName/$id';

  Map<String, Object?> toJson() => {
    'id': id,
    'peer': [peerId, peerName, peerOs],
    'folder': folder,
    'files': files,
    'names': names,
    'started': startedAt.millisecondsSinceEpoch,
  };

  static IncomingRecord fromJson(Map<String, dynamic> j) => IncomingRecord(
    id: j['id'] as String,
    peerId: (j['peer'] as List)[0] as String,
    peerName: (j['peer'] as List)[1] as String,
    peerOs: (j['peer'] as List)[2] as String,
    folder: j['folder'] as String,
    files: (j['files'] as List).map((f) => FileEntry.fromJson(f)!).toList(),
    names: (j['names'] as List).cast<String>(),
    startedAt: DateTime.fromMillisecondsSinceEpoch(j['started'] as int),
  );
}

/// The folder unfinished files live in. The dot hides it, and keeps Android's
/// gallery out of it.
const partsName = '.karlshare-parts';

const _filed = 0xFFFFFFFF;
const _dropped = 0xFFFFFFFE;

/// Appends 16 bytes for every block written: `u32 file, u32 block, u64 hash`.
class Journal {
  Journal._(this._log, this._path);

  final RandomAccessFile _log;
  final String _path;
  final _pending = BytesBuilder(copy: false);

  static Journal create(Directory folder, IncomingRecord record) {
    folder.createSync(recursive: true);
    final path = '${folder.path}/${record.id}';
    writeWhole(File('$path.json'), jsonEncode(record));
    return Journal._(File('$path.log').openSync(mode: FileMode.write), path);
  }

  static Journal reopen(Directory folder, String id) {
    final path = '${folder.path}/$id';
    final log = File('$path.log').openSync(mode: FileMode.append);
    // A crash can leave part of an entry behind.
    final whole = log.lengthSync() & ~15;
    log
      ..truncateSync(whole)
      ..setPositionSync(whole);
    return Journal._(log, path);
  }

  static List<IncomingRecord> list(Directory folder) {
    if (!folder.existsSync()) return const [];
    final found = <IncomingRecord>[];
    for (final f in folder.listSync().whereType<File>()) {
      if (!f.path.endsWith('.json')) continue;
      try {
        found.add(
          IncomingRecord.fromJson(
            jsonDecode(f.readAsStringSync()) as Map<String, dynamic>,
          ),
        );
      } on Object {
        delete(folder, f.uri.pathSegments.last.replaceAll('.json', ''));
      }
    }
    return found;
  }

  static void delete(Directory folder, String id) {
    for (final end in ['.json', '.log']) {
      try {
        File('${folder.path}/$id$end').deleteSync();
      } on FileSystemException {
        // Was not there.
      }
    }
  }

  void block(int file, int block, int hash) => _add(file, block, hash);
  void filed(int file) => _add(file, _filed, 0);
  void dropped(int file, Problem why) => _add(file, _dropped, why.index);

  void _add(int file, int block, int hash) {
    _pending.add(
      (ByteData(16)
            ..setUint32(0, file)
            ..setUint32(4, block)
            ..setInt64(8, hash))
          .buffer
          .asUint8List(),
    );
  }

  /// Hands the entries to the system. Entries lost to a power cut only mean
  /// that those blocks are sent again.
  void flush() {
    if (_pending.isEmpty) return;
    _log.writeFromSync(_pending.takeBytes());
  }

  void close() {
    try {
      flush();
      _log.closeSync();
    } on FileSystemException {
      // The disk is full or gone; there is nothing left to save.
    }
  }

  void deleteAll() {
    close();
    for (final end in ['.json', '.log']) {
      try {
        File('$_path$end').deleteSync();
      } on FileSystemException {
        // Already gone.
      }
    }
  }
}

/// What a journal says is already here.
class Recovered {
  final Map<int, Map<int, int>> hashes = {};
  final Set<int> filed = {};
  final Map<int, Problem> dropped = {};
}

Recovered readJournal(Directory folder, IncomingRecord record) {
  final r = Recovered();
  final log = File('${folder.path}/${record.id}.log');
  if (!log.existsSync()) return r;
  final bytes = log.readAsBytesSync();
  final d = ByteData.sublistView(bytes);
  for (var i = 0; i + 16 <= bytes.length; i += 16) {
    final file = d.getUint32(i), block = d.getUint32(i + 4);
    if (file >= record.files.length) continue;
    if (block == _filed) {
      r.filed.add(file);
    } else if (block == _dropped) {
      r.dropped[file] =
          Problem.values.elementAtOrNull(d.getInt64(i + 8)) ?? Problem.internal;
    } else if (block < record.files[file].blocks) {
      (r.hashes[file] ??= {})[block] = d.getInt64(i + 8);
    }
  }
  return r;
}

/// Reads back every block the journal claims and keeps only those whose
/// content still matches. A crash or a full disk can lose data that the system
/// had accepted, so the claim alone is not enough.
///
/// Runs in its own isolate: a large file takes seconds.
Future<Blocks> verifyParts(IncomingRecord record, Recovered journal) =>
    Isolate.run(() {
      final blocks = Blocks(record.files);
      for (final f in {...journal.filed, ...journal.dropped.keys}) {
        for (var b = 0; b < blocks.count(f); b++) {
          blocks.add(f, b);
        }
      }
      final buffer = Uint8List(blockSize);
      for (final MapEntry(key: file, value: claimed)
          in journal.hashes.entries) {
        if (journal.filed.contains(file) || journal.dropped.containsKey(file)) {
          continue;
        }
        final RandomAccessFile part;
        try {
          part = File('${record.partFolder}/$file').openSync();
        } on FileSystemException {
          continue; // Not there: all of it is sent again.
        }
        try {
          for (final MapEntry(key: block, value: hash) in claimed.entries) {
            final size = blocks.sizeOf(file, block);
            part.setPositionSync(block * blockSize);
            var got = 0;
            while (got < size) {
              final n = part.readIntoSync(buffer, got, size);
              if (n <= 0) break;
              got += n;
            }
            if (got == size &&
                xxh64(Uint8List.sublistView(buffer, 0, size)) == hash) {
              blocks.add(file, block);
            }
          }
        } on FileSystemException {
          // Unreadable blocks are sent again.
        } finally {
          part.closeSync();
        }
      }
      return blocks;
    });
