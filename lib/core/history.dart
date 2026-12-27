import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:karlshare_engine/karlshare_engine.dart';

/// One finished transfer, as the history remembers it.
class Past {
  const Past({
    required this.id,
    required this.peerId,
    required this.peerName,
    required this.peerOs,
    required this.outgoing,
    required this.at,
    required this.state,
    required this.bytes,
    required this.fileCount,
    required this.files,
    this.seconds = 0,
  });

  final String id;
  final String peerId;
  final String peerName;
  final String peerOs;
  final bool outgoing;
  final DateTime at;
  final TransferState state;
  final int bytes;
  final int fileCount;

  /// The first [maxFiles] of them.
  final List<PastFile> files;
  final double seconds;

  static const maxFiles = 500;

  Map<String, Object?> toMap() => {
    'id': id,
    'peer': [peerId, peerName, peerOs],
    'out': outgoing,
    'at': at.millisecondsSinceEpoch,
    'state': state.name,
    'bytes': bytes,
    'count': fileCount,
    'seconds': seconds,
    'files': [
      for (final f in files) [f.name, f.size, f.path],
    ],
  };

  static Past? fromMap(Map<Object?, Object?> m) {
    try {
      final peer = m['peer']! as List;
      return Past(
        id: m['id']! as String,
        peerId: peer[0] as String,
        peerName: peer[1] as String,
        peerOs: peer[2] as String,
        outgoing: m['out']! as bool,
        at: DateTime.fromMillisecondsSinceEpoch(m['at']! as int),
        state: TransferState.values.byName(m['state']! as String),
        bytes: m['bytes']! as int,
        fileCount: m['count']! as int,
        seconds: (m['seconds'] as num? ?? 0).toDouble(),
        files: [
          for (final f in (m['files']! as List).cast<List<Object?>>())
            PastFile(f[0]! as String, f[1]! as int, f[2] as String?),
        ],
      );
    } on Object {
      return null; // One damaged entry should not hide the others.
    }
  }

  /// An entry written by version 1.
  static Past? fromOld(Map<Object?, Object?> m) {
    try {
      final device = m['device'] as Map? ?? const {};
      final files = (m['files'] as List? ?? const []).cast<Map>();
      final done = m['status'] == 'completed' || m['status'] == 'success';
      return Past(
        id: m['id'].toString(),
        peerId: (device['id'] ?? device['name'] ?? '').toString(),
        peerName: (device['name'] ?? 'Unknown device').toString(),
        peerOs: '',
        outgoing: m['direction'] == 'sent',
        at: DateTime.parse(m['timestamp'] as String),
        state: done ? TransferState.completed : TransferState.failed,
        bytes: files.fold(
          0,
          (n, f) => n + ((f['sizeBytes'] as num?)?.toInt() ?? 0),
        ),
        fileCount: files.length,
        files: [
          for (final f in files.take(maxFiles))
            PastFile(
              (f['name'] ?? 'File').toString(),
              (f['sizeBytes'] as num?)?.toInt() ?? 0,
              f['path'] as String?,
            ),
        ],
      );
    } on Object {
      return null;
    }
  }
}

class PastFile {
  const PastFile(this.name, this.size, this.path);

  final String name;
  final int size;

  /// Where it is on this device, when it was received.
  final String? path;
}

class History extends ChangeNotifier {
  History._(this._box, this._all);

  /// For tests and for a device where nothing can be stored.
  History.inMemory([List<Past> all = const []]) : _box = null, _all = [...all];

  final Box<Object?>? _box;
  final List<Past> _all;

  /// Newest first.
  List<Past> get all => List.unmodifiable(_all);

  static Future<History> open(String folder, String oldFolder) async {
    final Box<Object?> box;
    try {
      box = await Hive.openBox('history_v2', path: folder);
    } on Object {
      return History.inMemory();
    }
    if (box.isEmpty && File('$oldFolder/transfers_v1.hive').existsSync()) {
      try {
        final old = await Hive.openBox<Object?>(
          'transfers_v1',
          path: oldFolder,
        );
        for (final v in old.values) {
          final past = v is Map ? Past.fromOld(v) : null;
          if (past != null) await box.put(past.id, past.toMap());
        }
        await old.close();
      } on Object {
        // Not worth stopping for.
      }
    }
    final all = [
      for (final v in box.values)
        if (v is Map) ?Past.fromMap(v),
    ]..sort((a, b) => b.at.compareTo(a.at));
    return History._(box, all);
  }

  void add(Past p) {
    _all
      ..removeWhere((o) => o.id == p.id)
      ..insert(0, p);
    _box?.put(p.id, p.toMap());
    notifyListeners();
  }

  void remove(Past p) {
    _all.remove(p);
    _box?.delete(p.id);
    notifyListeners();
  }

  void clear() {
    _all.clear();
    _box?.clear();
    notifyListeners();
  }
}
