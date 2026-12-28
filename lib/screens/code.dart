import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/android.dart';
import '../core/ks.dart';
import '../core/needs.dart';
import '../design/hanging.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'ready.dart';

/// A code for another device to scan, hanging where a cloth would.
class CodeWall extends StatelessWidget {
  const CodeWall({
    super.key,
    required this.title,
    required this.lead,
    required this.code,
    required this.making,
    required this.below,
  });

  final String title;
  final String lead;

  /// What the code says, once it is known.
  final String? code;

  /// Said where the code will be, until then. Null when none is on its way.
  final String? making;
  final List<Widget> below;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(liveRegion: true, child: Headline(title)),
        const SizedBox(height: 8),
        Text(lead, style: Type.body.copyWith(color: d.onField2)),
      ],
    );
    final under = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: below,
    );
    if (context.isWide) {
      return SingleChildScrollView(
        child: Column(
          children: [
            const SizedBox(height: 40),
            const Rod(),
            Padding(
              padding: const EdgeInsets.fromLTRB(40, 0, 40, 40),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 460, child: _code(d)),
                      const SizedBox(width: 72),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 72),
                            head,
                            const SizedBox(height: 32),
                            under,
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return UnderBars(
      bottom: d.field,
      child: ListView(
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: head,
          ),
          const Rod(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: _code(d),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
            child: under,
          ),
        ],
      ),
    );
  }

  /// Flat, dark on white, with room around it: a camera has to read it.
  Widget _code(Dyes d) => AspectRatio(
    aspectRatio: 1,
    child: ColoredBox(
      color: code == null && making == null ? d.fieldRaised : Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: code == null
              ? Center(
                  child: making == null
                      ? Icon(
                          Icons.wifi_off_rounded,
                          size: 64,
                          color: d.onField2,
                        )
                      : Text(
                          making!,
                          style: Type.support.copyWith(color: Dyes.onThread),
                        ),
                )
              : QrImageView(
                  key: ValueKey(code),
                  data: code!,
                  padding: EdgeInsets.zero,
                  errorCorrectionLevel: QrErrorCorrectLevel.L,
                  semanticsLabel: 'Code for the other device to scan',
                  eyeStyle: const QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: Dyes.onThread,
                  ),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: Dyes.onThread,
                  ),
                ),
        ),
      ),
    ),
  );
}

/// For screens that make a Wi-Fi when there is none to share.
mixin MakesWifi<T extends StatefulWidget> on State<T> {
  late final Ks ks = context.ks;
  bool making = false;
  String? _problem;

  /// Why there is none. Once the hotspot is off, there is nothing to say
  /// about it.
  String? get problem =>
      _problem == 'refused' && !ks.wifi.value.hotspot ? null : _problem;

  /// There is no network to be found on, so the phone makes one.
  static bool isNeeded(Ks ks) =>
      Ks.isAndroid && !ks.wifi.value.connected && ks.hosted.value == null;

  void makeIfNeeded() {
    if (!isNeeded(ks)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => makeWifi());
  }

  Future<void> makeWifi() async {
    setState(() {
      making = true;
      _problem = null;
    });
    final made = await ks.host();
    if (!mounted) return;
    setState(() {
      making = false;
      _problem = made.problem;
    });
  }

  Future<void> askAndMake() async {
    if (await getReady(context, Purpose.host) && mounted) await makeWifi();
  }

  /// The way out of a network that does not work for this.
  List<Widget> makeInstead(String why, {bool main = false}) {
    final support = Type.support.copyWith(color: context.dyes.onField2);
    final (:wifi, :hotspot, location: _, connected: _) = ks.wifi.value;
    if (!Ks.isAndroid || problem != null) return const [];
    if (hotspot && !wifi) {
      return [
        const SizedBox(height: 16),
        Text(
          'To make a separate Wi-Fi, turn your hotspot off first.',
          style: support,
        ),
      ];
    }
    return [
      const SizedBox(height: 16),
      KsButton(
        hotspot ? 'Make a separate Wi-Fi' : 'Connect without a router',
        kind: main ? Kind.main : Kind.tone,
        icon: Icons.wifi_tethering_rounded,
        onWall: true,
        onPressed: making ? null : askAndMake,
      ),
      const SizedBox(height: 8),
      Text(
        hotspot
            ? 'Often faster, but it can turn your hotspot off for everyone '
                  'on it.'
            : why,
        style: support,
      ),
    ];
  }
}

/// Why the phone would not make a Wi-Fi, and what to do.
class WifiTrouble extends StatelessWidget {
  const WifiTrouble(this.why, {super.key, required this.onRetry});
  final String why;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    final (title, help, label, action) = switch (why) {
      'location' => (
        'Turn on Location',
        'Android needs it switched on to make a Wi-Fi. KarlShare never reads '
            'where you are.',
        'Open Location',
        () => Android.instance.openSettings('location'),
      ),
      'permission' => (
        'Allow nearby devices',
        'Without it Android does not let KarlShare make a Wi-Fi.',
        'Open settings',
        () => Android.instance.openSettings('app'),
      ),
      'refused' => (
        'Your hotspot stayed on',
        'So no separate Wi-Fi was made. The other device can join your hotspot '
            'instead.',
        'Try again',
        onRetry,
      ),
      'busy' => (
        'The Wi-Fi is busy',
        'Turn off your own hotspot, wait a moment, and try again.',
        'Try again',
        onRetry,
      ),
      'disallowed' => (
        'This phone does not allow it',
        'Someone who manages this phone turned hotspots off. Let the other '
            'phone tap Receive instead.',
        'Try again',
        onRetry,
      ),
      _ => (
        'This phone cannot make a Wi-Fi',
        'Let the other phone tap Receive instead, or use a Wi-Fi you both have.',
        'Try again',
        onRetry,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Type.name.copyWith(color: d.onField)),
        const SizedBox(height: 4),
        Text(help, style: Type.support.copyWith(color: d.onField2)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          children: [
            KsButton(
              label,
              // Nothing is wrong, so nothing has to be done.
              kind: why == 'refused' ? Kind.tone : Kind.main,
              onWall: true,
              height: 48,
              onPressed: action,
            ),
            if (action != onRetry)
              KsButton(
                'Try again',
                kind: Kind.plain,
                onWall: true,
                height: 48,
                onPressed: onRetry,
              ),
          ],
        ),
      ],
    );
  }
}
