import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:karlshare_engine/karlshare_engine.dart';

import 'core/ks.dart';
import 'design/theme.dart';
import 'screens/choose.dart';
import 'screens/home.dart';
import 'screens/scan.dart';
import 'screens/transfer.dart';
import 'screens/welcome.dart';
import 'screens/who.dart';

class KarlShareApp extends StatefulWidget {
  const KarlShareApp(this.ks, {super.key});
  final Ks ks;

  @override
  State<KarlShareApp> createState() => _KarlShareAppState();
}

class _KarlShareAppState extends State<KarlShareApp> {
  final _navigator = GlobalKey<NavigatorState>();
  Ks get ks => widget.ks;

  BuildContext? get _here => _navigator.currentState?.overlay?.context;

  @override
  void initState() {
    super.initState();
    ks
      ..onShow = _show
      ..onLink = _onLink;
    ks.shared.addListener(_onShared);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ks.takeLink() case final link?) _onLink(link);
      if (ks.shared.value != null) _onShared();
    });
  }

  @override
  void dispose() {
    ks
      ..onShow = null
      ..onLink = null;
    ks.shared.removeListener(_onShared);
    super.dispose();
  }

  void _show(Parcel p) {
    if (_here case final here? when ks.settings.welcomed) showParcel(here, p);
  }

  /// Something came from another app's share sheet.
  void _onShared() {
    final items = ks.shared.value, here = _here;
    if (items == null || here == null) return;
    open(here, Who(items));
  }

  /// The phone's own camera read a KarlShare code.
  Future<void> _onLink(String link) async {
    if (Invite.parse(link) == null) return;
    final items = await chooseFiles(_here!);
    if (items == null || items.isEmpty) return;
    final here = _here;
    if (here == null || !here.mounted) return;
    final target = await targetFromLink(here, link);
    if (target == null || !here.mounted) return;
    showParcel(here, ks.sendFiles(target, items));
  }

  @override
  Widget build(BuildContext context) => KsScope(
    ks: ks,
    child: ListenableBuilder(
      listenable: ks.settings,
      builder: (context, _) => MaterialApp(
        title: 'KarlShare',
        debugShowCheckedModeBanner: false,
        navigatorKey: _navigator,
        theme: ksTheme(Dyes.light, Brightness.light),
        darkTheme: ksTheme(Dyes.dark, Brightness.dark),
        themeMode: ks.settings.theme,
        builder: (context, child) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value:
                (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                    .copyWith(
                      statusBarColor: Colors.transparent,
                      systemNavigationBarColor: Colors.transparent,
                      systemNavigationBarContrastEnforced: false,
                    ),
            child: child!,
          );
        },
        home: ks.settings.welcomed ? const Home() : const Welcome(),
      ),
    ),
  );
}
