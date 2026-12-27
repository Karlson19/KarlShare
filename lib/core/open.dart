import 'dart:io';

import 'package:open_filex/open_filex.dart';

import 'android.dart';
import 'ks.dart';

/// Opens a received file with whatever the device uses for it. False when
/// nothing here can, or the file is gone.
Future<bool> openFile(String path) async {
  if (Platform.isAndroid && path.toLowerCase().endsWith('.apk')) {
    // An app that came in pieces is installed from all of them together.
    final folder = File(path).parent;
    final alone = folder.path.endsWith('/KarlShare');
    final all = alone
        ? [path]
        : [
            for (final f in folder.listSync())
              if (f.path.toLowerCase().endsWith('.apk')) f.path,
          ];
    return Android.instance.install(all);
  }
  if (!File(path).existsSync()) return false;
  if (Platform.isLinux) return _run('xdg-open', [path]);
  return (await OpenFilex.open(path)).type == ResultType.done;
}

/// Shows a file in the file manager, on a computer.
Future<bool> showInFolder(String path) {
  if (Platform.isMacOS) return _run('open', ['-R', path]);
  if (Platform.isWindows) return _run('explorer.exe', ['/select,$path']);
  return _run('xdg-open', [File(path).parent.path]);
}

Future<bool> _run(String program, List<String> arguments) async {
  try {
    await Process.start(program, arguments, mode: ProcessStartMode.detached);
    return true;
  } on ProcessException {
    return false;
  }
}

bool get canShowInFolder => !Ks.isPhone;
