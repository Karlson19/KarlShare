import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/ks.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'give.dart';
import 'pull.dart';

/// Where the cloth is.
enum Giving { rod, hand, theirs }

/// Gives KarlShare to a phone that is on no network with this one. Pulled off
/// its rod, the cloth goes into Quick Share, which finds the other phone and
/// makes its own way there.
class QuickGivePage extends StatefulWidget {
  const QuickGivePage({super.key, @visibleForTesting this.start = Giving.rod});

  final Giving start;

  /// Until the cloth has gone up into the hand.
  static const lift = Duration(milliseconds: 320);

  @override
  State<QuickGivePage> createState() => _QuickGivePageState();
}

class _QuickGivePageState extends State<QuickGivePage> {
  late final _life = AppLifecycleListener(onResume: _back);
  late Giving _at = widget.start;
  Timer? _lift;

  /// Quick Share is in front of this. It does not say how it went.
  bool _opened = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _life;
  }

  @override
  void dispose() {
    _life.dispose();
    _lift?.cancel();
    super.dispose();
  }

  void _take() {
    setState(() {
      _at = Giving.hand;
      _opened = _failed = false;
    });
    _lift?.cancel();
    _lift = Timer(context.isStill ? Duration.zero : QuickGivePage.lift, _open);
  }

  Future<void> _open() async {
    _opened = true;
    final opened = await context.ks.giveAway();
    if (!mounted || opened) return;
    setState(() {
      _at = Giving.rod;
      _opened = false;
      _failed = true;
    });
  }

  void _back() {
    if (!_opened) return;
    setState(() {
      _opened = false;
      _at = Giving.theirs;
    });
  }

  void _again() {
    _lift?.cancel();
    setState(() {
      _opened = false;
      _at = Giving.rod;
    });
  }

  @override
  Widget build(BuildContext context) => Wall(
    bar: wallBar(context),
    toEdge: true,
    child: PullOff(
      away: _at == Giving.hand,
      onTaken: _take,
      // What they have to do matters more by then.
      share: _at == Giving.theirs ? .2 : .4,
      words: _words(context),
    ),
  );

  Widget _words(BuildContext context) {
    final d = context.dyes;
    final body = Type.body.copyWith(color: d.onField2);
    final support = Type.support.copyWith(color: d.onField2);
    final (title, lead) = switch (_at) {
      Giving.rod when _failed => (
        'Quick Share did not open',
        'Switch it on in the settings of this phone and pull again. Or show '
            'the code instead.',
      ),
      Giving.rod => (
        'Pull it off',
        '${context.isStill ? 'Tap the cloth' : 'Pull until it lets go of the rod'}, '
            'then pick their phone. No network and no data needed.',
      ),
      Giving.hand => (
        'Pick their phone',
        'Quick Share looks for the phones around you. Tap theirs.',
      ),
      Giving.theirs => (
        'Their turn now',
        'Once you have picked their phone, they do this.',
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(liveRegion: true, child: Headline(title)),
        const SizedBox(height: 8),
        Text(lead, style: body),
        const SizedBox(height: 20),
        if (_at == Giving.rod) ...[
          Text(
            'First, on their phone',
            style: Type.name.copyWith(color: d.onField),
          ),
          const SizedBox(height: 4),
          Text(
            'Swipe down from the top and open Quick Share. Choose Receive, or '
            'let everyone nearby send.',
            style: support,
          ),
          const SizedBox(height: 20),
        ],
        if (_at == Giving.theirs) ...[
          for (final (i, (what, how)) in _steps.indexed)
            _Step(i + 1, what, how, key: ValueKey(i)),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: switch (_at) {
            Giving.rod => [
              KsButton(
                'Pick it up',
                kind: Kind.tone,
                onWall: true,
                onPressed: _take,
              ),
              KsButton(
                'Show the code',
                kind: Kind.tone,
                onWall: true,
                onPressed: () => openLanding(context),
              ),
            ],
            Giving.hand => [KsButton('Put it back', onPressed: _again)],
            Giving.theirs => [
              KsButton('Done', onPressed: () => Navigator.of(context).pop()),
              KsButton(
                'Give it again',
                kind: Kind.tone,
                onWall: true,
                onPressed: _again,
              ),
            ],
          },
        ),
        const SizedBox(height: 16),
        if (_at == Giving.rod)
          Text(
            'With the code, it falls onto their screen. That needs both phones '
            'on the same Wi-Fi.',
            style: support,
          ),
        if (_at == Giving.theirs)
          Text(
            'If a Samsung says no, it is Auto Blocker. Switch it off under '
            'Security and privacy, install KarlShare, and switch it on again.',
            style: support,
          ),
      ],
    );
  }

  static const _steps = [
    ('Tap Accept', 'Their phone asks whether they want it.'),
    (
      'Open KarlShare.apk',
      'From the message that it has arrived. Later it is in Files, under '
          'Downloads.',
    ),
    (
      'Allow it once, then Install',
      'Android asks this about every app from outside the Play Store.',
    ),
  ];
}

class _Step extends StatelessWidget {
  const _Step(this.number, this.what, this.how, {super.key});

  final int number;
  final String what;
  final String how;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: d.fieldRaised,
                shape: BoxShape.circle,
              ),
              child: Text(
                '$number',
                style: Type.label.copyWith(color: d.onField),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 4),
                  Text(what, style: Type.name.copyWith(color: d.onField)),
                  const SizedBox(height: 2),
                  Text(how, style: Type.support.copyWith(color: d.onField2)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
