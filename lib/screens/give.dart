import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:karlshare_engine/karlshare_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../core/ks.dart';
import '../core/needs.dart';
import '../core/words.dart';
import '../design/hanging.dart';
import '../design/loose.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'code.dart';
import 'door.dart';
import 'ready.dart';
import 'scan.dart';

/// Gives KarlShare itself to an Android phone that does not have it.
Future<void> openGive(BuildContext context) async {
  Widget page(BuildContext _) => const GivePage();
  await (MakesWifi.isNeeded(context.ks)
      ? whenReady<void>(context, Purpose.host, page)
      : Navigator.of(context).push<void>(MaterialPageRoute(builder: page)));
}

/// First the code, so that their browser is on the page. Then the cloth, which
/// is pulled off this screen, carried over by hand, and put down on theirs.
class GivePage extends StatefulWidget {
  const GivePage({super.key});

  static int _open = 0;
  static bool get isOpen => _open > 0;

  /// It falls back on the rod when nobody was touched for this long.
  static const grip = Duration(seconds: 40);

  @override
  State<GivePage> createState() => _GivePageState();
}

class _GivePageState extends State<GivePage> with MakesWifi {
  bool _joined = false;

  /// It is in the hand of the person here.
  bool _held = false;
  Timer? _slips;

  /// They want the code again, for one more phone.
  bool _another = false;
  final _met = <String>{};

  /// Who was nearby before, and the first who came since.
  late final _known = {for (final p in ks.peers.value) p.id};
  PeerView? _newcomer;

  @override
  void initState() {
    super.initState();
    GivePage._open++;
    _known;
    ks.openDoor(this, const [], gift: true);
    ks.door.addListener(_onDoor);
    ks.peers.addListener(_onPeers);
    makeIfNeeded();
  }

  @override
  void dispose() {
    GivePage._open--;
    _slips?.cancel();
    ks.door.removeListener(_onDoor);
    ks.peers.removeListener(_onPeers);
    ks.closeDoor(this);
    super.dispose();
  }

  /// Phones that can use it, the newest first.
  static List<GuestView> _phones(DoorView? door) => [
    for (final g in (door?.guests ?? const <GuestView>[]).reversed)
      if (g.os == 'android') g,
  ];

  void _onDoor() {
    final door = ks.door.value;
    final phones = [
      for (final g in _phones(door))
        if (g.here) g,
    ];
    for (final g in phones) {
      if (_met.add(g.id)) setState(() => _another = false);
    }
    if (!_held || door == null || door.hand == 0 || phones.isEmpty) return;
    if (phones.any((g) => g.touched != door.hand)) return;
    HapticFeedback.heavyImpact();
    _drop();
  }

  void _onPeers() {
    if (_newcomer != null || _phones(ks.door.value).isEmpty) return;
    for (final p in ks.peers.value) {
      if (!p.nearby || p.os != 'android' || _known.contains(p.id)) continue;
      HapticFeedback.mediumImpact();
      return setState(() => _newcomer = p);
    }
  }

  void _take() {
    setState(() {
      _held = true;
      _newcomer = null;
    });
    ks.hold(true);
    _slips?.cancel();
    _slips = Timer(GivePage.grip, _drop);
  }

  void _drop() {
    _slips?.cancel();
    if (!mounted || !_held) return;
    setState(() => _held = false);
    ks.hold(false);
  }

