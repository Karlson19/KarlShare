import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:karlshare_engine/karlshare_engine.dart';

import '../core/history.dart';
import '../core/ks.dart';
import '../core/open.dart';
import '../core/words.dart';
import '../design/cloth.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'transfer.dart';

/// "12 files to Kofi", with the cloth of whoever was on the other end.
class PastRow extends StatelessWidget {
  const PastRow(this.past, {super.key});
  final Past past;

  @override
  Widget build(BuildContext context) {
    final p = past, d = context.dyes;
    final what = p.fileCount == 1 && p.files.isNotEmpty
        ? p.files.first.name.split('/').last
        : count(p.fileCount, 'file');
    return KsRow(
      leading: Swatch(p.peerId, size: 44),
      title: what,
      support:
          '${p.outgoing ? 'To' : 'From'} ${p.peerName}, ${sizeText(p.bytes)}',
      trailing: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(clockText(p.at), style: Type.small.copyWith(color: d.ink2)),
          if (p.state != TransferState.completed)
            Text('Not all', style: Type.small.copyWith(color: d.fail)),
        ],
      ),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => PastPage(p))),
    );
  }
}

enum _Show { all, received, sent }

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  _Show _show = _Show.all;
  String _find = '';

  bool _fits(Past p) {
    if (_show == _Show.received && p.outgoing) return false;
    if (_show == _Show.sent && !p.outgoing) return false;
    if (_find.isEmpty) return true;
    final f = _find.toLowerCase();
    return p.peerName.toLowerCase().contains(f) ||
        p.files.any((x) => x.name.toLowerCase().contains(f));
  }

  @override
  Widget build(BuildContext context) {
    final history = context.ks.history, d = context.dyes;
    return Scaffold(
      backgroundColor: d.surface,
      appBar: AppBar(backgroundColor: d.surface, title: const Text('History')),
      body: ListenableBuilder(
        listenable: history,
        builder: (context, _) {
          if (history.all.isEmpty) {
            return const Blank(
              title: 'Nothing here yet',
              help:
                  'Everything you send and receive is listed here. The list '
                  'stays on this device.',
            );
          }
          final found = history.all.where(_fits).toList();
          final rows = <Object>[];
          String? day;
          for (final p in found) {
            final name = dayText(p.at);
            if (name != day) rows.add(day = name);
            rows.add(p);
          }
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Column(
                      children: [
                        TextField(
                          onChanged: (v) => setState(() => _find = v.trim()),
                          textInputAction: TextInputAction.search,
                          decoration: const InputDecoration(
                            hintText: 'Find a file or a person',
                            prefixIcon: Icon(Icons.search_rounded),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Choice<_Show>(
                          const {
                            _Show.all: 'All',
                            _Show.received: 'Received',
                            _Show.sent: 'Sent',
                          },
                          value: _show,
                          onChanged: (v) => setState(() => _show = v),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: rows.isEmpty
                        ? Blank(
                            title: 'Nothing found',
                            help: _find.isEmpty
                                ? 'There is nothing of this kind yet.'
                                : 'No file or person matches "$_find".',
                          )
                        : UnderBars(
                            bottom: d.surface,
                            child: ListView.builder(
                              itemCount: rows.length,
                              padding: EdgeInsets.only(
                                bottom:
                                    20 + MediaQuery.paddingOf(context).bottom,
                              ),
                              itemBuilder: (context, i) => switch (rows[i]) {
                                final Past p => Dismissible(
                                  key: ValueKey(p.id),
                                  background: ColoredBox(color: d.sunk),
                                  onDismissed: (_) {
                                    history.remove(p);
                                    say(context, 'Removed from the list');
                                  },
                                  child: PastRow(p),
                                ),
                                final Object day => Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    18,
                                    20,
                                    4,
                                  ),
                                  child: Text('$day', style: Type.title),
                                ),
                              },
                            ),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// One finished transfer and its files.
class PastPage extends StatelessWidget {
  const PastPage(this.past, {super.key});
  final Past past;

  @override
  Widget build(BuildContext context) {
    final p = past, d = context.dyes, wide = context.isWide;
    final edge = wide ? 40.0 : 20.0;
    final saved = p.files.map((f) => f.path).nonNulls.firstOrNull;
    final speed = p.seconds > 0 ? p.bytes / p.seconds : 0.0;
    return Scaffold(
      backgroundColor: d.field,
      appBar: wallBar(
        context,
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded),
            tooltip: 'Remove from the list',
            onPressed: () {
              context.ks.history.remove(p);
              Navigator.pop(context);
            },
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(edge, 4, edge, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Headline('${p.outgoing ? 'To' : 'From'} ${p.peerName}'),
                      const SizedBox(height: 6),
                      Text(
                        '${dayText(p.at)} at ${clockText(p.at)}. '
                        '${sizeText(p.bytes)}'
                        '${speed > 1e5 ? ' in ${tookText(p.seconds)}, at ${speedText(speed)}' : ''}.',
                        style: Type.body.copyWith(color: d.onField2),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: wide ? 120 : 84,
                  width: double.infinity,
                  child: Cloth(
                    id: p.outgoing
                        ? context.ks.me.value?.id ?? p.peerId
                        : p.peerId,
                    strips: 2,
                  ),
                ),
                if (saved != null && canShowInFolder)
                  Padding(
                    padding: EdgeInsets.fromLTRB(edge, 20, edge, 0),
                    child: KsButton(
                      'Show in folder',
                      onPressed: () => showInFolder(saved),
                    ),
                  ),
                const SizedBox(height: 24),
              ],
            ),
          ),
          DecoratedSliver(
            decoration: BoxDecoration(
              color: d.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            sliver: SliverPadding(
              padding: const EdgeInsets.only(top: 16),
              sliver: SliverList.builder(
                itemCount:
                    p.files.length + (p.fileCount > p.files.length ? 1 : 0),
                itemBuilder: (context, i) => i == p.files.length
                    ? Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: edge,
                          vertical: 20,
                        ),
                        child: Text(
                          'and ${count(p.fileCount - p.files.length, 'more file')}',
                          style: Type.support.copyWith(color: d.ink2),
                        ),
                      )
                    : _PastFileRow(p.files[i], edge),
              ),
            ),
          ),
          SliverFillRemaining(
            hasScrollBody: false,
            child: ColoredBox(color: d.surface),
          ),
        ],
      ),
    );
  }
}

class _PastFileRow extends StatelessWidget {
  const _PastFileRow(this.file, this.edge);
  final PastFile file;
  final double edge;

  @override
  Widget build(BuildContext context) {
    final path = file.path;
    final here = path != null && File(path).existsSync();
    final gone = path != null && !here;
    final name = file.name.split('/').last;
    return KsRow(
      pad: edge,
      leading: FilePicture(name: name, path: here ? path : null),
      title: name,
      titleColor: gone ? context.dyes.ink2 : null,
      support: gone
          ? '${sizeText(file.size)}, moved or deleted since'
          : sizeText(file.size),
      onTap: here
          ? () async {
              if (!await openFile(path) && context.mounted) {
                say(context, 'Nothing on this device opens that file.');
              }
            }
          : null,
    );
  }
}
