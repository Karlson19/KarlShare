import 'dart:io';
import 'dart:async';
import 'package:file_selector/file_selector.dart' as system;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:karlshare_engine/karlshare_engine.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:photo_manager_image_provider/photo_manager_image_provider.dart';

import '../core/android.dart';
import '../core/ks.dart';
import '../core/words.dart';
import '../design/parts.dart';
import '../design/theme.dart';

/// Lets someone pick what to send: the system's own window on a computer, our
/// pages on a phone. Null or empty when they changed their mind.
Future<List<SourceItem>?> chooseFiles(
  BuildContext context, {
  String? to,
}) async {
  if (!Ks.isPhone) {
    final files = await system.openFiles();
    if (!context.mounted) return null;
    return itemsFound(context, [for (final f in files) f.path]);
  }
  return Navigator.of(context).push<List<SourceItem>>(
    MaterialPageRoute(builder: (_) => ChoosePage(to: to)),
  );
}

Future<List<SourceItem>> chooseFolder() async {
  final path = await system.getDirectoryPath();
  return path == null ? const [] : itemsFromPaths([path]);
}

/// Files and folders keep their own name on the other device. What is not there
/// is left out: some file windows accept a name that was typed wrong.
List<SourceItem> itemsFromPaths(List<String> paths) => [
  for (final p in paths)
    if (p.isNotEmpty &&
        FileSystemEntity.typeSync(p) != FileSystemEntityType.notFound)
      SourceItem(location: p, name: _baseName(p)),
];

/// The same, and says so when nothing is left.
List<SourceItem> itemsFound(BuildContext context, List<String> paths) {
  final items = itemsFromPaths(paths);
  if (items.isEmpty && paths.isNotEmpty) {
    say(context, 'That file could not be found.');
  }
  return items;
}

