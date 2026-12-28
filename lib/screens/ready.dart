import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/ks.dart';
import '../core/needs.dart';
import '../design/hanging.dart';
import '../design/parts.dart';
import '../design/theme.dart';

/// Opens [page] once the phone may do what [purpose] takes. What is missing is
/// asked for on a screen of its own, which nobody sees when nothing is.
Future<T?> whenReady<T>(
  BuildContext context,
  Purpose purpose,
  WidgetBuilder page,
) async {
  final nav = Navigator.of(context);
  final readiness = Readiness(context.ks, purpose);
  await readiness.check();
  final next = MaterialPageRoute<T>(builder: page);
  if (!nav.mounted || readiness.isComplete) {
    readiness.dispose();
    return nav.mounted ? nav.push(next) : null;
  }
  final end = Completer<T?>();
  await nav.push<void>(
    MaterialPageRoute(
      builder: (_) => Ready(
        readiness,
        // In its place, so that Back does not lead here again.
        onReady: () => end.complete(nav.pushReplacement(next)),
      ),
    ),
  );
  return end.isCompleted ? end.future : null;
}

/// The same, for what does not open a page. False when the person went back.
Future<bool> getReady(BuildContext context, Purpose purpose) async {
  final nav = Navigator.of(context);
  final readiness = Readiness(context.ks, purpose);
  await readiness.check();
  if (!nav.mounted || readiness.isComplete) {
    readiness.dispose();
    return nav.mounted;
  }
  return await nav.push<bool>(
        MaterialPageRoute(
          builder: (_) => Ready(readiness, onReady: () => nav.pop(true)),
        ),
      ) ??
      false;
}

/// Everything the phone has to switch on or allow, in one place. Yellow is on
/// the next one, and moves down as they are done. When the last one is, it goes
/// on by itself.
class Ready extends StatefulWidget {
  const Ready(this.readiness, {super.key, required this.onReady});

  final Readiness readiness;
  final VoidCallback onReady;

  @override
  State<Ready> createState() => _ReadyState();
}

class _ReadyState extends State<Ready> {
  /// On a tablet, as wide as a line can be and still be followed.
  static const _column = 640.0;

  Readiness get _r => widget.readiness;
  late int _left = _r.missing.length;
  late final bool _skips = _r.missing.any(_r.canDoWithout);
  Timer? _going;
  bool _went = false;

  @override
  void initState() {
    super.initState();
    _r.addListener(_changed);
  }