  @override
  Widget build(BuildContext context) => Wall(
    bar: wallBar(context),
    toEdge: true,
    child: ListenableBuilder(
      listenable: Listenable.merge([
        ks.door,
        ks.hosted,
        ks.wifi,
        ks.me,
        ks.parcels,
      ]),
      builder: (context, _) {
        final door = ks.door.value, phones = _phones(door);
        final byHand = !_another && (_held || phones.any((g) => g.here));
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 240),
          switchInCurve: Ease.out,
          child: byHand
              ? KeyedSubtree(
                  key: const ValueKey('hand'),
                  child: _byHand(context, door!, phones),
                )
              : KeyedSubtree(
                  key: const ValueKey('code'),
                  child: _byCode(context, door),
                ),
        );
      },
    ),
  );

  // ---- the code -------------------------------------------------------------

  Widget _byCode(BuildContext context, DoorView? door) {
    final hosted = ks.hosted.value;
    final joining = hosted != null && !_joined;
    final offline = !making && door != null && door.addresses.isEmpty;
    final d = context.dyes;
    final support = Type.support.copyWith(color: d.onField2);
    final strong = Type.name.copyWith(color: d.onField);
    final (title, lead) = joining
        ? (
            'First, join this Wi-Fi',
            'Point their camera at this code and tap Join. It needs no '
                'internet. If their phone says so, tell it to stay connected.',
          )
        : offline
        ? (
            'No network yet',
            'Connect both phones to the same Wi-Fi. The code then appears here.',
          )
        : (
            'Scan this with their phone',
            '${ks.wifi.value.hotspot && hosted == null ? 'Let it join your '
                      'hotspot, then point its camera here' : 'Point its camera '
                      'here'}. It needs no app and uses no data.',
          );
    return CodeWall(
      title: title,
      lead: lead,
      code: making
          ? null
          : joining
          ? wifiCode(hosted)
          : door?.link,
      making: making
          ? 'Making a Wi-Fi'
          : offline
          ? null
          : 'Making the code',
      below: [
        if (_another) ...[
          KsButton(
            'Back to the cloth',
            kind: Kind.tone,
            onWall: true,
            onPressed: () => setState(() => _another = false),
          ),
          const SizedBox(height: 20),
        ],
        if (joining) ...[
          KsButton(
            'It has joined',
            onPressed: () => setState(() => _joined = true),
          ),
          const SizedBox(height: 24),
          Text('If the camera does not offer it', style: strong),
          const SizedBox(height: 6),
          WifiWords(ssid: hosted.ssid!, password: hosted.password!),
        ] else ...[
          if (problem case final problem?) ...[
            WifiTrouble(problem, onRetry: makeWifi),
            const SizedBox(height: 20),
          ],
          if (!offline) ...[
            Text('What happens next', style: strong),
            const SizedBox(height: 6),
            Text(
              'You pull KarlShare off this screen with your fingers and touch '
              'theirs. That is where it lands.',
              style: support,
            ),
          ],
          if (door?.addresses.firstOrNull case final address?) ...[
            const SizedBox(height: 16),
            Text.rich(
              TextSpan(
                text: 'No camera? Open  ',
                children: [
                  TextSpan(text: address, style: strong),
                  const TextSpan(text: '  in its browser and type  '),
                  TextSpan(text: codeText(door!.digits), style: strong),
                ],
              ),
              style: support,
            ),
          ],
          if (hosted != null) ...[
            const SizedBox(height: 16),
            KsButton(
              'Show the Wi-Fi code',
              kind: Kind.tone,
              onWall: true,
              onPressed: () => setState(() => _joined = false),
            ),
          ] else
            ...makeInstead(
              'Makes a Wi-Fi that their phone joins. It needs no internet.',
              main: offline,
            ),
        ],
      ],
    );
  }

  // ---- the cloth ------------------------------------------------------------

  Widget _byHand(BuildContext context, DoorView door, List<GuestView> phones) {
    final d = context.dyes, wide = context.isWide;
    return LayoutBuilder(
      builder: (context, box) {
        final width = min(wide ? 420.0 : 300.0, box.maxWidth - 72);
        final height = min(width * 1.2, box.maxHeight * (wide ? .66 : .48));
        final cloth = SizedBox(
          height: height + 32,
          child: Align(
            alignment: Alignment.topCenter,
            child: Semantics(
              button: !_held,
              label: _held ? 'The rod is empty' : 'KarlShare, on its rod',
              onTap: _held ? null : _take,
              excludeSemantics: true,
              child: LooseCloth(
                ks.me.value?.id ?? '',
                width: width,
                height: height,
                away: _held,
                onTaken: _take,
              ),
            ),
          ),
        );
        final words = _words(context, door, phones);
        return UnderBars(
          bottom: d.field,
          child: SingleChildScrollView(
            padding: EdgeInsets.only(
              top: wide ? 40 : 12,
              bottom: 24 + MediaQuery.paddingOf(context).bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Rod(),
                if (wide)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 40),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1120),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: 460, child: cloth),
                            const SizedBox(width: 72),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 72),
                                child: words,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else ...[
                  cloth,
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: words,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  List<Parcel> _movedBy(GuestView g) => [
    for (final p in ks.parcels.value)
      if (p.view.peerId == g.id) p,
  ];

  Widget _words(BuildContext context, DoorView door, List<GuestView> phones) {
    final d = context.dyes;
    // Those it was put down on, or who took it by the button on their page.
    final got = [
      for (final g in phones)
        if (g.touched > 0 || _movedBy(g).any((p) => p.view.outgoing))
          (g, _movedBy(g)),
    ];
    final others = [
      for (final g in door.guests)
        if (g.here && g.os != 'android') g.name,
    ];
    final last = got.firstOrNull;
    final views = [
      for (final p in last?.$2 ?? const <Parcel>[])
        if (p.view.outgoing) p.view,
    ];
    final has = views.any((v) => v.doneFiles > 0);
    final moves = views.any((v) => v.state.isLive);
    final (title, lead) = _held
        ? (
            'It is in your hand',
            'Now touch their screen with the same fingers. It drops where you '
                'touch.',
          )
        : _newcomer != null
        ? (
            '${_newcomer!.name} is ready',
            'It has KarlShare now, and its cloth hangs on your first screen. '
                'You can send each other anything.',
          )
        : last == null
        ? (
            'Pull it off',
            context.isStill
                ? 'Tap the cloth to take it into your hand. Then touch their '
                      'screen.'
                : 'Take hold of the cloth and pull until it lets go of the '
                      'rod. Then touch their screen.',
          )
        : moves
        ? ('It landed', 'Their phone is taking it in. Keep the two together.')
        : has
        ? (
            'They have it',
            'Their screen shows how to install it. If Android asks, they allow '
                'it once.',
          )
        : ('It landed', 'If their browser asks, let them tap Download anyway.');
    final over = !_held && (has || _newcomer != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(liveRegion: true, child: Headline(title)),
        const SizedBox(height: 8),
        Text(lead, style: Type.body.copyWith(color: d.onField2)),
        const SizedBox(height: 16),
        for (final (g, moved) in got)
          GuestRow(g, moved, offers: false, gift: true, key: ValueKey(g.id)),
        if (got.isNotEmpty) const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (_held)
              KsButton('Put it back', onPressed: _drop)
            else ...[
              if (over)
                KsButton(
                  'Done',
                  onPressed: () =>
                      Navigator.of(context).popUntil((r) => r.isFirst),
                )
              else if (last == null)
                KsButton(
                  'Pick it up',
                  kind: Kind.tone,
                  onWall: true,
                  onPressed: _take,
                ),
              KsButton(
                last == null ? 'Show the code' : 'Give it to someone else',
                kind: Kind.tone,
                onWall: true,
                onPressed: () => setState(() => _another = true),
              ),
            ],
          ],
        ),
        if (others.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            '${others.join(' and ')} cannot install KarlShare, which is for '
            'Android. The page lets them send you files all the same.',
            style: Type.support.copyWith(color: d.onField2),
          ),
        ],
      ],
    );
  }
}
