import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart';

import 'android.dart';
import 'ks.dart';

/// What two phones are about to do.
enum Purpose {
  /// Make a Wi-Fi for the other one.
  host,

  /// Read the code on the other one, and join the Wi-Fi it speaks of.
  scan,

  /// Join a Wi-Fi whose code was read already.
  join,
}

/// Something Android wants switched on, or wants a yes for.
enum Need { wifi, nearby, location, camera }

/// Asks Android. Tests put another in its place.
class Permissions {
  const Permissions();

  Permission _of(Need n) => switch (n) {
    Need.nearby => Permission.nearbyWifiDevices,
    Need.location => Permission.location,
    Need.camera => Permission.camera,
    Need.wifi => throw ArgumentError('Wi-Fi is a switch'),
  };

  Future<bool> has(Need n) => _of(n).isGranted;

  /// Shows Android's question. Once the answer was no twice, Android does not
  /// show it any more, and only its settings help.
  Future<({bool yes, bool settled})> ask(Need n) async {
    final s = await _of(n).request();
    return (yes: s.isGranted, settled: s.isPermanentlyDenied);
  }

  Future<void> open(String settings) => Android.instance.openSettings(settings);
}

/// Follows what is still missing for a [Purpose], while the person switches
/// things on, here or in the settings.
class Readiness extends ChangeNotifier with WidgetsBindingObserver {
  Readiness(this.ks, this.purpose)
    : needs = [
        if (Ks.isAndroid)
          ...switch (purpose) {
            Purpose.host => [
              ks.androidVersion >= 33 ? Need.nearby : Need.location,
              Need.wifi,
            ],
            Purpose.scan => const [Need.camera, Need.wifi],
            Purpose.join => const [Need.wifi],
          },
      ] {
    WidgetsBinding.instance.addObserver(this);
    ks.wifi.addListener(notifyListeners);
  }

  final Ks ks;
  final Purpose purpose;

  /// In the order they are asked for.
  final List<Need> needs;

  final _allowed = <Need>{};
  final _settled = <Need>{};
  bool _gone = false;

  bool has(Need n) => switch (n) {
    // The code may be of a device on the network we are on already.
    Need.wifi =>
      ks.wifi.value.wifi || purpose == Purpose.scan && ks.wifi.value.connected,
    Need.location => _allowed.contains(n) && ks.wifi.value.location,
    _ => _allowed.contains(n),
  };

  /// A hotspot of the ordinary kind works with the Wi-Fi switched off.
  bool canDoWithout(Need n) => n == Need.wifi && purpose == Purpose.host;

  /// Only the settings of the phone can change this one.
  bool isSettled(Need n) => _settled.contains(n) && !_allowed.contains(n);

  /// The permission is there, and the switch is not on.
  bool isOff(Need n) =>
      n == Need.wifi || n == Need.location && _allowed.contains(n);

  Iterable<Need> get missing => needs.where((n) => !has(n));
  bool get isComplete => missing.isEmpty;
  bool get isEnough => missing.every(canDoWithout);

  Future<void> check() async {
    await ks.refreshWifi();
    for (final n in needs) {
      if (n == Need.wifi) continue;
      await ks.permissions.has(n) ? _allowed.add(n) : _allowed.remove(n);
    }
    if (!_gone) notifyListeners();
  }

  /// Opens the question or the switch for [n].
  Future<void> fix(Need n) async {
    if (isSettled(n)) return ks.permissions.open('app');
    if (isOff(n)) return ks.permissions.open(n.name);
    final answer = await ks.permissions.ask(n);
    if (_gone) return;
    if (answer.yes) _allowed.add(n);
    if (answer.settled) _settled.add(n);
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) check();
  }

  @override
  void dispose() {
    _gone = true;
    ks.wifi.removeListener(notifyListeners);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
