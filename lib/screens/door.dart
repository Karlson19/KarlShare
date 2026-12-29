import 'package:flutter/services.dart';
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
import 'give.dart';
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
  // There is one page. Files on it take the place of KarlShare itself.
  if (GivePage.isOpen) Navigator.of(context).popUntil((r) => r.isFirst);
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
    ks.openDoor(this, widget.items);
    ks.parcels.addListener(_feel);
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
    ks.parcels.removeListener(_feel);
    ks.closeDoor(this);
    super.dispose();
  }

  final _felt = <String>{};

  /// No other screen opens when something has arrived, so the hand is told.
  void _feel() {
    for (final p in ks.parcels.value) {
      final v = p.view, state = v.state;
      final arrived = state == TransferState.completed;
      if (!v.viaBrowser || v.outgoing) continue;
      if (!arrived && state != TransferState.failed) continue;
      if (!_felt.add('${p.id} ${state.name}')) continue;
      if (_route?.isCurrent != true) continue;
      arrived ? HapticFeedback.heavyImpact() : HapticFeedback.vibrate();
    }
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
      final one = here.length == 1;
      return (
        // Both fit on one line, so the code stays where it is for the next one.
        one ? '${here.first.name} is here' : '${here.length} are here',
        '${one ? 'It' : 'They'} can ${n > 0 ? 'save or send' : 'send you files'} '
            'now. Keep this open: others can scan it too.',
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
    final guests = _guests(door);
    return [
      if (problem case final problem?) ...[
        WifiTrouble(problem, onRetry: makeWifi),
        const SizedBox(height: 20),
      ],
      for (final (g, moved) in guests)
        GuestRow(
          g,
          moved,
          offers: (door?.fileCount ?? 0) > 0,
          key: ValueKey(g.id),
        ),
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

  /// Everyone with what they took and sent. The newest is next to the code:
  /// whoever has just scanned it looks there. Those who left are at the end,
  /// and gone when nothing moved.
  List<(GuestView, List<Parcel>)> _guests(DoorView? door) {
    final all = [
      for (final g in (door?.guests ?? const <GuestView>[]).reversed)
        (
          g,
          [
            for (final p in ks.parcels.value)
              if (p.view.peerId == g.id && !_isNothing(p.view)) p,
          ],
        ),
    ];
    return [
      ...all.where((x) => x.$1.here),
      ...all.where((x) => !x.$1.here && x.$2.isNotEmpty),
    ];
  }

  /// It began to save something, and thought better of it.
  static bool _isNothing(TransferView v) =>
      v.outgoing && v.state.isFinal && v.doneFiles == 0;
}

/// One device that has the page open, and how far it is.
class GuestRow extends StatelessWidget {
  const GuestRow(
    this.guest,
    this.moved, {
    super.key,
    required this.offers,
    this.gift = false,
  });

  final GuestView guest;

  /// Newest first.
  final List<Parcel> moved;
  final bool offers;

  /// It is here for KarlShare itself.
  final bool gift;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge(moved),
    builder: (context, _) {
      final d = context.dyes;
      final live = _first((s) => s.isLive);
      final stuck = _first(
        (s) => s == TransferState.failed || s == TransferState.interrupted,
      );
      final failed = live == null && stuck != null;
      final row = KsRow(
        pad: 0,
        leading: Swatch(guest.id, size: 44, faded: !guest.here),
        title: guest.name,
        titleColor: d.onField,
        support: live != null
            ? _doing(live.view)
            : failed
            ? troubleOf(stuck.view).title
            : _did(),
        supportColor: failed ? d.fail : d.onField2,
        trailing: moved.isEmpty
            ? null
            : Icon(Icons.chevron_right_rounded, color: d.onField2),
        onTap: switch (moved) {
          [] => null,
          [final only] => () => showParcel(context, only),
          _ => () => showGuest(context, guest, moved),
        },
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Read out when it is over, and not at every percent.
          Semantics(container: true, liveRegion: live == null, child: row),
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Ease.out,
            alignment: Alignment.topCenter,
            child: live == null
                ? const SizedBox(width: double.infinity)
                : _strip(context, live.view),
          ),
        ],
      );
    },
  );

  Parcel? _first(bool Function(TransferState) fits) {
    for (final p in moved) {
      if (fits(p.view.state)) return p;
    }
    return null;
  }

  /// The same cloth as on the page of the one who is waiting for it.
  Widget _strip(BuildContext context, TransferView v) => Padding(
    padding: const EdgeInsets.only(top: 2, bottom: 10),
    child: SizedBox(
      height: 14,
      child: Cloth(
        id: v.outgoing ? context.ks.me.value?.id ?? '' : guest.id,
        picture: v.picture,
        strips: 1,
        resting: v.state != TransferState.active,
      ),
    ),
  );

  String _doing(TransferView v) {
    final percent = '${(v.progress * 100).floor()}%';
    return switch (v.state) {
      TransferState.paused => 'Paused at $percent',
      TransferState.reconnecting => 'Its page is closed or asleep',
      _ when gift && v.outgoing => 'Getting KarlShare, $percent',
      _ =>
        '${v.outgoing ? 'Saving' : 'Sending you'} '
            '${count(v.fileCount, 'file')}, $percent',
    };
  }

  String _did() {
    final sent = moved.where((p) => !p.view.outgoing);
    final gave = sent.fold(0, (n, p) => n + p.view.doneFiles);
    final took = moved
        .where((p) => p.view.outgoing)
        .fold(0, (n, p) => n + p.view.doneFiles);
    return switch ((gave, took)) {
      (0, 0) when sent.isNotEmpty => 'Stopped, nothing arrived',
      (0, 0) when gift => 'Has the page open',
      (0, _) when gift => 'Has KarlShare',
      (0, 0) when offers => 'Is looking at your files',
      (0, 0) => 'Has the page open',
      (0, _) => 'Has ${count(took, 'file')} of yours',
      (_, 0) when sent.length == 1 => _sentYou(sent.first.view),
      (_, 0) => 'Sent you ${count(gave, 'file')}',
      _ => 'Sent you ${count(gave, 'file')}, has $took of yours',
    };
  }
}