String _baseName(String path) {
  final parts = path.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

/// One thing ticked in any of the tabs.
class _Pick {
  _Pick(this.items, {this.asset});

  /// Null until it has been looked up.
  List<SourceItem>? items;
  final AssetEntity? asset;

  int get size =>
      items?.fold<int>(0, (n, i) => n + (i.size > 0 ? i.size : 0)) ?? 0;
}

class Picks extends ChangeNotifier {
  final Map<String, _Pick> _all = {};
  bool _gone = false;

  int get length => _all.length;
  bool has(String key) => _all.containsKey(key);
  int get bytes => _all.values.fold(0, (n, p) => n + p.size);

  void toggleItems(String key, List<SourceItem> items) {
    if (_all.remove(key) == null) _all[key] = _Pick(items);
    notifyListeners();
  }

  void add(List<SourceItem> items) {
    for (final i in items) {
      _all[i.location] = _Pick([i]);
    }
    notifyListeners();
  }

  void toggleAssets(List<AssetEntity> assets) {
    final all = assets.every((a) => has(a.id));
    for (final a in assets) {
      if (all) {
        _all.remove(a.id);
      } else {
        _all[a.id] ??= _Pick(null, asset: a);
      }
    }
    notifyListeners();
    if (!all) unawaited(_measure(assets));
  }

  /// Looks up names and sizes in the background, so the total is there when
  /// someone looks for it. An iPhone only does this at the end, because there
  /// it means copying the original.
  Future<void> _measure(List<AssetEntity> assets) async {
    if (!Ks.isAndroid) return;
    final byUri = {for (final a in assets) _uri(a): a.id};
    final items = await Android.instance.describe(byUri.keys.toList());
    for (final i in items) {
      _all[byUri[i.location]]?.items = [i];
    }
    if (!_gone) notifyListeners();
  }

  static String _uri(AssetEntity a) => switch (a.type) {
    AssetType.video => 'content://media/external/video/media/${a.id}',
    AssetType.audio => 'content://media/external/audio/media/${a.id}',
    _ => 'content://media/external/images/media/${a.id}',
  };

  /// Everything, ready to send. What cannot be read any more is left out.
  Future<List<SourceItem>> resolve() async {
    final waiting = [
      for (final p in _all.values)
        if (p.items == null && p.asset != null) p,
    ];
    if (Ks.isAndroid) {
      await _measure([for (final p in waiting) p.asset!]);
    } else {
      for (final p in waiting) {
        final file = await p.asset!.originFile;
        if (file == null) continue;
        final title = await p.asset!.titleAsync;
        p.items = [
          SourceItem(
            location: file.path,
            name: title.isEmpty ? _baseName(file.path) : title,
          ),
        ];
      }
    }
    return [for (final p in _all.values) ...?p.items];
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

class ChoosePage extends StatefulWidget {
  const ChoosePage({super.key, this.to});

  /// Who gets them, when that is known already.
  final String? to;

  @override
  State<ChoosePage> createState() => _ChoosePageState();
}

class _ChoosePageState extends State<ChoosePage> {
  final _picks = Picks();
  bool _busy = false;

  @override
  void dispose() {
    _picks.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    setState(() => _busy = true);
    final items = await _picks.resolve();
    if (!mounted) return;
    setState(() => _busy = false);
    if (items.isEmpty) return say(context, 'Those files cannot be read.');
    Navigator.pop(context, items);
  }

  @override
  Widget build(BuildContext context) {
    final android = Ks.isAndroid;
    final tabs = <(String, Widget)>[
      ('Photos', _MediaTab(_picks, RequestType.image)),
      ('Videos', _MediaTab(_picks, RequestType.video)),
      ('Files', _FilesTab(_picks)),
      if (android) ('Apps', _AppsTab(_picks)),
      if (android) ('Music', _MusicTab(_picks)),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        backgroundColor: context.dyes.surface,
        appBar: AppBar(
          backgroundColor: context.dyes.surface,
          leading: IconButton(
            icon: const Icon(Icons.close_rounded),
            tooltip: 'Close',
            onPressed: () => Navigator.maybePop(context),
          ),
          title: Text(widget.to == null ? 'Choose files' : 'To ${widget.to}'),
          bottom: TabBar(
            isScrollable: true,
            tabs: [for (final (name, _) in tabs) Tab(text: name)],
          ),
        ),
        body: Column(
          children: [
            Expanded(
              child: TabBarView(
                children: [for (final (_, w) in tabs) _Keep(w)],
              ),
            ),
            _Tray(_picks, to: widget.to, busy: _busy, onDone: _done),
          ],
        ),
      ),
    );
  }
}

/// Keeps a tab's place while another one is open.
class _Keep extends StatefulWidget {
  const _Keep(this.child);
  final Widget child;

  @override
  State<_Keep> createState() => _KeepState();
}

class _KeepState extends State<_Keep> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// How much is chosen, and the way on. Always there, so the pictures above it
/// never jump.
class _Tray extends StatelessWidget {
  const _Tray(this.picks, {this.to, required this.busy, required this.onDone});

  final Picks picks;
  final String? to;
  final bool busy;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    return ListenableBuilder(
      listenable: picks,
      builder: (context, _) {
        final n = picks.length, bytes = picks.bytes;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: d.surface,
            border: Border(top: BorderSide(color: d.line)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            n == 0 ? 'Nothing chosen' : '$n chosen',
                            style: Type.name.copyWith(
                              color: n == 0 ? d.ink2 : d.ink,
                            ),
                          ),
                          if (bytes > 0)
                            Text(
                              sizeText(bytes),
                              style: Type.support.copyWith(color: d.ink2),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  KsButton(
                    busy
                        ? 'Getting ready'
                        : to == null
                        ? 'Next'
                        : 'Send',
                    onPressed: n == 0 || busy ? null : onDone,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ---- photos and videos ------------------------------------------------------

/// Asks for the library and reads it a page at a time.
mixin _Library<T extends StatefulWidget> on State<T> {
  RequestType get kind;

  PermissionState? access;
  AssetPathEntity? _album;
  final List<AssetEntity> assets = [];
  bool loading = true;
  bool _more = true;
  static const _page = 180;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  /// Photos and videos are one question. Asked for alone, the first would keep
  /// Android from ever asking for the other.
  RequestType get _asked =>
      kind == RequestType.audio ? kind : RequestType.common;

  Future<void> load() async {
    if (kind != RequestType.audio) await context.ks.seeBothKinds();
    final got = await PhotoManager.requestPermissionExtend(
      requestOption: PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: _asked,
          mediaLocation: false,
        ),
      ),
    );
    if (!mounted) return;
    access = got;
    if (got.hasAccess) {
      final albums = await PhotoManager.getAssetPathList(
        type: kind,
        onlyAll: true,
        filterOption: FilterOptionGroup(
          orders: [const OrderOption(type: OrderOptionType.createDate)],
        ),
      );
      _album = albums.firstOrNull;
      assets.clear();
      _more = _album != null;
      await next();
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> allowMore() async {
    await PhotoManager.presentLimited(type: _asked);
    await load();
  }

  bool _reading = false;

  Future<void> next() async {
    if (_reading || !_more) return;
    _reading = true;
    final page = await _album!.getAssetListRange(
      start: assets.length,
      end: assets.length + _page,
    );
    _reading = false;
    _more = page.length == _page;
    if (mounted) setState(() => assets.addAll(page));
  }

  Widget? notReady(String what) {
    if (loading) return const _Waiting();
    if (!access!.hasAccess) {
      return Blank(
        title: 'KarlShare cannot see your $what',
        help:
            'Allow it in the settings of your phone to pick them here. They '
            'stay on your phone until you send them.',
        action: KsButton(
          'Open settings',
          onPressed: () async {
            await PhotoManager.openSetting();
          },
        ),
      );
    }
    if (assets.isEmpty && access == PermissionState.limited) {
      return Blank(
        title: 'You have not allowed any $what yet',
        help:
            'Your phone shows KarlShare only what you picked. Pick some $what, '
            'or allow all of them.',
        action: KsButton('Allow more', onPressed: allowMore),
      );
    }
    if (assets.isEmpty) {
      return Blank(
        title: 'No $what on this phone',
        help: 'Look in Files for anything saved elsewhere.',
      );
    }
    return null;
  }
}

/// Bare threads instead of a spinner while something is read.
class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) => const Center(
    child: SizedBox.square(
      dimension: 28,
      child: CircularProgressIndicator(strokeWidth: 2.5),
    ),
  );
}

class _MediaTab extends StatefulWidget {
  const _MediaTab(this.picks, this.kind);
  final Picks picks;
  final RequestType kind;

  @override
  State<_MediaTab> createState() => _MediaTabState();
}

class _MediaTabState extends State<_MediaTab> with _Library {
  @override
  RequestType get kind => widget.kind;

  @override
  Widget build(BuildContext context) {
    final what = kind == RequestType.image ? 'photos' : 'videos';
    if (notReady(what) case final w?) return w;
    // By day, so that a whole afternoon is one tap.
    final days = <(String, List<AssetEntity>)>[];
    for (final a in assets) {
      final day = dayText(a.createDateTime);
      if (days.isEmpty || days.last.$1 != day) days.add((day, []));
      days.last.$2.add(a);
    }
    final across = (MediaQuery.sizeOf(context).width / 110).round().clamp(3, 8);
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 1600) unawaited(next());
        return false;
      },
      child: CustomScrollView(
        slivers: [
          if (access == PermissionState.limited)
            SliverToBoxAdapter(
              child: KsRow(
                title: 'Only the $what you allowed',
                support: 'Your phone hides the others from KarlShare.',
                trailing: KsButton(
                  'Allow more',
                  kind: Kind.tone,
                  height: 40,
                  onPressed: allowMore,
                ),
              ),
            ),
          for (final (day, list) in days) ...[
            SliverToBoxAdapter(child: _Day(day, list, widget.picks)),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: across,
                  mainAxisSpacing: 3,
                  crossAxisSpacing: 3,
                ),
                itemCount: list.length,
                itemBuilder: (context, i) => _Tile(list[i], widget.picks),
              ),
            ),
          ],
          const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
        ],
      ),
    );
  }
}

