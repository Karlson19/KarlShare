import 'dart:async';
import 'dart:io';

import 'package:karlshare_engine/karlshare_engine.dart';

const _usage = '''
KarlShare on the command line. The same engine as the app, without the screens.

  ks receive [options]                 wait for files
  ks send <where> <file or folder>...  send files
  ks nearby [options]                  list devices for 6 seconds
  ks web [file or folder]...           open the page for phones without KarlShare

<where> is an address (192.168.1.20 or 192.168.1.20:8988), a karlshare:// link
from a QR code, or the start of a nearby device's id.

  --to <folder>       where received files go         (default: current folder)
  --state <folder>    where this device's key lives  (default: ~/.karlshare-cli)
  --name <name>       what other devices see
  --port <n>          control port; data uses the next one   (default: 8988)
  --workers <n>       data isolates                             (default: 4)
  --yes               accept everything and trust the six digits unseen.
                      For tests on your own network only.
  --once              leave after one transfer
  --page <folder>     the files of the page     (default: this repository's)
  --app <file>        hand over this app. Enter takes it into the hand
  --chacha            pretend this processor has no AES
''';

Future<void> main(List<String> args) async {
  final options = <String, String>{};
  final words = <String>[];
  const flags = {'--yes', '--once', '--chacha', '--help'};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (flags.contains(a)) {
      options[a] = '';
    } else if (a.startsWith('--') && i + 1 < args.length) {
      options[a] = args[++i];
    } else {
      words.add(a);
    }
  }
  final command = words.firstOrNull;
  if (options.containsKey('--help') ||
      !{'receive', 'send', 'nearby', 'web'}.contains(command) ||
      (command == 'send' && words.length < 3)) {
    stdout.write(_usage);
    exit(command == null ? 0 : 64);
  }
  exit(await _Cli(command!, words.skip(1).toList(), options).run());
}

class _Cli {
  _Cli(this.command, this.words, this.options);

  final String command;
  final List<String> words;
  final Map<String, String> options;
  late final EngineHost host;
  final _exit = Completer<int>();
  final Set<String> _asked = {};
  final Map<String, TransferState> _last = {};
  List<PeerView> _peers = const [];
  int _peakRss = 0;

  bool get yes => options.containsKey('--yes');

