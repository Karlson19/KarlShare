import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:karlshare_engine/karlshare_engine.dart';

import '../core/ks.dart';
import '../core/open.dart';
import '../core/words.dart';
import '../design/cloth.dart';
import '../design/hanging.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'choose.dart';
import 'door.dart';
import 'scan.dart';
import 'who.dart' show askForAddress;

/// Shows a transfer, unless it is on screen already.
void showParcel(BuildContext context, Parcel p, {bool replace = false}) {
  if (_TransferPageState._open.contains(p.id)) return;
  p.shown = true;
  final page = MaterialPageRoute<void>(builder: (_) => TransferPage(p));
  final navigator = Navigator.of(context);
  replace ? navigator.pushReplacement(page) : navigator.push(page);
}

/// A transfer in half a line, for lists.
String shortState(TransferView v) => switch (v.state) {
  TransferState.connecting => 'Connecting',
  TransferState.confirming =>
    v.outgoing ? 'Compare the six digits' : 'They are comparing the digits',
  TransferState.waiting => 'Waiting for their answer',
  TransferState.asking =>
    '${count(v.fileCount, 'file')}, ${sizeText(v.totalBytes)}. Accept?',
  TransferState.active =>
    '${(v.progress * 100).floor()}%, ${leftText(v.secondsLeft).toLowerCase()}',
  TransferState.paused => 'Paused at ${(v.progress * 100).floor()}%',
  TransferState.reconnecting => 'Finding them again',
  TransferState.interrupted ||
  TransferState.failed => 'Stopped at ${(v.progress * 100).floor()}%',
  TransferState.completed => v.outgoing ? 'Sent' : 'Received',
  TransferState.declined => 'Declined',
  TransferState.cancelled => 'Cancelled',
};

class TransferPage extends StatefulWidget {
  const TransferPage(this.parcel, {super.key});
  final Parcel parcel;

  @override
  State<TransferPage> createState() => _TransferPageState();
}

class _TransferPageState extends State<TransferPage> {
  static final Set<String> _open = {};

  late final Ks _ks = context.ks;
  Parcel get _p => widget.parcel;
  TransferState? _last;
  bool _always = false;

  @override
  void initState() {
    super.initState();
    _open.add(_p.id);
    _last = _p.view.state;
    _p.addListener(_onChange);
  }

  @override
  void dispose() {
    _p.removeListener(_onChange);
    _open.remove(_p.id);
    final v = _p.view;
    // One that stopped half way waits at home, to be carried on.
    // The page keeps saying what each browser took, for as long as it is open.
    final onPage = v.viaBrowser && v.outgoing && _ks.door.value != null;
    if ((v.state.isFinal || v.doneBytes == 0) && !onPage) _ks.dismiss(_p);
    _ks.tidy();
    super.dispose();
  }

  void _onChange() {
    final now = _p.view.state;
    if (now == _last) return;
    _last = now;
    switch (now) {
      case TransferState.completed:
        HapticFeedback.heavyImpact();
      case TransferState.asking || TransferState.confirming:
        HapticFeedback.mediumImpact();
      case TransferState.failed || TransferState.interrupted:
        HapticFeedback.vibrate();
      default:
    }
  }

  void _close() => Navigator.maybePop(context);