String _sentYou(TransferView v) => v.doneFiles < v.fileCount
    ? 'Sent you ${v.doneFiles} of ${count(v.fileCount, 'file')}'
    : 'Sent you ${count(v.doneFiles, 'file')}';

/// All that one of them took and sent, when it was more than once.
Future<void> showGuest(BuildContext context, GuestView g, List<Parcel> moved) =>
    showPanel(context, _GuestSheet(g, moved));

class _GuestSheet extends StatelessWidget {
  const _GuestSheet(this.guest, this.moved);
  final GuestView guest;
  final List<Parcel> moved;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(guest.name, style: Type.big),
          ),
          for (final p in moved)
            ListenableBuilder(
              listenable: p,
              builder: (context, _) => _row(context, p),
            ),
        ],
      ),
    ),
  );

  Widget _row(BuildContext context, Parcel p) {
    final v = p.view;
    final over = v.state.isFinal;
    return KsRow(
      title: v.outgoing
          ? '${over ? 'Has' : 'Is saving'} '
                '${count(over ? v.doneFiles : v.fileCount, 'file')} of yours'
          : over
          ? _sentYou(v)
          : 'Is sending you ${count(v.fileCount, 'file')}',
      support: over
          ? '${sizeText(v.doneBytes)}, ${clockText(v.startedAt)}'
          : shortState(v),
      trailing: Icon(Icons.chevron_right_rounded, color: context.dyes.ink2),
      onTap: () {
        final navigator = Navigator.of(context)..pop();
        showParcel(navigator.context, p);
      },
    );
  }
}