  Future<int> run() async {
    final port = int.parse(options['--port'] ?? '$controlPort');
    final home = Platform.environment['HOME'] ?? '.';
    host = await EngineHost.start(
      EngineConfig(
        supportFolder: options['--state'] ?? '$home/.karlshare-cli',
        saveFolder: Directory(options['--to'] ?? '.').absolute.path,
        name: options['--name'] ?? Platform.localHostname,
        os: Platform.operatingSystem,
        controlPort: port,
        dataPort: port == 0 ? 0 : port + 1,
        workers: int.parse(options['--workers'] ?? '4'),
        preferChaCha: options.containsKey('--chacha'),
      ),
    );
    host.events.listen(_onEvent);
    ProcessSignal.sigint.watch().listen((_) => _exit.complete(130));
    Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (ProcessInfo.currentRss > _peakRss) _peakRss = ProcessInfo.currentRss;
    });
    switch (command) {
      case 'nearby':
        host.send(const SetLooking(true));
        await Future<void>.delayed(const Duration(seconds: 6));
        for (final p in _peers.where((p) => p.nearby)) {
          print(
            '${p.id.substring(0, 12)}  ${p.name} (${p.os})  ${p.addresses}',
          );
        }
        _exit.complete(0);
      case 'receive':
        // Like the app's first screen: asking around also makes this device's
        // own firewall let the answers in.
        host
          ..send(const SetLooking(true))
          ..send(const CreateInvite());
      case 'send':
        await _send();
      case 'web':
        final app = options['--app'];
        host.send(
          OpenDoor(
            items: _items(words),
            page: _page(),
            app: app == null ? null : _items([app]).single,
            isGift: app != null,
          ),
        );
        if (app != null) {
          // Each empty line takes it into the hand, or puts it back.
          var held = false;
          stdin.listen((_) => host.send(HoldInHand(held = !held)));
        }
    }
    final code = await _exit.future;
    await host.stop();
    return code;
  }

  Future<void> _send() async {
    final where = words.first;
    final Target target;
    if (where.startsWith('karlshare://')) {
      target = ToInvite(where);
    } else if (parseAddress(where) != null) {
      target = ToAddress(where);
    } else {
      host.send(const SetLooking(true));
      PeerView? found;
      for (var i = 0; i < 100 && found == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        found = _peers.where((p) => p.id.startsWith(where)).firstOrNull;
      }
      if (found == null) {
        stderr.writeln('No nearby device starts with "$where".');
        return _exit.complete(2);
      }
      target = ToPeer(found.id);
    }
    host.send(Send(newTransferId(), target, _items(words.skip(1))));
  }

  List<SourceItem> _items(Iterable<String> words) => [
    for (final w in words)
      SourceItem(
        location: FileSystemEntity.isDirectorySync(w)
            ? Directory(w).absolute.path
            : File(w).absolute.path,
        name: w.split('/').lastWhere((p) => p.isNotEmpty),
      ),
  ];

  Map<String, PageFile> _page() {
    final folder =
        options['--page'] ??
        Platform.script.resolve('../../../assets/web').toFilePath();
    const types = {
      'html': 'text/html; charset=utf-8',
      'css': 'text/css; charset=utf-8',
      'js': 'text/javascript; charset=utf-8',
      'ttf': 'font/ttf',
      'png': 'image/png',
    };
    return {
      for (final f in [
        ...Directory(folder).listSync().whereType<File>(),
        File('$folder/../fonts/Onest.ttf'),
      ])
        f.uri.pathSegments.last.replaceFirst('Onest', 'onest'): PageFile(
          types[f.path.split('.').last] ?? 'application/octet-stream',
          f.readAsBytesSync(),
        ),
    };
  }

  void _onEvent(EngineEvent e) {
    switch (e) {
      case EngineReady():
        print(
          'ready ${e.id.substring(0, 12)} on ${e.addresses.join(', ')}'
          ' ports ${e.controlPort}/${e.dataPort}',
        );
      case InviteChanged():
        if (e.link != null) print('link ${e.link}');
      case PeersChanged():
        _peers = e.peers;
      case TransferChanged():
        _onTransfer(e.view);
      case DoorChanged():
        final d = e.door;
        if (d == null) return print('page closed');
        print(
          'page ${d.link}  digits ${d.digits}  ${d.fileCount} files  '
          '${d.guests.where((g) => g.here).map((g) => g.name).join(', ')}',
        );
      case WantPicture():
        // The command line cannot draw: small pictures as they are.
        final f = File(e.item.location);
        final small = f.lengthSync() < 3 << 20 && !e.item.name.endsWith('mp4');
        host.send(PictureReady(e.request, small ? f.readAsBytesSync() : null));
      case EngineFault():
        stderr.writeln('fault: ${e.detail}');
      default:
        break;
    }
  }

  Future<void> _onTransfer(TransferView t) async {
    if (_last[t.id] != t.state) {
      _last[t.id] = t.state;
      print(
        '${t.outgoing ? 'to' : 'from'} ${t.peerName}: ${t.state.name}'
        '${t.problem == null ? '' : ' (${t.problem!.name} ${t.detail ?? ''})'}'
        '${t.code == null ? '' : '  code ${t.code}'}',
      );
    } else if (t.state == TransferState.active && stdout.hasTerminal) {
      stdout.write(
        '\r${(t.progress * 100).toStringAsFixed(1)}%  '
        '${(t.speed / 1e6).toStringAsFixed(1)} MB/s   ',
      );
    }
    switch (t.state) {
      case TransferState.confirming when t.outgoing && _asked.add(t.id):
        host.send(
          ConfirmCode(t.id, matches: yes || _ask('Same digits there?')),
        );
      case TransferState.asking when _asked.add(t.id):
        yes ||
                _ask(
                  'Accept ${t.fileCount} files, '
                  '${(t.totalBytes / 1e6).toStringAsFixed(1)} MB?',
                )
            ? host.send(Accept(t.id))
            : host.send(Decline(t.id));
      case TransferState.completed ||
          TransferState.failed ||
          TransferState.declined ||
          TransferState.cancelled:
        print(
          '${t.doneFiles}/${t.fileCount} files, ${t.doneBytes} bytes, '
          '${(t.averageSpeed / 1e6).toStringAsFixed(1)} MB/s average, '
          '${t.skippedFiles} skipped, '
          'peak memory ${_peakRss >> 20} MB',
        );
        if ((command == 'send' || options.containsKey('--once')) &&
            !_exit.isCompleted) {
          _exit.complete(t.state == TransferState.completed ? 0 : 1);
        }
      default:
        break;
    }
  }

  bool _ask(String question) {
    stdout.write('$question [y/N] ');
    return stdin.readLineSync()?.toLowerCase() == 'y';
  }
}
