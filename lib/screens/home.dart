import 'dart:math';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:karlshare_engine/karlshare_engine.dart';

import '../core/android.dart';
import '../core/ks.dart';
import '../design/cloth.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'choose.dart';
import 'history.dart';
import 'line.dart';
import 'receive.dart';
import 'settings.dart';
import 'transfer.dart';
import 'who.dart';

void open(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  bool _dropping = false;
  late final Ks _ks = context.ks;

  @override
  void initState() {
    super.initState();
    _ks.send(const SetLooking(true));
  }

  @override
  void dispose() {
    _ks.send(const SetLooking(false));
    super.dispose();
  }

  Future<void> _sendTo(PeerView p) async {
    if (p.outdated) return showPeer(context, p);
    final items = await chooseFiles(context, to: p.name);
    if (!mounted || items == null || items.isEmpty) return;
    showParcel(context, _ks.sendFiles(ToPeer(p.id), items));
  }

  Future<void> _send() async {
    final items = await chooseFiles(context);
    if (!mounted || items == null || items.isEmpty) return;
    open(context, Who(items));
  }

  void _dropped(List<String> paths, [PeerView? to]) {
    final items = itemsFound(context, paths);
    if (items.isEmpty) return;
    to == null
        ? open(context, Who(items))
        : showParcel(context, _ks.sendFiles(ToPeer(to.id), items));
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dyes, wide = context.isWide;
    final page = LayoutBuilder(
      builder: (context, box) => ValueListenableBuilder(
        valueListenable: _ks.parcels,
        builder: (context, _, _) => wide
            ? _wide(context, box.maxHeight)
            : _narrow(context, box.maxHeight),
      ),
    );
    return Scaffold(
      backgroundColor: d.field,
      body: Ks.isPhone
          ? page
          : DropTarget(
              onDragEntered: (_) => setState(() => _dropping = true),
              onDragExited: (_) => setState(() => _dropping = false),
              onDragDone: (e) {
                setState(() => _dropping = false);
                _dropped([for (final f in e.files) f.path]);
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  page,
                  IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _dropping ? 1 : 0,
                      duration: const Duration(milliseconds: 160),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: d.primary, width: 4),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _narrow(BuildContext context, double height) {
    final d = context.dyes, safe = MediaQuery.paddingOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    // Leaves the top of what comes below in sight, so it is found.
    final peek = 78 * scale + safe.bottom;
    final wall = height - peek;
    final others = safe.top + 60 + 48 + 92 * scale + 96;
    final live = _Live.count(_ks) * (72 + 22 * scale);
    final page = ConstrainedBox(
      constraints: BoxConstraints(minHeight: max(0, wall)),
      child: IntrinsicHeight(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 4, 8, 0),
                child: _Me(),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 20, 20, 22),
                child: _Headline(),
              ),
              PeerLine(
                onPick: _sendTo,
                onMore: (p) => showPeer(context, p),
                cloth: PeerLine.clothFor(
                  context,
                  min(wall - others - live, height * .5),
                ),
              ),
              const Spacer(),
              const _Live(),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: KsButton(
                        'Send files',
                        height: 64,
                        onPressed: _ready ? _send : null,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: KsButton(
                        'Receive',
                        kind: Kind.tone,
                        onWall: true,
                        height: 64,
                        onPressed: _ready
                            ? () => open(context, const Receive())
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Stack(
      children: [
        CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: page),
            SliverToBoxAdapter(
              child: Container(
                constraints: BoxConstraints(minHeight: peek),
                decoration: BoxDecoration(
                  color: d.surface,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                ),
                padding: EdgeInsets.only(top: 8, bottom: safe.bottom + 12),
                child: const Recent(),
              ),
            ),
            // Keeps the surface going when the screen is taller than its rows.
            SliverFillRemaining(
              hasScrollBody: false,
              child: ColoredBox(color: d.surface),
            ),
          ],
        ),
        // What scrolls up must not run into the clock.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: safe.top,
          child: ColoredBox(color: d.field),
        ),
      ],
    );
  }

  /// Without the engine there is nothing to send with.
  bool get _ready => _ks.fault.value == null;

  Widget _wide(BuildContext context, double height) {
    final d = context.dyes;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(40, 20, 28, 0),
                      child: _Me(),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(40, 28, 40, 32),
                      child: _Headline(),
                    ),
                    PeerLine(
                      onPick: _sendTo,
                      onMore: (p) => showPeer(context, p),
                      onDrop: (p, paths) => _dropped(paths, p),
                      cloth: PeerLine.clothFor(context, height - 400),
                    ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(40, 28, 40, 40),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Drop files on a cloth to send them there, or '
                            'anywhere to choose later.',
                            style: Type.support.copyWith(color: d.onField2),
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              KsButton(
                                'Send files',
                                height: 64,
                                onPressed: _ready ? _send : null,
                              ),
                              KsButton(
                                'Send a folder',
                                kind: Kind.tone,
                                onWall: true,
                                height: 64,
                                onPressed: _ready ? _sendFolder : null,
                              ),
                              KsButton(
                                'Receive from a phone',
                                kind: Kind.tone,
                                onWall: true,
                                height: 64,
                                onPressed: _ready
                                    ? () => open(context, const Receive())
                                    : null,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Container(
          width: 400,
          color: d.surface,
          child: const SingleChildScrollView(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Column(children: [_Live(onWall: false), Recent()]),
          ),
        ),
      ],
    );
  }

  Future<void> _sendFolder() async {
    final items = await chooseFolder();
    if (!mounted || items.isEmpty) return;
    open(context, Who(items));
  }
}

