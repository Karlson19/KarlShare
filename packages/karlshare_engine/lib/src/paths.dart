import 'dart:convert';
import 'dart:io';

final _forbidden = RegExp(r'[\x00-\x1f\x7f<>:"|?*\\]');
final _reserved = RegExp(
  r'^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³])(\.|$)',
  caseSensitive: false,
);
final _trailing = RegExp(r'[. ]+$');

/// Turns a path that came from another device into one that can only land
/// inside the save folder, and that every supported system can store.
String safePath(String fromPeer) {
  final parts = <String>[];
  for (final raw in fromPeer.split(RegExp(r'[/\\]'))) {
    final part = _safePart(raw);
    if (part != null) parts.add(part);
    if (parts.length == 32) break;
  }
  return parts.isEmpty ? 'file' : parts.join('/');
}

String? _safePart(String raw) {
  if (raw.trim().isEmpty || raw == '.' || raw == '..') return null;
  var part = raw.replaceAll(_forbidden, '_').trimLeft();
  part = part.replaceAll(_trailing, '');
  if (part.isEmpty) return '_';
  if (_reserved.hasMatch(part)) part = '_$part';
  return _shorten(part);
}

/// Most file systems allow 255 bytes for one name. Leaves room for a " (12)".
String _shorten(String part) {
  const limit = 240;
  if (utf8.encode(part).length <= limit) return part;
  final dot = part.lastIndexOf('.');
  final ext = dot > 0 && part.length - dot <= 12 ? part.substring(dot) : '';
  final stem = part.substring(0, part.length - ext.length).runes.toList();
  final room = limit - utf8.encode(ext).length;
  var bytes = 0, keep = 0;
  while (keep < stem.length) {
    bytes += utf8.encode(String.fromCharCode(stem[keep])).length;
    if (bytes > room) break;
    keep++;
  }
  return String.fromCharCodes(stem.take(keep)) + ext;
}

/// `photo.jpg` → `photo (1).jpg` and so on, until [taken] says no.
String freeName(String name, bool Function(String) taken) {
  if (!taken(name)) return name;
  final slash = name.lastIndexOf('/');
  final dot = name.lastIndexOf('.');
  final hasExt = dot > slash + 1;
  final stem = hasExt ? name.substring(0, dot) : name;
  final ext = hasExt ? name.substring(dot) : '';
  for (var i = 1; ; i++) {
    final candidate = '$stem ($i)$ext';
    if (!taken(candidate)) return candidate;
  }
}

/// Does [put] with the first free name, and with the next one when the system
/// says that name cannot be used after all.
///
/// Android hides files that another app made, and those an earlier install of
/// this one made. Such a name looks free, and only trying it shows otherwise.
String putFree(
  String name,
  bool Function(String) taken,
  void Function(String) put,
) {
  final refused = <String>{};
  while (true) {
    final candidate = freeName(name, (n) => refused.contains(n) || taken(n));
    try {
      put(candidate);
      return candidate;
    } on FileSystemException catch (e) {
      // Not permitted, no access, already there. A folder we may not write to
      // says the same for every name, so this ends.
      final code = e.osError?.errorCode;
      final mayBeTheName = Platform.isWindows
          ? const {5, 80, 183}.contains(code)
          : const {1, 13, 17}.contains(code);
      if (!mayBeTheName || refused.length >= 20) rethrow;
      refused.add(candidate);
    }
  }
}

/// Decides where each received file will go, once, before anything is written.
/// A folder that already exists gets a new name as a whole, so its contents
/// stay together.
List<String> planPaths(Iterable<String> fromPeer, String folder) {
  bool exists(String relative) =>
      FileSystemEntity.typeSync('$folder/$relative', followLinks: false) !=
      FileSystemEntityType.notFound;
  final tops = <String, String>{};
  // Lower case, because Windows and macOS see A.txt and a.txt as one file.
  final usedTops = <String>{};
  final used = <String>{};
  final result = <String>[];
  for (final raw in fromPeer) {
    final path = safePath(raw);
    final slash = path.indexOf('/');
    if (slash < 0) {
      final name = freeName(
        path,
        (n) =>
            used.contains(n.toLowerCase()) ||
            usedTops.contains(n.toLowerCase()) ||
            exists(n),
      );
      used.add(name.toLowerCase());
      result.add(name);
      continue;
    }
    final top = path.substring(0, slash);
    final newTop = tops[top] ??= () {
      final name = freeName(
        top,
        (n) =>
            used.contains(n.toLowerCase()) ||
            usedTops.contains(n.toLowerCase()) ||
            exists(n),
      );
      usedTops.add(name.toLowerCase());
      return name;
    }();
    final full = freeName(
      newTop + path.substring(slash),
      (n) => used.contains(n.toLowerCase()),
    );
    used.add(full.toLowerCase());
    result.add(full);
  }
  return result;
}

/// Bytes free where [folder] lives, or null when this system cannot say. `df`
/// is the one way that works on Linux, macOS and Android without native code.
Future<int?> freeSpace(String folder) async {
  if (Platform.isWindows || Platform.isIOS) return null;
  try {
    final r = await Process.run('df', ['-Pk', folder]);
    if (r.exitCode != 0) return null;
    final fields = (r.stdout as String)
        .trim()
        .split('\n')
        .last
        .split(RegExp(r'\s+'));
    final percent = fields.lastIndexWhere((f) => f.endsWith('%'));
    final kb = percent > 0 ? int.tryParse(fields[percent - 1]) : null;
    return kb == null ? null : kb * 1024;
  } on ProcessException {
    return null;
  }
}