  Future<void> _cancel() async {
    final v = _p.view;
    if (v.doneBytes > 0) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(v.outgoing ? 'Stop sending?' : 'Stop receiving?'),
          content: const Text(
            'Finished files are kept. The one in the middle is thrown away and '
            'would start again.',
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          actions: [
            KsButton(
              'Keep going',
              kind: Kind.plain,
              height: 48,
              onPressed: () => Navigator.pop(context, false),
            ),
            KsButton(
              'Stop',
              height: 48,
              onPressed: () => Navigator.pop(context, true),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    _ks.send(Cancel(_p.id));
    if (mounted) _close();
  }

  Future<void> _sendBack() async {
    final v = _p.view;
    final items = await chooseFiles(context, to: v.peerName);
    if (!mounted || items == null || items.isEmpty) return;
    if (v.viaBrowser) return openDoor(context, items);
    showParcel(context, _ks.sendFiles(ToPeer(v.peerId), items), replace: true);
  }

  /// The same files, to the device whose code is read or whose address is typed.
  Future<void> _reachInstead() async {
    final target = await (canScan
        ? scanForTarget(context)
        : askForAddress(context));
    if (!mounted || target == null) return;
    showParcel(context, _ks.sendFiles(target, _p.sources!), replace: true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_p, _ks.me]),
    builder: (context, _) {
      final d = context.dyes, wide = context.isWide;
      final v = _p.view;
      final busy = v.state.isLive || _p.needsAnswer;
      final main = _Stage(
        parcel: _p,
        me: _ks.me.value?.id ?? '',
        always: _always,
        onAlways: (x) => setState(() => _always = x),
        actions: _actions(v),
      );
      final showFiles = v.state != TransferState.confirming;
      final bar = wallBar(
        context,
        back: busy ? Icons.keyboard_arrow_down_rounded : Icons.close_rounded,
        tip: busy ? 'Leave it running' : 'Close',
      );
      return Scaffold(
        backgroundColor: d.field,
        appBar: wide ? null : bar,
        body: wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        bar,
                        Expanded(
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.only(bottom: 40),
                              child: main,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // There from the start, so that nothing jumps later.
                  Container(
                    width: 400,
                    color: d.surface,
                    child: showFiles
                        ? CustomScrollView(slivers: _files(context, v))
                        : Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('First, the digits', style: Type.title),
                                const SizedBox(height: 8),
                                Text(
                                  'The files are listed here once both of you '
                                  'know who is on the other end.',
                                  style: Type.support.copyWith(color: d.ink2),
                                ),
                              ],
                            ),
                          ),
                  ),
                ],
              )
            : UnderBars(
                bottom: showFiles ? d.surface : d.field,
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: main),
                    if (showFiles)
                      DecoratedSliver(
                        decoration: BoxDecoration(
                          color: d.surface,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(24),
                          ),
                        ),
                        sliver: SliverMainAxisGroup(
                          slivers: _files(context, v),
                        ),
                      ),
                    if (showFiles)
                      // Keeps the surface going to the bottom of the screen.
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: ColoredBox(color: d.surface),
                      ),
                  ],
                ),
              ),
      );
    },
  );

  List<Widget> _files(BuildContext context, TransferView v) {
    final n = _p.files.length;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
          child: Text(
            v.doneFiles > 0 && !v.state.isFinal
                ? '${v.doneFiles} of ${count(n, 'file')}'
                : count(n, 'file'),
            style: Type.title,
          ),
        ),
      ),
      SliverList.builder(
        itemCount: n,
        itemBuilder: (context, i) => _FileRow(_p, i),
      ),
      SliverToBoxAdapter(
        child: SizedBox(height: 20 + MediaQuery.paddingOf(context).bottom),
      ),
    ];
  }

  List<Widget> _actions(TransferView v) {
    final id = _p.id;
    KsButton tone(String text, VoidCallback onPressed) =>
        KsButton(text, kind: Kind.tone, onWall: true, onPressed: onPressed);
    switch (v.state) {
      case TransferState.confirming when v.outgoing:
        return [
          KsButton(
            'They match',
            kind: Kind.ask,
            onPressed: () => _ks.send(ConfirmCode(id, matches: true)),
          ),
          tone('They differ', () => _ks.send(ConfirmCode(id, matches: false))),
        ];
      case TransferState.asking:
        return [
          KsButton(
            v.problem == null ? 'Accept' : 'Try again',
            kind: Kind.ask,
            onPressed: () => _ks.accept(_p, always: _always),
          ),
          tone('Decline', () {
            _ks.send(Decline(id));
            _close();
          }),
        ];
      case TransferState.active || TransferState.reconnecting:
        return [
          if (v.state == TransferState.active)
            KsButton('Pause', onPressed: () => _ks.send(Pause(id))),
          tone('Stop', _cancel),
        ];
      case TransferState.paused:
        return [
          if (!v.pausedByPeer)
            KsButton('Carry on', onPressed: () => _ks.send(Resume(id))),
          tone('Stop', _cancel),
        ];
      case TransferState.connecting ||
          TransferState.waiting ||
          TransferState.confirming:
        return [tone('Cancel', _cancel)];
      case TransferState.interrupted || TransferState.failed:
        final retry = v.problem == null || _trouble(v).retry;
        return [
          if (retry)
            KsButton(
              v.doneBytes > 0 ? 'Carry on' : 'Try again',
              onPressed: () => _ks.send(Resume(id)),
            ),
          if (v.doneBytes > 0)
            tone('Stop', _cancel)
          else if (v.outgoing && _p.sources != null)
            tone(canScan ? 'Scan its code' : 'Type its address', _reachInstead)
          else
            tone('Close', _close),
        ];
      case TransferState.completed:
        final first = _p.savedAs.values.firstOrNull;
        return [
          if (!v.outgoing && first != null && canShowInFolder)
            KsButton('Show in folder', onPressed: () => showInFolder(first))
          else if (!v.outgoing && first != null && _p.savedAs.length == 1)
            KsButton('Open', onPressed: () => _openFile(first)),
          tone(v.outgoing ? 'Send more' : 'Send back', _sendBack),
          if (v.outgoing || (!canShowInFolder && _p.savedAs.length != 1))
            KsButton('Done', onPressed: _close),
        ];
      case TransferState.declined || TransferState.cancelled:
        return [KsButton('Close', onPressed: _close)];
    }
  }

  Future<void> _openFile(String path) async {
    if (!await openFile(path) && mounted) {
      say(context, 'Nothing on this device opens that file.');
    }
  }
}

