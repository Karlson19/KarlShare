/// The part of KarlShare that finds devices, proves who they are and moves
/// files. Pure Dart: the same code runs in the app on every platform, in the
/// tests and in the `ks` command-line tool. See docs/PROTOCOL.md.
library;

export 'src/engine.dart' show EngineConfig;
export 'src/host.dart';
export 'src/invite.dart' show Invite, parseAddress;
export 'src/link.dart' show cleanName;
export 'src/model.dart';
export 'src/paths.dart' show freeSpace;
