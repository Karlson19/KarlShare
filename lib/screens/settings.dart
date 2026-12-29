import 'package:file_selector/file_selector.dart' as system;
import 'package:material_ui/material_ui.dart';

import '../core/ks.dart';
import '../core/open.dart';
import '../core/words.dart';
import '../design/cloth.dart';
import '../design/hanging.dart';
import '../design/mark.dart';
import '../design/parts.dart';
import '../design/theme.dart';
import 'give.dart';
import 'line.dart';

/// Kept equal to pubspec.yaml by a test.
const appVersion = '2.0.0';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final Ks _ks = context.ks;
  late final _name = TextEditingController(text: _ks.settings.name);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _rename();
    });
  }

  void _rename() {
    if (_name.text.trim().isEmpty) _name.text = _ks.settings.name;
    if (_name.text.trim() != _ks.settings.name) _ks.rename(_name.text);
  }

  @override
  void dispose() {
    _rename();
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _folder() async {
    final path = await system.getDirectoryPath(
      initialDirectory: _ks.saveFolder,
    );
    if (path == null) return;
    await _ks.setSaveFolder(path);
    if (mounted) setState(() {});
  }

  Future<void> _clear() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear the history?'),
        content: const Text(
          'Only the list goes. The files stay where they are.',
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        actions: [
          KsButton(
            'Keep it',
            kind: Kind.plain,
            height: 48,
            onPressed: () => Navigator.pop(context, false),
          ),
          KsButton(
            'Clear',
            height: 48,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (sure == true) _ks.history.clear();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dyes;
    final settings = _ks.settings;
    return Scaffold(
      backgroundColor: d.surface,
      appBar: AppBar(
        backgroundColor: d.field,
        foregroundColor: d.onField,
        title: const Text('Settings'),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          settings,
          _ks.peers,
          _ks.history,
          _ks.me,
          _ks.app,
        ]),
        builder: (context, _) {
          final known = [
            for (final p in _ks.peers.value)
              if (p.paired) p,
          ];
          return UnderBars(
            bottom: d.surface,
            child: ListView(
              padding: EdgeInsets.only(
                bottom: 32 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                ColoredBox(
                  color: d.field,
                  child: Column(
                    children: [
                      const Rod(),
                      _Middle(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 36),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_ks.me.value case final me?)
                                HangingCloth(me.id, width: 112, height: 190),
                              const SizedBox(width: 22),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 24),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Your name for others',
                                        style: Type.label.copyWith(
                                          color: d.onField,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      TextField(
                                        controller: _name,
                                        focusNode: _focus,
                                        maxLength: 40,
                                        style: Type.name,
                                        textInputAction: TextInputAction.done,
                                        onSubmitted: (_) => _rename(),
                                        decoration: InputDecoration(
                                          counterText: '',
                                          fillColor: d.fieldRaised,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                _Middle(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 12),
                      SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                        ),
                        title: Text(
                          'Let others see this device',
                          style: Type.name,
                        ),
                        subtitle: Text(
                          settings.visible
                              ? 'Anyone nearby with KarlShare can ask to send you '
                                    'files. Nothing arrives without your yes.'
                              : 'Only people who scan your code can reach you.',
                          style: Type.support.copyWith(color: d.ink2),
                        ),
                        value: settings.visible,
                        onChanged: _ks.setVisible,
                      ),
                      KsRow(
                        title: 'Received files go to',
                        support: _ks.saveFolder,
                        trailing: canShowInFolder
                            ? KsButton(
                                'Change',
                                kind: Kind.tone,
                                height: 40,
                                onPressed: _folder,
                              )
                            : null,
                      ),
                      const _Head('Look'),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Choice<ThemeMode>(
                          const {
                            ThemeMode.system: 'Automatic',
                            ThemeMode.light: 'Light',
                            ThemeMode.dark: 'Dark',
                          },
                          value: settings.theme,
                          onChanged: (v) => settings.theme = v,
                        ),
                      ),
                      const _Head('Devices you have met'),
                      if (known.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Text(
                            'After you exchange files with a device once, it is '
                            'listed here and you no longer compare digits.',
                            style: Type.support.copyWith(color: d.ink2),
                          ),
                        )
                      else
                        for (final p in known)
                          KsRow(
                            leading: Swatch(p.id, size: 44),
                            title: p.name,
                            support:
                                osText(p.os) +
                                (p.alwaysAccept
                                    ? ', accepted without asking'
                                    : ''),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => showPeer(context, p),
                          ),
                      const _Head('Privacy'),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'Files go straight from one device to the other, '
                          'encrypted. They never touch the internet. KarlShare has '
                          'no account, no adverts and no tracking.',
                          style: Type.support.copyWith(color: d.ink2),
                        ),
                      ),
                      const SizedBox(height: 8),
                      KsRow(
                        title: 'Clear the history',
                        support: _ks.history.all.isEmpty
                            ? 'It is empty'
                            : count(_ks.history.all.length, 'transfer'),
                        onTap: _ks.history.all.isEmpty ? null : _clear,
                      ),
                      const _Head('About'),
                      if (_ks.app.value != null)
                        KsRow(
                          title: 'Give KarlShare to someone',
                          support:
                              'From this device to their Android phone, '
                              'without using data',
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => openGive(context),
                        ),
                      KsRow(
                        leading: const MarkTile(),
                        title: 'KarlShare $appVersion',
                        support: 'Built by Karlson Achegeba in Ghana',
                        trailing: KsButton(
                          'Licences',
                          kind: Kind.tone,
                          height: 40,
                          onPressed: () => showLicensePage(
                            context: context,
                            applicationName: 'KarlShare',
                            applicationVersion: appVersion,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Lines stay short enough to read on a wide screen.
class _Middle extends StatelessWidget {
  const _Middle({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: child,
    ),
  );
}

class _Head extends StatelessWidget {
  const _Head(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 32, 20, 10),
    child: Semantics(header: true, child: Text(text, style: Type.title)),
  );
}