Trouble _trouble(TransferView v) => Trouble.of(
  v.problem ?? Problem.connectionLost,
  peer: v.peerName,
  outgoing: v.outgoing,
  detail: v.detail,
);

/// The cloth, and what is happening to it.
class _Stage extends StatelessWidget {
  const _Stage({
    required this.parcel,
    required this.me,
    required this.always,
    required this.onAlways,
    required this.actions,
  });

  final Parcel parcel;
  final String me;
  final bool always;
  final ValueChanged<bool> onAlways;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final v = parcel.view, wide = context.isWide;
    final edge = wide ? 40.0 : 20.0;
    final screen = MediaQuery.sizeOf(context).height;
    final hangs =
        v.state == TransferState.asking || v.state == TransferState.confirming;
    final tall = (screen * (wide ? .46 : .31)).clamp(170.0, 460.0);

    final buttons = Padding(
      padding: EdgeInsets.fromLTRB(edge, 24, edge, 28),
      child: wide
          ? Wrap(spacing: 10, runSpacing: 10, children: actions)
          : Row(
              children: [
                for (final (i, a) in actions.indexed) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(child: a),
                ],
              ],
            ),
    );
    final Widget stage;
    if (hangs && wide) {
      // Tall enough to be the thing in the room, with the question beside it.
      stage = LayoutBuilder(
        builder: (context, box) => Column(
          children: [
            const SizedBox(height: 24),
            const Rod(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 40),
                  child: _hanging(
                    (box.maxWidth * .4).clamp(260, 460),
                    (screen * .64).clamp(320, 680),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(40, 72, 40, 0),
                        child: _words(context),
                      ),
                      buttons,
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    } else if (hangs) {
      stage = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Rod(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _hanging(MediaQuery.sizeOf(context).width - 40, tall),
          ),
          const SizedBox(height: 28),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _words(context),
          ),
          buttons,
        ],
      );
    } else {
      stage = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(edge, 4, edge, 20),
            child: _words(context),
          ),
          SizedBox(height: tall, width: double.infinity, child: _loom(context)),
          if (_numbers(context) case final numbers?)
            Padding(
              padding: EdgeInsets.fromLTRB(edge, 22, edge, 0),
              child: numbers,
            ),
          buttons,
        ],
      );
    }
    // Accepting takes the cloth from the rod to the loom.
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      switchInCurve: Ease.out,
      layoutBuilder: (now, before) =>
          Stack(alignment: Alignment.topLeft, children: [...before, ?now]),
      child: KeyedSubtree(key: ValueKey(hangs), child: stage),
    );
  }

  Widget _loom(BuildContext context) {
    final v = parcel.view;
    final searching = switch (v.state) {
      TransferState.connecting ||
      TransferState.waiting ||
      TransferState.reconnecting => true,
      _ => false,
    };
    return Semantics(
      label: '${(v.progress * 100).floor()} percent has arrived',
      child: Cloth(
        // The cloth of whoever the files come from, on both screens.
        id: v.outgoing ? me : v.peerId,
        picture: v.picture ?? _none,
        strips: context.isWide ? 4 : 5,
        searching: searching,
        resting:
            !searching &&
            v.state != TransferState.active &&
            v.state != TransferState.completed,
        finished: v.state == TransferState.completed && v.skippedFiles == 0,
      ),
    );
  }

  static final _none = Uint8List(pictureCells);

  Widget _hanging(double width, double height) => ExcludeSemantics(
    child: HangingCloth(parcel.view.peerId, width: width, height: height),
  );

  Widget _words(BuildContext context) {
    final v = parcel.view, d = context.dyes;
    final who = v.peerName.isEmpty ? 'the other device' : v.peerName;
    final under = Type.body.copyWith(color: d.onField2);
    final files = '${count(v.fileCount, 'file')}, ${sizeText(v.totalBytes)}';

    final (String title, String? more) = switch (v.state) {
      TransferState.connecting => (
        'Reaching $who',
        'This can take a few seconds.',
      ),
      TransferState.confirming when v.outgoing => (
        'Same digits on both screens?',
        'You and $who have not met before. If the digits are the same, nobody '
            'is standing between you.',
      ),
      TransferState.confirming => (
        who,
        'wants to send you something. They are comparing these digits with '
            'theirs.',
      ),
      TransferState.waiting => (
        'Waiting for $who',
        v.code == null
            ? 'They have to accept first.'
            : 'They have to accept first. Both screens show ${codeText(v.code!)}.',
      ),
      TransferState.asking => (who, 'wants to send you $files.'),
      TransferState.active || TransferState.paused => (
        v.outgoing ? 'Sending to $who' : 'Receiving from $who',
        null,
      ),
      TransferState.reconnecting => (
        'Finding $who again',
        v.viaBrowser
            ? 'Its page is closed or asleep. Wake it, or scan the code again. '
                  'What has arrived is kept.'
            : 'The connection dropped. What has arrived is kept.',
      ),
      TransferState.interrupted ||
      TransferState.failed => (_trouble(v).title, _trouble(v).help),
      TransferState.completed => (
        v.skippedFiles > 0
            ? '${v.doneFiles} of ${v.fileCount} arrived'
            : v.outgoing
            ? 'Sent'
            : 'Received',
        _took(v, who),
      ),
      TransferState.declined => (
        v.outgoing ? '$who said no' : 'You said no',
        'Nothing was sent.',
      ),
      TransferState.cancelled => (
        v.problem == Problem.codeMismatch
            ? _trouble(v).title
            : v.problem == Problem.connectionLost
            ? '$who went away'
            : 'Stopped',
        v.problem == Problem.codeMismatch
            ? _trouble(v).help
            : v.doneFiles > 0
            ? '${count(v.doneFiles, 'file')} arrived before it stopped.'
            : 'Nothing was kept.',
      ),
    };
    final code = switch (v.state) {
      TransferState.confirming || TransferState.asking => v.code,
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(liveRegion: true, child: Headline(title)),
        if (more != null) ...[
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Text(more, style: under),
          ),
        ],
        if (code != null) ...[
          const SizedBox(height: 18),
          Semantics(
            label: code.split('').join(' '),
            excludeSemantics: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                codeText(code),
                style: Type.giant.copyWith(color: d.onField, letterSpacing: 1),
              ),
            ),
          ),
          if (v.state == TransferState.asking) ...[
            const SizedBox(height: 8),
            Text(
              'Accept only if their screen shows the same digits.',
              style: Type.support.copyWith(color: d.onField2),
            ),
          ],
        ],
        if (v.state == TransferState.asking) ...[
          if (v.problem != null) ...[
            const SizedBox(height: 16),
            Text(
              '${_trouble(v).title}. ${_trouble(v).help}',
              style: Type.label.copyWith(color: d.fail),
            ),
          ],
          const SizedBox(height: 10),
          // The box lines up with the words above it.
          Transform.translate(
            offset: const Offset(-13, 0),
            child: MergeSemantics(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onAlways(!always),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      value: always,
                      onChanged: (x) => onAlways(x ?? false),
                    ),
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Text(
                          'Accept from this device without asking',
                          style: Type.support.copyWith(color: d.onField),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  static String _took(TransferView v, String who) {
    final speed = v.averageSpeed;
    final what = '${sizeText(v.doneBytes)} ${v.outgoing ? 'to' : 'from'} $who';
    final left = v.skippedFiles == 0
        ? ''
        : ' ${count(v.skippedFiles, 'file was', 'files were')} left out.';
    if (speed <= 0 || v.doneBytes < 1e6) return '$what.$left';
    return '$what in ${tookText(v.doneBytes / speed)}, at '
        '${speedText(speed)}.$left';
  }

  /// How far, how fast, how long.
  Widget? _numbers(BuildContext context) {
    final v = parcel.view, d = context.dyes;
    final moving = v.state == TransferState.active;
    final shown =
        moving ||
        v.state == TransferState.paused ||
        v.state == TransferState.reconnecting ||
        ((v.state == TransferState.failed ||
                v.state == TransferState.interrupted) &&
            v.doneBytes > 0);
    if (!shown) return null;
    final (String first, String second) = switch (v.state) {
      TransferState.active when v.speed <= 0 => (
        'Starting',
        leftText(v.secondsLeft),
      ),
      // The average is running out: nothing has come for a few seconds.
      TransferState.active when v.speed < 1024 => (
        'No signal',
        'Waiting for ${v.peerName}',
      ),
      TransferState.active => (speedText(v.speed), leftText(v.secondsLeft)),
      TransferState.paused => (
        'Paused',
        v.pausedByPeer ? 'by ${v.peerName}' : 'by you',
      ),
      _ => (partText(v.doneBytes, v.totalBytes), 'has arrived'),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          '${(v.progress * 100).floor()}%',
          style: Type.giant.copyWith(color: d.onField),
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    first,
                    maxLines: 1,
                    style: Type.title.copyWith(color: d.onField),
                  ),
                ),
                Text(
                  second,
                  style: Type.support.copyWith(color: d.onField2),
                  textAlign: TextAlign.end,
                ),
                if (moving || v.state == TransferState.paused)
                  Text(
                    partText(v.doneBytes, v.totalBytes),
                    style: Type.support.copyWith(color: d.onField2),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow(this.parcel, this.index);
  final Parcel parcel;
  final int index;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    final f = parcel.files[index];
    final status = parcel.status[index];
    final saved = parcel.savedAs[index];
    final slash = f.path.lastIndexOf('/');
    final name = f.path.substring(slash + 1);
    final folder = slash < 0 ? '' : ' in ${f.path.substring(0, slash)}';
    final source = parcel.view.outgoing ? _source(index) : saved;
    return KsRow(
      leading: FilePicture(name: name, path: source),
      title: name,
      titleColor: status == FileStatus.skipped ? d.ink2 : null,
      support: status == FileStatus.skipped
          ? skippedText(parcel.problems[index])
          : f.size < 0
          ? 'Reading its size'
          : '${sizeText(f.size)}$folder',
      trailing: switch (status) {
        FileStatus.done => Icon(
          Icons.check_rounded,
          color: d.done,
          semanticLabel: 'Arrived',
        ),
        FileStatus.moving when f.size > 0 && !parcel.view.state.isFinal => Text(
          '${(parcel.done[index] / f.size * 100).floor()}%',
          style: Type.label.copyWith(color: d.ink2),
        ),
        FileStatus.skipped => Icon(
          Icons.remove_circle_outline_rounded,
          color: d.fail,
          semanticLabel: 'Left out',
        ),
        _ => null,
      },
      onTap: saved == null
          ? null
          : () async {
              if (!await openFile(saved) && context.mounted) {
                say(context, 'Nothing on this device opens that file.');
              }
            },
    );
  }

  /// A path to show a small picture from, when the file is one we can read.
  String? _source(int i) {
    final s = parcel.sources;
    // Folders are opened up on the way, so then the numbers do not match.
    if (s == null || s.length != parcel.files.length || s[i].isUri) return null;
    return s[i].location;
  }
}

/// The picture itself for photos, an icon for everything else.
class FilePicture extends StatelessWidget {
  const FilePicture({super.key, required this.name, this.path});
  final String name;
  final String? path;

  static const _shown = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'};

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    final glyph = Icon(glyphFor(name), color: d.ink2);
    final end = name.split('.').last.toLowerCase();
    return Container(
      width: 44,
      height: 44,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: d.sunk,
        borderRadius: BorderRadius.circular(12),
      ),
      child: path == null || !_shown.contains(end)
          ? glyph
          : Stack(
              fit: StackFit.expand,
              children: [
                glyph,
                Image.file(
                  File(path!),
                  fit: BoxFit.cover,
                  cacheWidth: 132,
                  errorBuilder: (_, _, _) => const SizedBox(),
                ),
              ],
            ),
    );
  }
}
