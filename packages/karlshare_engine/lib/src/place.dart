import 'dart:io';

import 'model.dart';
import 'paths.dart';
import 'workers.dart';

/// Null when [needed] more bytes fit in [folder].
Future<(Problem, String)?> roomFor(String folder, int needed) async {
  try {
    Directory(folder).createSync(recursive: true);
  } on FileSystemException catch (e) {
    final p = problemOf(e);
    return (p == Problem.sourceMissing ? Problem.noPermission : p, '$e');
  }
  final free = await freeSpace(folder);
  // Leaves a little, because a completely full disk breaks other things.
  if (free == null || needed + (16 << 20) <= free) return null;
  return (Problem.storageFull, '$needed/$free');
}

/// Gives a whole file its real name in [folder] and says where it went.
/// [part] is where it was written; an empty file has none.
String placeFile(String folder, String wanted, FileEntry entry, String part) {
  final name = putFree(
    wanted,
    (n) =>
        FileSystemEntity.typeSync('$folder/$n', followLinks: false) !=
        FileSystemEntityType.notFound,
    (n) {
      final file = File('$folder/$n');
      if (n.contains('/')) file.parent.createSync(recursive: true);
      if (entry.size == 0) {
        file.createSync(exclusive: true);
      } else {
        File(part).renameSync(file.path);
      }
    },
  );
  final path = '$folder/$name';
  if (entry.modified > 0) {
    try {
      File(path).setLastModifiedSync(
        DateTime.fromMillisecondsSinceEpoch(entry.modified),
      );
    } on Object {
      // Some storage refuses, and a date can be out of range. The content is
      // what matters.
    }
  }
  return path;
}
