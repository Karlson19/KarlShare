import 'package:karlshare_engine/karlshare_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../core/android.dart';
import '../core/ks.dart';
import '../core/needs.dart';
import '../core/words.dart';
import '../design/cloth.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'choose.dart';
import 'code.dart';
import 'ready.dart';
import 'scan.dart';
import 'transfer.dart';

/// Puts [items] on a page that an iPhone, or anything else without KarlShare,
/// can open in its browser. When that page is open already, they are added.
Future<void> openDoor(BuildContext context, List<SourceItem> items) async {
  final ks = context.ks;
  if (_DoorPageState._route case final open?) {
    ks.offerMore(items);
    Navigator.of(context).popUntil((r) => r == open || r.isFirst);
    return;
  }
  Widget page(BuildContext _) => DoorPage(items);
  await (MakesWifi.isNeeded(ks)
      ? whenReady<void>(context, Purpose.host, page)
      : Navigator.of(context).push<void>(MaterialPageRoute(builder: page)));
}

/// What a camera reads as "join this Wi-Fi".
String wifiCode(Hosted h) {
  String safe(String s) =>
      s.replaceAllMapped(RegExp(r'[\\;,":]'), (m) => '\\${m[0]}');
  return 'WIFI:T:WPA;S:${safe(h.ssid!)};P:${safe(h.password!)};;';
}

class DoorPage extends StatefulWidget {
  const DoorPage(this.items, {super.key});
  final List<SourceItem> items;

  @override
  State<DoorPage> createState() => _DoorPageState();
}

class _DoorPageState extends State<DoorPage> with MakesWifi {
  static Route<void>? _route;

  /// The other one is on the Wi-Fi this phone made, says the person.
  bool _joined = false;

  @override
  void initState() {
    super.initState();
    ks.openDoor(widget.items);
    makeIfNeeded();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route ??= ModalRoute.of(context);
  }

  @override
  void dispose() {
    _route = null;
    ks.closeDoor();
    super.dispose();
  }

