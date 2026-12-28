import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:karlshare_engine/karlshare_engine.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/android.dart';
import '../core/ks.dart';
import '../core/needs.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'ready.dart';

bool get canScan => Ks.isPhone;

/// Opens the camera, reads the code of a Receive screen, and joins the other
/// phone's Wi-Fi when the code carries one.
Future<Target?> scanForTarget(BuildContext context) async {
  final link = await whenReady(context, Purpose.scan, (_) => const Scan());
  if (link == null || !context.mounted) return null;
  return targetFromLink(context, link);
}

/// Gets this device onto the network the code speaks of.
Future<Target?> targetFromLink(BuildContext context, String link) async {
  final invite = Invite.parse(link);
  if (invite == null) {
    say(context, 'That code is damaged or from an old KarlShare.');
    return null;
  }
  if (!invite.hasWifi) return ToInvite(link);
  if (!await getReady(context, Purpose.join) || !context.mounted) return null;
  final joined = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _Joining(invite),
  );
  return joined == true ? ToInvite(link) : null;
}

class _Joining extends StatefulWidget {
  const _Joining(this.invite);
  final Invite invite;

  @override
  State<_Joining> createState() => _JoiningState();
}

class _JoiningState extends State<_Joining> {
  bool _byHand = !Ks.isAndroid;

  @override
  void initState() {
    super.initState();
    if (!_byHand) _join();
  }

  Future<void> _join() async {
    final ok = await Android.instance.join(
      widget.invite.ssid!,
      widget.invite.password!,
    );
    if (!mounted) return;
    ok ? Navigator.pop(context, true) : setState(() => _byHand = true);
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.invite, d = context.dyes;
    return AlertDialog(
      title: Text(_byHand ? 'Join their Wi-Fi first' : 'Joining their Wi-Fi'),
      content: _byHand
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${i.name} made a Wi-Fi just for this. Join it in your Wi-Fi '
                  'settings, then come back.',
                ),
                const SizedBox(height: 16),
                WifiWords(ssid: i.ssid!, password: i.password!),
              ],
            )
          : Row(
              children: [
                const SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    'Your phone may ask you to allow it.',
                    style: Type.support.copyWith(color: d.ink2),
                  ),
                ),
              ],
            ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        KsButton(
          'Cancel',
          kind: Kind.plain,
          height: 48,
          onPressed: () {
            Android.instance.leave();
            Navigator.pop(context, false);
          },
        ),
        if (_byHand)
          KsButton(
            'I have joined',
            height: 48,
            onPressed: () => Navigator.pop(context, true),
          ),
      ],
    );
  }
}

/// The name and password of a Wi-Fi, ready to be read or copied.
class WifiWords extends StatelessWidget {
  const WifiWords({super.key, required this.ssid, required this.password});

  final String ssid;
  final String password;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (name, value) in [('Wi-Fi', ssid), ('Password', password)])
        Row(
          children: [
            SizedBox(
              width: 84,
              child: Text(
                name,
                style: Type.support.copyWith(color: context.dyes.ink2),
              ),
            ),
            Expanded(child: Text(value, style: Type.name)),
            IconButton(
              icon: const Icon(Icons.copy_rounded, size: 20),
              tooltip: 'Copy ${name == 'Wi-Fi' ? 'the name' : 'the password'}',
              onPressed: () {
                Clipboard.setData(ClipboardData(text: value));
                say(context, 'Copied');
              },
            ),
          ],
        ),
    ],
  );
}

class Scan extends StatefulWidget {
  const Scan({super.key});

  @override
  State<Scan> createState() => _ScanState();
}

class _ScanState extends State<Scan> {
  final _camera = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  bool _found = false;
  String? _wrong;

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  void _onCode(BarcodeCapture c) {
    if (_found) return;
    for (final b in c.barcodes) {
      final text = b.rawValue;
      if (text == null) continue;
      if (Invite.parse(text) != null) {
        _found = true;
        HapticFeedback.mediumImpact();
        Navigator.pop(context, text);
        return;
      }
      setState(() => _wrong = 'That is not a KarlShare code.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    extendBodyBehindAppBar: true,
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      foregroundColor: Colors.white,
      leading: IconButton(
        icon: const Icon(Icons.close_rounded),
        tooltip: 'Close',
        onPressed: () => Navigator.maybePop(context),
      ),
      actions: [
        ValueListenableBuilder(
          valueListenable: _camera,
          builder: (context, s, _) => s.torchState == TorchState.unavailable
              ? const SizedBox()
              : IconButton(
                  icon: Icon(
                    s.torchState == TorchState.on
                        ? Icons.flash_on_rounded
                        : Icons.flash_off_rounded,
                  ),
                  tooltip: s.torchState == TorchState.on
                      ? 'Turn the light off'
                      : 'Turn the light on',
                  onPressed: _camera.toggleTorch,
                ),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: Stack(
      fit: StackFit.expand,
      children: [
        MobileScanner(
          controller: _camera,
          onDetect: _onCode,
          errorBuilder: (context, e) => ColoredBox(
            color: context.dyes.field,
            child: Blank(
              title: e.errorCode == MobileScannerErrorCode.permissionDenied
                  ? 'KarlShare needs the camera to scan'
                  : 'The camera did not start',
              help: e.errorCode == MobileScannerErrorCode.permissionDenied
                  ? 'Allow it in the settings of your phone, or go back and '
                        'type the address.'
                  : 'Another app may be using it. Go back and try again, or '
                        'type the address.',
              action: KsButton(
                'Open settings',
                onPressed: () => Android.instance.openSettings('app'),
              ),
            ),
          ),
        ),
        Positioned(
          left: 20,
          right: 20,
          bottom: 40 + MediaQuery.paddingOf(context).bottom,
          child: Semantics(
            liveRegion: true,
            child: Text(
              _wrong ?? 'Point at the code on the other screen',
              textAlign: TextAlign.center,
              style: Type.name.copyWith(
                color: Colors.white,
                shadows: const [Shadow(blurRadius: 12)],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