/// Who this device is to others, and the two places that are not home.
class _Me extends StatelessWidget {
  const _Me();

  @override
  Widget build(BuildContext context) {
    final ks = context.ks, d = context.dyes;
    return Row(
      children: [
        Expanded(
          child: ListenableBuilder(
            listenable: Listenable.merge([ks.settings, ks.me]),
            builder: (context, _) => Align(
              alignment: Alignment.centerLeft,
              child: Semantics(
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => open(context, const SettingsPage()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (ks.me.value case final me?)
                          Swatch(me.id, size: 32)
                        else
                          const SizedBox.square(dimension: 32),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                ks.settings.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Type.label.copyWith(color: d.onField),
                              ),
                              Text(
                                ks.settings.visible
                                    ? 'Others can see you'
                                    : 'Hidden from others',
                                style: Type.small.copyWith(color: d.onField2),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        KsIcon(
          Icons.history_rounded,
          'History',
          onPressed: () => open(context, const HistoryPage()),
        ),
        KsIcon(
          Icons.settings_outlined,
          'Settings',
          onPressed: () => open(context, const SettingsPage()),
        ),
      ],
    );
  }
}

/// The state of the search, in as few words as it takes.
class _Headline extends StatelessWidget {
  const _Headline();

  @override
  Widget build(BuildContext context) {
    final ks = context.ks, d = context.dyes, wide = context.isWide;
    return ListenableBuilder(
      listenable: Listenable.merge([ks.peers, ks.wifi, ks.fault, ks.hosted]),
      builder: (context, _) {
        final near = PeerLine.near(ks.peers.value).length;
        final wifi = ks.wifi.value;
        final (
          String title,
          String? help,
          Widget? action,
        ) = ks.fault.value != null
            ? (
                'KarlShare could not start',
                'Another copy may be open. Close it, then try again.',
                KsButton('Try again', height: 44, onPressed: ks.retry),
              )
            : near > 0
            ? (
                near == 1 ? 'One device nearby' : '$near devices nearby',
                null,
                null,
              )
            : !wifi.wifi && ks.hosted.value == null
            ? (
                'Wi-Fi is off',
                null,
                KsButton(
                  'Turn on Wi-Fi',
                  height: 44,
                  onPressed: () => Android.instance.openSettings('wifi'),
                ),
              )
            : !wifi.connected && ks.hosted.value == null
            ? (
                'No Wi-Fi needed',
                'Tap Receive on one phone, and scan it with the other.',
                null,
              )
            : ('Looking around', null, null);
        return Semantics(
          liveRegion: true,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Ease.out,
            layoutBuilder: (now, before) => Stack(
              alignment: Alignment.topLeft,
              children: [...before, ?now],
            ),
            child: Column(
              key: ValueKey(title),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Headline(
                  title,
                  width: MediaQuery.sizeOf(context).width - (wide ? 480 : 40),
                ),
                if (help != null) ...[
                  const SizedBox(height: 8),
                  Text(help, style: Type.support.copyWith(color: d.onField2)),
                ],
                if (action != null) ...[const SizedBox(height: 12), action],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Transfers that are not over, with their own small cloth.
class _Live extends StatelessWidget {
  const _Live({this.onWall = true});
  final bool onWall;

  static bool _belongs(Parcel p) =>
      !p.view.state.isFinal &&
      // One that failed before anything happened is not worth keeping in view.
      (p.view.state != TransferState.failed || p.view.doneBytes > 0);

  /// How many rows it takes now. The rest are one tap away, in turn.
  static int count(Ks ks) => min(2, ks.parcels.value.where(_belongs).length);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: context.ks.parcels,
    builder: (context, all, _) {
      // Whoever waits for an answer comes first.
      final live = all.where(_belongs).toList()
        ..sort((a, b) => (a.needsAnswer ? 0 : 1) - (b.needsAnswer ? 0 : 1));
      return AnimatedSize(
        duration: const Duration(milliseconds: 240),
        curve: Ease.out,
        alignment: Alignment.topCenter,
        child: Column(
          children: [for (final p in live.take(2)) _LiveRow(p, onWall)],
        ),
      );
    },
  );
}

class _LiveRow extends StatelessWidget {
  const _LiveRow(this.parcel, this.onWall);
  final Parcel parcel;
  final bool onWall;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    return ListenableBuilder(
      listenable: parcel,
      builder: (context, _) {
        final v = parcel.view;
        final asks = parcel.needsAnswer;
        final ink = asks ? Dyes.onThread : d.ink;
        final me = context.ks.me.value?.id ?? '';
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Press(
            child: Material(
              color: asks
                  ? Dyes.thread
                  : onWall
                  ? d.fieldRaised
                  : d.sunk,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => showParcel(context, parcel),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${v.outgoing ? 'To' : 'From'} ${v.peerName}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Type.label.copyWith(color: ink),
                                ),
                                Text(
                                  shortState(v),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Type.support.copyWith(
                                    color: asks ? ink : d.ink2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: ink),
                        ],
                      ),
                    ),
                    if (!asks)
                      SizedBox(
                        height: 14,
                        child: Cloth(
                          id: v.outgoing ? me : v.peerId,
                          picture: v.picture,
                          strips: 1,
                          resting: v.state != TransferState.active,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The last few transfers.
class Recent extends StatelessWidget {
  const Recent({super.key});

  @override
  Widget build(BuildContext context) {
    final history = context.ks.history, d = context.dyes;
    return ListenableBuilder(
      listenable: history,
      builder: (context, _) {
        final last = history.all.take(4).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 8, 4),
              child: SizedBox(
                height: 48,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        last.isEmpty ? 'Nothing sent yet' : 'Recent',
                        style: Type.title,
                      ),
                    ),
                    if (last.isNotEmpty)
                      KsButton(
                        'See all',
                        kind: Kind.plain,
                        height: 40,
                        onPressed: () => open(context, const HistoryPage()),
                      ),
                  ],
                ),
              ),
            ),
            if (last.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Text(
                  'What you send and receive is listed here, on this device '
                  'only.',
                  style: Type.support.copyWith(color: d.ink2),
                ),
              )
            else
              for (final p in last) PastRow(p),
          ],
        );
      },
    );
  }
}