  @override
  void dispose() {
    _going?.cancel();
    _r
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  void _changed() {
    final left = _r.missing.length;
    if (left < _left) HapticFeedback.lightImpact();
    _left = left;
    _going?.cancel();
    // Long enough to see the last tick.
    if (_r.isComplete) {
      _going = Timer(const Duration(milliseconds: 500), _go);
    }
  }

  void _go() {
    if (_went || !mounted) return;
    // The phone's own switch may still be open on top. Coming back from it
    // checks again, and that leads here.
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return;
    _went = true;
    widget.onReady();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dyes, edge = context.isWide ? 40.0 : 20.0;
    final (title, why) = switch (_r.purpose) {
      Purpose.host => (
        'Get ready to receive',
        'This phone makes a Wi-Fi of its own for the other one.',
      ),
      Purpose.scan => (
        'Get ready to scan',
        'You read the code on the other screen, and the two connect.',
      ),
      Purpose.join => (
        'Get ready to connect',
        'The other phone made a Wi-Fi just for this.',
      ),
    };
    return Wall(
      bar: wallBar(context),
      toEdge: true,
      child: LayoutBuilder(
        builder: (context, box) => UnderBars(
          bottom: d.surface,
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(edge, 8, edge, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Headline(title, width: box.maxWidth - edge * 2),
                          const SizedBox(height: 8),
                          Text(
                            why,
                            style: Type.body.copyWith(color: d.onField2),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: Leftover(child: _cloth(context, edge))),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: d.surface,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(24),
                        ),
                      ),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          edge,
                          12,
                          edge,
                          20 + MediaQuery.paddingOf(context).bottom,
                        ),
                        child: Align(
                          alignment: Alignment.topLeft,
                          heightFactor: 1,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: context.isWide
                                  ? _column
                                  : double.infinity,
                            ),
                            child: ListenableBuilder(
                              listenable: _r,
                              builder: (context, _) => _list(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// This phone's own, as the other one shows it, where there is room.
  Widget _cloth(BuildContext context, double edge) => LayoutBuilder(
    builder: (context, box) {
      final me = _r.ks.me.value?.id;
      final height = min(box.maxHeight - 34, 420.0);
      if (me == null || height < 110) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Rod(),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: edge),
            child: ExcludeSemantics(
              child: HangingCloth(
                me,
                width: min(box.maxWidth - edge * 2, _column),
                height: height,
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _list(BuildContext context) {
    final next = _r.missing.firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final n in _r.needs) _NeedRow(_r, n, isNext: n == next),
        // There from the start, so that nothing moves when it can be used.
        if (_skips)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: KsButton(
              'Continue without Wi-Fi',
              kind: Kind.tone,
              onPressed: _r.isEnough && !_r.isComplete ? _go : null,
            ),
          ),
      ],
    );
  }
}

class _NeedRow extends StatelessWidget {
  const _NeedRow(this.r, this.need, {required this.isNext});

  final Readiness r;
  final Need need;
  final bool isNext;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes, has = r.has(need);
    final (icon, title, why) = switch (need) {
      Need.wifi => (
        Icons.wifi_rounded,
        'Wi-Fi',
        r.purpose == Purpose.host
            ? 'Often faster with it on.'
            : 'To join the other phone.',
      ),
      Need.nearby => (
        Icons.devices_rounded,
        'Nearby devices',
        'To make the Wi-Fi.',
      ),
      Need.location => (
        Icons.location_on_outlined,
        'Location',
        'To make the Wi-Fi. KarlShare never reads where you are.',
      ),
      Need.camera => (
        Icons.photo_camera_outlined,
        'Camera',
        'To read the code.',
      ),
    };
    final isSwitch = need == Need.wifi || need == Need.location;
    final state = has
        ? _Has(isSwitch ? 'On' : 'Allowed', key: const ValueKey(true))
        : KsButton(
            r.isSettled(need)
                ? 'Open settings'
                : r.isOff(need)
                ? 'Turn on'
                : 'Allow',
            key: const ValueKey(false),
            height: 40,
            kind: isNext ? Kind.ask : Kind.tone,
            onPressed: () => r.fix(need),
          );
    final change = AnimatedSwitcher(
      duration: context.isStill
          ? Duration.zero
          : const Duration(milliseconds: 220),
      reverseDuration: Duration.zero,
      switchInCurve: Ease.out,
      transitionBuilder: (child, t) => FadeTransition(
        opacity: t,
        child: ScaleTransition(
          scale: Tween(begin: .92, end: 1.0).animate(t),
          alignment: Alignment.centerRight,
          child: child,
        ),
      ),
      child: state,
    );
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Type.name.copyWith(color: d.ink)),
        const SizedBox(height: 2),
        Text(
          r.isSettled(need) && !has
              ? 'Allow it there, under Permissions.'
              : why,
          style: Type.support.copyWith(color: d.ink2),
        ),
      ],
    );
    // Beside large letters there is no room for a button.
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.35;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: Glyph(icon)),
            const SizedBox(width: 14),
            Expanded(
              child: large
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [words, const SizedBox(height: 8), change],
                    )
                  : words,
            ),
            if (!large) ...[const SizedBox(width: 12), change],
          ],
        ),
      ),
    );
  }
}

/// It is done. As high as the button it takes the place of, so nothing moves.
class _Has extends StatelessWidget {
  const _Has(this.word, {super.key});
  final String word;

  @override
  Widget build(BuildContext context) {
    final color = context.dyes.done;
    return Semantics(
      liveRegion: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_rounded, size: 22, color: color),
            const SizedBox(width: 6),
            Text(word, style: Type.label.copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}
