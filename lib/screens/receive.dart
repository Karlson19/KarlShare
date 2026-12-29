import 'package:material_ui/material_ui.dart';

import '../core/ks.dart';
import '../core/needs.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'code.dart';
import 'door.dart';
import 'give.dart';
import 'ready.dart';
import 'scan.dart';

/// Opens [Receive], after the phone may do what that takes.
Future<void> openReceive(BuildContext context) async {
  final ks = context.ks;
  Widget page(BuildContext _) => const Receive();
  await (MakesWifi.isNeeded(ks)
      ? whenReady<void>(context, Purpose.host, page)
      : Navigator.of(context).push<void>(MaterialPageRoute(builder: page)));
}

/// Being found when the line does not do it by itself: a code to scan, with a
/// Wi-Fi of our own behind it when there is none to share.
class Receive extends StatefulWidget {
  const Receive({super.key});

  @override
  State<Receive> createState() => _ReceiveState();
}

class _ReceiveState extends State<Receive> with MakesWifi {
  @override
  void initState() {
    super.initState();
    ks.startInviting();
    makeIfNeeded();
  }

  @override
  void dispose() {
    ks.stopInviting();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Wall(
    bar: wallBar(context),
    toEdge: true,
    child: ListenableBuilder(
      listenable: Listenable.merge([
        ks.invite,
        ks.hosted,
        ks.me,
        ks.wifi,
        ks.settings,
        ks.app,
      ]),
      builder: (context, _) => CodeWall(
        title: 'Ready to receive',
        lead: ks.hosted.value != null
            ? 'Scan this with the other phone. It joins this one by itself, no '
                  'internet or router needed.'
            : ks.wifi.value.hotspot
            ? 'Let the other device join your hotspot. Your cloth then hangs '
                  'on its screen, or it can scan this.'
            : 'On the same Wi-Fi, your cloth is already hanging on their '
                  'screen. If not, let them scan this.',
        code: making ? null : ks.invite.value,
        making: making ? 'Making a Wi-Fi' : 'Making the code',
        below: _below(context),
      ),
    ),
  );

  List<Widget> _below(BuildContext context) {
    final d = context.dyes;
    final hosted = ks.hosted.value;
    final address = ks.me.value?.addresses.firstOrNull;
    final port = ks.me.value?.controlPort;
    final support = Type.support.copyWith(color: d.onField2);
    final iPhone = [
      const SizedBox(height: 16),
      KsButton(
        'From an iPhone',
        kind: Kind.tone,
        onWall: true,
        onPressed: making ? null : () => openDoor(context, const []),
      ),
      const SizedBox(height: 8),
      Text(
        'Or from anything else without KarlShare. It opens a page instead.',
        style: support,
      ),
      if (ks.app.value != null) ...[
        const SizedBox(height: 16),
        KsButton(
          'Give KarlShare',
          kind: Kind.tone,
          onWall: true,
          onPressed: making ? null : () => openGive(context),
        ),
        const SizedBox(height: 8),
        Text(
          'Puts the app on an Android phone, straight from this one.',
          style: support,
        ),
      ],
    ];
    if (hosted != null) {
      return [
        Text(
          'If it does not join by itself',
          style: Type.name.copyWith(color: d.onField),
        ),
        const SizedBox(height: 6),
        WifiWords(ssid: hosted.ssid!, password: hosted.password!),
        ...iPhone,
        const SizedBox(height: 16),
        KsButton(
          'Use the shared Wi-Fi instead',
          kind: Kind.tone,
          onWall: true,
          onPressed: () async {
            await ks.unhost();
            ks.createInvite();
          },
        ),
      ];
    }
    return [
      if (problem case final problem?) ...[
        WifiTrouble(problem, onRetry: makeWifi),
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
      ...iPhone,
      ...makeInstead(
        'Makes a Wi-Fi between the two phones. Often faster than a shared one.',
      ),
    ];
  }
}
