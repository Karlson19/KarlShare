import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/android.dart';
import '../core/ks.dart';
import '../core/needs.dart';
import '../design/hanging.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'ready.dart';
import 'scan.dart';

/// Opens [Receive], after the phone may do what that takes.
Future<void> openReceive(BuildContext context) async {
  final ks = context.ks;
  Widget page(BuildContext _) => const Receive();
  await (Receive.makesWifi(ks)
      ? whenReady<void>(context, Purpose.host, page)
      : Navigator.of(context).push<void>(MaterialPageRoute(builder: page)));
}

/// Being found when the line does not do it by itself: a code to scan, with a
/// Wi-Fi of our own behind it when there is none to share.
class Receive extends StatefulWidget {
  const Receive({super.key});

  /// There is no network to be found on, so the phone makes one.
  static bool makesWifi(Ks ks) =>
      Ks.isAndroid && !ks.wifi.value.connected && ks.hosted.value == null;

  @override
  State<Receive> createState() => _ReceiveState();
}

class _ReceiveState extends State<Receive> {
  late final Ks _ks = context.ks;
  bool _making = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _ks.startInviting();
    if (Receive.makesWifi(_ks)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _host());
    }
  }

  @override
  void dispose() {
    _ks.stopInviting();
    super.dispose();
  }

  Future<void> _ask() async {
    if (await getReady(context, Purpose.host) && mounted) await _host();
  }

  Future<void> _host() async {
    setState(() {
      _making = true;
      _problem = null;
    });
    final made = await _ks.host();
    if (!mounted) return;
    setState(() {
      _making = false;
      _problem = made.problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dyes, wide = context.isWide;
    return Wall(
      bar: wallBar(context),
      toEdge: true,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          _ks.invite,
          _ks.hosted,
          _ks.me,
          _ks.wifi,
          _ks.settings,
        ]),
        builder: (context, _) {
          final hosted = _ks.hosted.value;
          final hotspot = _ks.wifi.value.hotspot;
          final head = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Headline('Ready to receive'),
              const SizedBox(height: 8),
              Text(
                hosted != null
                    ? 'Scan this with the other phone. It joins this one by '
                          'itself, no internet or router needed.'
                    : hotspot
                    ? 'Let the other device join your hotspot. Your cloth then '
                          'hangs on its screen, or it can scan this.'
                    : 'On the same Wi-Fi, your cloth is already hanging on '
                          'their screen. If not, let them scan this.',
                style: Type.body.copyWith(color: d.onField2),
              ),
            ],
          );
          final below = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _below(context),
          );
          if (wide) {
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
                            SizedBox(width: 460, child: _code(context)),
                            const SizedBox(width: 72),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 72),
                                  head,
                                  const SizedBox(height: 32),
                                  below,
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
                  child: _code(context),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
                  child: below,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Flat, dark on white, with room around it: a camera has to read it.
  Widget _code(BuildContext context) {
    final link = _ks.invite.value;
    return AspectRatio(
      aspectRatio: 1,
      child: ColoredBox(
        color: Colors.white,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: link == null || _making
                ? Center(
                    child: Text(
                      _making ? 'Making a Wi-Fi' : 'Making the code',
                      style: Type.support.copyWith(color: Dyes.onThread),
                    ),
                  )
                : QrImageView(
                    key: ValueKey(link),
                    data: link,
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

  List<Widget> _below(BuildContext context) {
    final d = context.dyes;
    final hosted = _ks.hosted.value;
    final (:wifi, :hotspot, location: _, connected: _) = _ks.wifi.value;
    // Once the hotspot is off, there is nothing to say about it.
    final problem = _problem == 'refused' && !hotspot ? null : _problem;
    final address = _ks.me.value?.addresses.firstOrNull;
    final port = _ks.me.value?.controlPort;
    final support = Type.support.copyWith(color: d.onField2);
    if (hosted != null) {
      return [
        Text(
          'If it does not join by itself',
          style: Type.name.copyWith(color: d.onField),
        ),
        const SizedBox(height: 6),
        WifiWords(ssid: hosted.ssid!, password: hosted.password!),
        const SizedBox(height: 16),
        KsButton(
          'Use the shared Wi-Fi instead',
          kind: Kind.tone,
          onWall: true,
          onPressed: () async {
            await _ks.unhost();
            _ks.createInvite();
          },
        ),
      ];
    }
    return [
      if (problem != null) ...[
        _Trouble(problem, onRetry: _host),
        const SizedBox(height: 20),
      ],
      if (address != null)
        Text.rich(
          TextSpan(
            text: 'No camera? Type this address:  ',
            children: [
              TextSpan(
                text: port == null || port == 8988 ? address : '$address:$port',
                style: Type.name.copyWith(color: d.onField),
              ),
            ],
          ),
          style: support,
        )
      else
        Text('This device is not on any network.', style: support),
      if (Ks.isAndroid && problem == null && hotspot && !wifi) ...[
        const SizedBox(height: 16),
        Text(
          'To make a separate Wi-Fi, turn your hotspot off first.',
          style: support,
        ),
      ] else if (Ks.isAndroid && problem == null) ...[
        const SizedBox(height: 16),
        KsButton(
          hotspot ? 'Make a separate Wi-Fi' : 'Connect without a router',
          kind: Kind.tone,
          icon: Icons.wifi_tethering_rounded,
          onWall: true,
          onPressed: _making ? null : _ask,
        ),
        const SizedBox(height: 8),
        Text(
          hotspot
              ? 'Often faster, but it can turn your hotspot off for everyone '
                    'on it.'
              : 'Makes a Wi-Fi between the two phones. Often faster than a '
                    'shared one.',
          style: support,
        ),
      ],
    ];
  }
}

/// Why the phone would not make a Wi-Fi, and what to do.
class _Trouble extends StatelessWidget {
  const _Trouble(this.why, {required this.onRetry});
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