  Future<void> _add() async {
    final items = await chooseFiles(context);
    if (items != null && items.isNotEmpty) ks.offerMore(items);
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
        final door = ks.door.value, hosted = ks.hosted.value;
        final here = [
          for (final g in door?.guests ?? const <GuestView>[])
            if (g.here) g,
        ];
        final joining = hosted != null && !_joined && here.isEmpty;
        final offline = !making && door != null && door.addresses.isEmpty;
        final (title, lead) = _words(door, here, joining: joining);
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
          below: joining
              ? _joining(context, hosted)
              : offline
              ? _offline()
              : _open(context, door, here),
        );
      },
    ),
  );

  (String, String) _words(
    DoorView? door,
    List<GuestView> here, {
    required bool joining,
  }) {
    final n = door?.fileCount ?? ks.offered.length;
    final what = '${count(n, 'file')}, ${sizeText(door?.totalBytes ?? 0)}';
    if (here.isNotEmpty) {
      final (they, are) = here.length == 1
          ? ('It', 'it is')
          : ('They', 'they are');
      return (
        here.length == 1
            ? '${here.first.name} is here'
            : '${here.length} devices are here',
        '$they can ${n > 0 ? 'save your ${count(n, 'file')} and send some back' : 'send you files now'}. '
            'Keep this open until $are done.',
      );
    }
    if (joining) {
      return (
        'First, join this Wi-Fi',
        'Point the camera of the iPhone at this code and tap Join. It needs no '
            'internet.',
      );
    }
    if (door != null && door.addresses.isEmpty && !making) {
      return (
        'No network yet',
        'Connect this ${Ks.isPhone ? 'phone' : 'computer'} and the iPhone to '
            'the same Wi-Fi. The code then appears here.',
      );
    }
    final first = ks.wifi.value.hotspot && ks.hosted.value == null
        ? 'Let it join your hotspot, then point its camera here. '
        : 'Point its camera here. ';
    return (
      'Scan this with the iPhone',
      '$first${door?.reading ?? true
          ? 'A page opens, no app needed.'
          : n > 0
          ? 'A page opens with your $what.'
          : 'A page opens that can send you anything.'}',
    );
  }

  List<Widget> _joining(BuildContext context, Hosted hosted) => [
    KsButton('It has joined', onPressed: () => setState(() => _joined = true)),
    const SizedBox(height: 24),
    Text(
      'If the camera does not offer it',
      style: Type.name.copyWith(color: context.dyes.onField),
    ),
    const SizedBox(height: 6),
    WifiWords(ssid: hosted.ssid!, password: hosted.password!),
  ];

  /// Nothing else on this screen works before there is a network.
  List<Widget> _offline() => [
    if (problem case final problem?)
      WifiTrouble(problem, onRetry: makeWifi)
    else
      ...makeInstead('Makes a Wi-Fi that the iPhone joins.', main: true),
  ];

  List<Widget> _open(
    BuildContext context,
    DoorView? door,
    List<GuestView> here,
  ) {
    final d = context.dyes;
    final support = Type.support.copyWith(color: d.onField2);
    final strong = Type.name.copyWith(color: d.onField);
    final hosted = ks.hosted.value;
    final guests = door?.guests ?? const <GuestView>[];
    return [
      if (problem case final problem?) ...[
        WifiTrouble(problem, onRetry: makeWifi),
        const SizedBox(height: 20),
      ],
      for (final g in guests)
        _Guest(g, _parcelOf(g), offers: (door?.fileCount ?? 0) > 0),
      if (guests.isNotEmpty) const SizedBox(height: 16),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          if (guests.isNotEmpty)
            KsButton(
              'Done',
              onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
            ),
          KsButton(
            ks.offered.isEmpty ? 'Put files on the page' : 'Add files',
            kind: Kind.tone,
            onWall: true,
            onPressed: _add,
          ),
          if (hosted != null && here.isEmpty)
            KsButton(
              'Show the Wi-Fi code',
              kind: Kind.tone,
              onWall: true,
              onPressed: () => setState(() => _joined = false),
            ),
        ],
      ),
      if ((door?.missing ?? 0) > 0) ...[
        const SizedBox(height: 16),
        Text(
          '${count(door!.missing, 'file is', 'files are')} no longer where '
          'you picked ${door.missing == 1 ? 'it' : 'them'}, and left out.',
          style: Type.support.copyWith(color: d.fail),
        ),
      ],
      if (door?.addresses.firstOrNull case final address?) ...[
        const SizedBox(height: 20),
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
      const SizedBox(height: 12),
      Text(
        'Works with any phone or computer. '
        '${hosted != null ? 'Only those who join this Wi-Fi can reach it.' : 'Between two KarlShares files are locked on the way. A page cannot '
                  'do that, so use a Wi-Fi you trust.'}',
        style: support,
      ),
      if (hosted == null && here.isEmpty)
        ...makeInstead(
          'Makes a Wi-Fi of its own, for when the iPhone is not on yours.',
        ),
    ];
  }

  /// What it is doing now, or else what it took.
  Parcel? _parcelOf(GuestView g) {
    Parcel? took;
    for (final p in ks.parcels.value) {
      if (p.view.peerId != g.id) continue;
      if (p.view.state.isLive) return p;
      if (p.view.outgoing) took ??= p;
    }
    return took;
  }
}

class _Guest extends StatelessWidget {
  const _Guest(this.guest, this.parcel, {required this.offers});

  final GuestView guest;
  final Parcel? parcel;
  final bool offers;

  @override
  Widget build(BuildContext context) {
    final p = parcel, d = context.dyes;
    if (p == null) return _row(context, _idle, d.onField2);
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final v = p.view;
        final files = count(v.fileCount, 'file');
        final percent = '${(v.progress * 100).floor()}%';
        return _row(
          context,
          switch (v.state) {
            TransferState.active =>
              '${v.outgoing ? 'Saving' : 'Sending you'} $files, $percent',
            TransferState.paused => 'Paused at $percent',
            TransferState.reconnecting => 'Its page is closed or asleep',
            _ when v.outgoing && v.doneFiles > 0 =>
              'Has ${count(v.doneFiles, 'file')} of yours',
            _ => _idle,
          },
          d.onField2,
          onTap: () => showParcel(context, p),
        );
      },
    );
  }

  String get _idle => !guest.here
      ? 'Left the page'
      : offers
      ? 'Is looking at your files'
      : 'Has the page open';

  Widget _row(
    BuildContext context,
    String support,
    Color ink, {
    VoidCallback? onTap,
  }) => KsRow(
    pad: 0,
    leading: Swatch(guest.id, size: 44, faded: !guest.here),
    title: guest.name,
    titleColor: context.dyes.onField,
    support: support,
    trailing: onTap == null
        ? null
        : Icon(Icons.chevron_right_rounded, color: ink),
    onTap: onTap,
  );
}
