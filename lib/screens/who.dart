import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:karlshare_engine/karlshare_engine.dart';

import '../core/ks.dart';
import '../core/words.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'door.dart';
import 'line.dart';
import 'scan.dart';
import 'transfer.dart';

/// The files are chosen; now, who gets them.
class Who extends StatelessWidget {
  const Who(this.items, {super.key});

  final List<SourceItem> items;

  void _to(BuildContext context, Target target) {
    final ks = context.ks;
    if (identical(ks.shared.value, items)) ks.shared.value = null;
    showParcel(context, ks.sendFiles(target, items), replace: true);
  }

  void _iPhone(BuildContext context) {
    final ks = context.ks;
    if (identical(ks.shared.value, items)) ks.shared.value = null;
    openDoor(context, items);
  }

  Future<void> _scan(BuildContext context) async {
    final target = await scanForTarget(context);
    if (target != null && context.mounted) _to(context, target);
  }

  Future<void> _type(BuildContext context) async {
    final target = await askForAddress(context);
    if (target != null && context.mounted) _to(context, target);
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dyes, wide = context.isWide;
    final edge = wide ? 40.0 : 20.0;
    final bytes = items.fold(0, (n, i) => n + (i.size > 0 ? i.size : 0));
    // A folder is only opened when it is sent, so its size is not known here.
    final known = items.every((i) => i.size >= 0);
    final what = items.length == 1
        ? items.first.name.split('/').last
        : count(items.length, 'file');
    return Wall(
      bar: wallBar(context),
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(edge, 8, edge, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Headline(
                          'Who is it for?',
                          width: box.maxWidth - edge * 2,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          known ? '$what, ${sizeText(bytes)}' : what,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Type.body.copyWith(color: d.onField2),
                        ),
                      ],
                    ),
                  ),
                  PeerLine(
                    cloth: PeerLine.clothFor(
                      context,
                      min(box.maxHeight - (wide ? 330 : 370), 498),
                    ),
                    onPick: (p) => p.outdated
                        ? showPeer(context, p)
                        : _to(context, ToPeer(p.id)),
                  ),
                  const Spacer(),
                  Padding(
                    padding: EdgeInsets.fromLTRB(edge, 24, edge, 8),
                    child: Text(
                      'Not here? Tap Receive on the other device and '
                      '${canScan ? 'scan the code it shows.' : 'type the address it shows.'} '
                      'An iPhone needs no app.',
                      style: Type.support.copyWith(color: d.onField2),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(edge, 4, edge, 20),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        if (canScan)
                          KsButton(
                            'Scan a code',
                            icon: Icons.qr_code_scanner_rounded,
                            onPressed: () => _scan(context),
                          ),
                        KsButton(
                          'To an iPhone',
                          kind: canScan ? Kind.tone : Kind.main,
                          onWall: true,
                          onPressed: () => _iPhone(context),
                        ),
                        KsButton(
                          'Type an address',
                          kind: Kind.tone,
                          onWall: true,
                          onPressed: () => _type(context),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// For networks where nothing can be found by itself and nobody has a camera.
Future<Target?> askForAddress(BuildContext context) => showDialog<Target>(
  context: context,
  builder: (_) => const _AddressDialog(),
);

class _AddressDialog extends StatefulWidget {
  const _AddressDialog();

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  final _text = TextEditingController();
  String? _wrong;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _go() {
    final t = _text.text.trim();
    if (parseAddress(t) == null) {
      return setState(() => _wrong = 'An address looks like 192.168.1.20');
    }
    Navigator.pop(context, ToAddress(t));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Type the address'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('It is under the code on the Receive screen.'),
        const SizedBox(height: 16),
        TextField(
          controller: _text,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: Type.title,
          decoration: InputDecoration(
            hintText: '192.168.1.20',
            errorText: _wrong,
          ),
          onChanged: (_) {
            if (_wrong != null) setState(() => _wrong = null);
          },
          onSubmitted: (_) => _go(),
        ),
      ],
    ),
    actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    actions: [
      KsButton(
        'Cancel',
        kind: Kind.plain,
        height: 48,
        onPressed: () => Navigator.pop(context),
      ),
      KsButton('Connect', height: 48, onPressed: _go),
    ],
  );
}