class _Day extends StatelessWidget {
  const _Day(this.name, this.assets, this.picks);
  final String name;
  final List<AssetEntity> assets;
  final Picks picks;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 8, 2),
    child: Row(
      children: [
        Expanded(child: Text(name, style: Type.name)),
        ListenableBuilder(
          listenable: picks,
          builder: (context, _) => KsButton(
            assets.every((a) => picks.has(a.id)) ? 'Choose none' : 'Choose all',
            kind: Kind.plain,
            height: 40,
            onPressed: () => picks.toggleAssets(assets),
          ),
        ),
      ],
    ),
  );
}

class _Tile extends StatelessWidget {
  const _Tile(this.asset, this.picks);
  final AssetEntity asset;
  final Picks picks;

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    final picture = Image(
      image: AssetEntityImageProvider(
        asset,
        isOriginal: false,
        thumbnailSize: const ThumbnailSize.square(240),
      ),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) =>
          Icon(Icons.broken_image_outlined, color: d.ink3),
      frameBuilder: (_, child, frame, now) => now
          ? child
          : AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: const Duration(milliseconds: 160),
              child: child,
            ),
    );
    return ListenableBuilder(
      listenable: picks,
      child: picture,
      builder: (context, child) {
        final on = picks.has(asset.id);
        return Semantics(
          label:
              '${asset.type == AssetType.video ? 'Video' : 'Photo'}, '
              '${clockText(asset.createDateTime)}',
          selected: on,
          button: true,
          child: GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              picks.toggleAssets([asset]);
            },
            child: ColoredBox(
              color: on ? d.primary : d.sunk,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedScale(
                    scale: on ? .84 : 1,
                    duration: context.isStill
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    curve: Ease.out,
                    child: child,
                  ),
                  if (asset.type == AssetType.video)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xB3000000),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: Text(
                            _length(asset.duration),
                            style: Type.small.copyWith(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  if (on)
                    Align(
                      alignment: Alignment.topRight,
                      child: Container(
                        width: 26,
                        height: 26,
                        color: d.primary,
                        child: Icon(
                          Icons.check_rounded,
                          size: 20,
                          color: d.onPrimary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static String _length(int s) =>
      '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

// ---- music ------------------------------------------------------------------

class _MusicTab extends StatefulWidget {
  const _MusicTab(this.picks);
  final Picks picks;

  @override
  State<_MusicTab> createState() => _MusicTabState();
}

class _MusicTabState extends State<_MusicTab> with _Library {
  @override
  RequestType get kind => RequestType.audio;

  @override
  Widget build(BuildContext context) {
    if (notReady('music') case final w?) return w;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 1600) unawaited(next());
        return false;
      },
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: assets.length,
        itemBuilder: (context, i) {
          final a = assets[i];
          return _TickRow(
            picks: widget.picks,
            id: a.id,
            title: a.title ?? 'Sound',
            support: _Tile._length(a.duration),
            leading: const Glyph(Icons.music_note_rounded),
            onTap: () => widget.picks.toggleAssets([a]),
          );
        },
      ),
    );
  }
}

/// A picture for something that has none.
class _TickRow extends StatelessWidget {
  const _TickRow({
    required this.picks,
    required this.id,
    required this.title,
    required this.support,
    required this.leading,
    required this.onTap,
  });

  final Picks picks;
  final String id;
  final String title;
  final String support;
  final Widget leading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: picks,
    builder: (context, _) {
      final on = picks.has(id);
      return MergeSemantics(
        child: KsRow(
          leading: leading,
          title: title,
          support: support,
          trailing: Checkbox(value: on, onChanged: (_) => onTap()),
          onTap: onTap,
        ),
      );
    },
  );
}

// ---- apps -------------------------------------------------------------------

class _AppsTab extends StatefulWidget {
  const _AppsTab(this.picks);
  final Picks picks;

  @override
  State<_AppsTab> createState() => _AppsTabState();
}

class _AppsTabState extends State<_AppsTab> {
  List<PhoneApp>? _apps;
  String _find = '';
  static final Map<String, Future<Uint8List?>> _icons = {};

  @override
  void initState() {
    super.initState();
    Android.instance.apps().then((a) {
      if (mounted) setState(() => _apps = a);
    });
  }

  /// A Play Store app comes in pieces, which belong in a folder together.
  static List<SourceItem> _items(PhoneApp a) {
    final name = a.name.replaceAll(RegExp(r'[/\\:*?"<>|]'), ' ').trim();
    if (a.apks.length == 1) {
      return [
        SourceItem(location: a.apks.single, name: '$name.apk', size: a.size),
      ];
    }
    return [
      for (final p in a.apks)
        SourceItem(
          location: p,
          name: '$name/${_baseName(p)}',
          size: p == a.apks.first ? a.size : 0,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final all = _apps;
    if (all == null) return const _Waiting();
    final apps = [
      for (final a in all)
        if (a.name.toLowerCase().contains(_find.toLowerCase())) a,
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
          child: TextField(
            onChanged: (v) => setState(() => _find = v.trim()),
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              hintText: 'Find an app',
              prefixIcon: Icon(Icons.search_rounded),
            ),
          ),
        ),
        Expanded(
          child: apps.isEmpty
              ? Blank(
                  title: 'No app called "$_find"',
                  help: 'Apps that came with the phone are not listed.',
                )
              : ListView.builder(
                  itemCount: apps.length,
                  itemBuilder: (context, i) {
                    final a = apps[i];
                    return _TickRow(
                      picks: widget.picks,
                      id: a.id,
                      title: a.name,
                      support: sizeText(a.size),
                      leading: SizedBox.square(
                        dimension: 44,
                        child: FutureBuilder(
                          future: _icons[a.id] ??= Android.instance.appIcon(
                            a.id,
                          ),
                          builder: (context, s) => s.data == null
                              ? const Glyph(Icons.android_rounded)
                              : Image.memory(s.data!, cacheWidth: 132),
                        ),
                      ),
                      onTap: () => widget.picks.toggleItems(a.id, _items(a)),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// ---- files ------------------------------------------------------------------

class _FilesTab extends StatefulWidget {
  const _FilesTab(this.picks);
  final Picks picks;

  @override
  State<_FilesTab> createState() => _FilesTabState();
}

class _FilesTabState extends State<_FilesTab> {
  final List<SourceItem> _picked = [];
  bool _reading = false;

  Future<void> _pick({required bool folder}) async {
    setState(() => _reading = true);
    final List<SourceItem> got;
    if (Ks.isAndroid) {
      got = folder
          ? await Android.instance.pickFolder()
          : await Android.instance.pickFiles();
    } else {
      got = folder ? await chooseFolder() : await _iosFiles();
    }
    if (!mounted) return;
    widget.picks.add(got);
    setState(() {
      _reading = false;
      for (final i in got) {
        if (!_picked.any((p) => p.location == i.location)) _picked.add(i);
      }
    });
  }

  static Future<List<SourceItem>> _iosFiles() async =>
      itemsFromPaths([for (final f in await system.openFiles()) f.path]);

  @override
  Widget build(BuildContext context) => ListView.builder(
    padding: const EdgeInsets.symmetric(vertical: 8),
    itemCount: _picked.length + 2,
    itemBuilder: (context, i) {
      if (i == 0) {
        return KsRow(
          leading: const Glyph(Icons.file_open_outlined),
          title: 'Choose files',
          support: 'Documents, archives, anything on this phone',
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _reading ? null : () => _pick(folder: false),
        );
      }
      if (i == 1) {
        return KsRow(
          leading: const Glyph(Icons.folder_open_rounded),
          title: 'Choose a folder',
          support: _reading
              ? 'Reading what is inside'
              : 'With everything inside it',
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _reading ? null : () => _pick(folder: true),
        );
      }
      final f = _picked[i - 2];
      return _TickRow(
        picks: widget.picks,
        id: f.location,
        title: _baseName(f.name),
        support: f.size >= 0 ? sizeText(f.size) : 'Folder',
        leading: Glyph(glyphFor(f.name)),
        onTap: () => widget.picks.toggleItems(f.location, [f]),
      );
    },
  );
}

/// An icon for a kind of file.
IconData glyphFor(String name) {
  final dot = name.lastIndexOf('.');
  final end = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  return switch (end) {
    'jpg' ||
    'jpeg' ||
    'png' ||
    'gif' ||
    'webp' ||
    'heic' ||
    'bmp' ||
    'svg' ||
    'dng' => Icons.image_outlined,
    'mp4' ||
    'mkv' ||
    'mov' ||
    'avi' ||
    'webm' ||
    '3gp' ||
    'm4v' => Icons.movie_outlined,
    'mp3' ||
    'm4a' ||
    'wav' ||
    'flac' ||
    'ogg' ||
    'opus' ||
    'aac' => Icons.music_note_rounded,
    'apk' || 'apks' => Icons.android_rounded,
    'zip' ||
    'rar' ||
    '7z' ||
    'tar' ||
    'gz' ||
    'xz' => Icons.folder_zip_outlined,
    'pdf' ||
    'doc' ||
    'docx' ||
    'txt' ||
    'odt' ||
    'rtf' ||
    'md' ||
    'epub' => Icons.description_outlined,
    'xls' || 'xlsx' || 'csv' || 'ods' => Icons.table_chart_outlined,
    'ppt' || 'pptx' || 'odp' => Icons.slideshow_outlined,
    _ => Icons.insert_drive_file_outlined,
  };
}
