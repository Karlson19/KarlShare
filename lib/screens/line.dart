import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:karlshare_engine/karlshare_engine.dart';

import '../core/ks.dart';
import '../core/words.dart';
import '../design/hanging.dart';
import '../design/parts.dart';
import '../design/theme.dart';

/// Everyone nearby, each as their own cloth on one rod. New ones drop in, and
/// pulling the line makes them swing.
class PeerLine extends StatefulWidget {
  const PeerLine({
    super.key,
    required this.onPick,
    this.onMore,
    this.onDrop,
    required this.cloth,
  });

  final void Function(PeerView) onPick;
  final void Function(PeerView)? onMore;

  /// Files let go over one of the cloths, on a desktop.
  final void Function(PeerView, List<String> paths)? onDrop;
  final Size cloth;

  /// The rod, the cloth, and two lines of words.
  static double heightFor(BuildContext context, double cloth) =>
      cloth + 34 + MediaQuery.textScalerOf(context).scale(44);

  /// A cloth for the [room] there is, in the proportions of a real one.
  static Size clothFor(BuildContext context, double room) {
    final height = (room - heightFor(context, 0)).clamp(130.0, 420.0);
    return Size((height * .56).clamp(112.0, 230.0), height);
  }

  /// Devices to show: near enough to send to now.
  static List<PeerView> near(List<PeerView> all) => [
    for (final p in all)
      if (p.nearby || p.linked) p,
  ];

  @override
  State<PeerLine> createState() => _PeerLineState();
}

class _PeerLineState extends State<PeerLine> {
  final _scroll = ScrollController();
  final _sway = ValueNotifier(0.0);
  double _at = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final v = _scroll.offset - _at;
      _at = _scroll.offset;
      // Tell them even when the speed is the same as before.
      _sway.value = _sway.value == v ? v + .001 : v;
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _sway.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final height = PeerLine.heightFor(context, widget.cloth.height) - 5;
    return SizedBox(
      width: double.infinity,
      child: Stack(
        children: [
          const Positioned(top: 0, left: 0, right: 0, child: Rod()),
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: ListenableBuilder(
              listenable: Listenable.merge([ks.peers, ks.me, ks.fault]),
              builder: (context, _) {
                final near = PeerLine.near(ks.peers.value);
                return AnimatedSwitcher(
                  duration: const Duration(milliseconds: 240),
                  switchInCurve: Ease.out,
                  child: near.isEmpty
                      // With large letters the words need more than the cloth.
                      ? ConstrainedBox(
                          key: const ValueKey('alone'),
                          constraints: BoxConstraints(minHeight: height),
                          child: _alone(context, ks.me.value?.id),
                        )
                      : SizedBox(
                          key: const ValueKey('line'),
                          height: height,
                          child: _list(context, near),
                        ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _alone(BuildContext context, String? me) {
    final d = context.dyes;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: context.isWide ? 40 : 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (me != null)
            ExcludeSemantics(
              child: HangingCloth(
                me,
                width: widget.cloth.width,
                height: widget.cloth.height,
              ),
            ),
          if (context.ks.fault.value == null) ...[
            const SizedBox(width: 24),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(top: 26),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 340),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'This cloth is you',
                        style: Type.name.copyWith(color: d.onField),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Open KarlShare on the other device. Its own cloth drops '
                        'in here when it is found.',
                        style: Type.support.copyWith(color: d.onField2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _list(BuildContext context, List<PeerView> near) => ListView.separated(
    controller: _scroll,
    scrollDirection: Axis.horizontal,
    clipBehavior: Clip.none,
    physics: const BouncingScrollPhysics(
      parent: AlwaysScrollableScrollPhysics(),
    ),
    padding: EdgeInsets.symmetric(horizontal: context.isWide ? 40 : 20),
    itemCount: near.length,
    separatorBuilder: (_, _) => const SizedBox(width: 18),
    itemBuilder: (context, i) => _PeerCloth(
      near[i],
      key: ValueKey(near[i].id),
      line: widget,
      sway: _sway,
    ),
  );
}

class _PeerCloth extends StatefulWidget {
  const _PeerCloth(
    this.peer, {
    super.key,
    required this.line,
    required this.sway,
  });

  final PeerView peer;
  final PeerLine line;
  final ValueNotifier<double> sway;

  @override
  State<_PeerCloth> createState() => _PeerClothState();
}

class _PeerClothState extends State<_PeerCloth> {
  bool _over = false;
  bool _focused = false;

  void _pick() {
    HapticFeedback.selectionClick();
    widget.line.onPick(widget.peer);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.peer, line = widget.line, d = context.dyes;
    final marked = _over || _focused;
    final cloth = Semantics(
      button: true,
      label:
          '${p.name}, ${osText(p.os)}'
          '${p.outdated ? ', has an old version of KarlShare' : ''}',
      onTap: _pick,
      onLongPress: line.onMore == null ? null : () => line.onMore!(p),
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _pick();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _pick,
          onLongPress: line.onMore == null ? null : () => line.onMore!(p),
          onSecondaryTap: line.onMore == null ? null : () => line.onMore!(p),
          child: SizedBox(
            width: line.cloth.width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HangingCloth(
                  p.id,
                  width: line.cloth.width,
                  height: line.cloth.height,
                  faded: p.outdated,
                  sway: widget.sway,
                ),
                const SizedBox(height: 18),
                Text(
                  p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Type.name.copyWith(
                    color: d.onField,
                    decoration: marked ? TextDecoration.underline : null,
                    decorationThickness: 2,
                    decorationColor: d.onField,
                  ),
                ),
                Text(
                  p.outdated ? 'Old version' : osText(p.os),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Type.support.copyWith(color: d.onField2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (Ks.isPhone || line.onDrop == null) return cloth;
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (e) {
        setState(() => _over = false);
        line.onDrop!(p, [for (final f in e.files) f.path]);
      },
      child: cloth,
    );
  }
}

/// What can be done with one device, apart from sending to it.
Future<void> showPeer(BuildContext context, PeerView p) => context.isWide
    ? showDialog(
        context: context,
        builder: (_) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Padding(
              padding: const EdgeInsets.only(top: 24),
              child: _PeerSheet(p),
            ),
          ),
        ),
      )
    : showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _PeerSheet(p),
      );

class _PeerSheet extends StatelessWidget {
  const _PeerSheet(this.first);
  final PeerView first;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks, d = context.dyes;
    return SafeArea(
      child: ValueListenableBuilder(
        valueListenable: ks.peers,
        builder: (context, _, _) {
          final p = ks.peerById(first.id) ?? first;
          return SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Text(p.name, style: Type.big),
                ),
                if (p.outdated || !p.paired)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                    child: Text(
                      p.outdated
                          ? 'It runs an old KarlShare, which this version '
                                'cannot talk to. Update it there first.'
                          : 'You have not met this device yet. The first time '
                                'you send something, both screens show six '
                                'digits to compare.',
                      style: Type.support.copyWith(color: d.ink2),
                    ),
                  ),
                if (p.paired) ...[
                  SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    title: Text('Accept without asking', style: Type.name),
                    subtitle: Text(
                      'Files from this device start arriving at once.',
                      style: Type.support.copyWith(color: d.ink2),
                    ),
                    value: p.alwaysAccept,
                    onChanged: (v) => ks.send(SetAlwaysAccept(p.id, v)),
                  ),
                  KsRow(
                    title: 'Forget this device',
                    support: 'Next time you both compare six digits again.',
                    titleColor: d.fail,
                    onTap: () {
                      ks.send(Unpair(p.id));
                      Navigator.pop(context);
                    },
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
