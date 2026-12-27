import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the person has chosen. Keeps the names version 1 used, so an update
/// remembers them.
class Settings extends ChangeNotifier {
  Settings._(this._prefs, this._name);

  final SharedPreferences _prefs;
  String _name;

  static Future<Settings> load({String? model}) async {
    final prefs = await SharedPreferences.getInstance();
    final kept = prefs.getString('profile_name')?.trim() ?? '';
    return Settings._(
      prefs,
      kept.isNotEmpty ? kept : model ?? await _deviceName(),
    );
  }

  static Future<String> _deviceName() async {
    try {
      final info = DeviceInfoPlugin();
      if (Platform.isIOS) return (await info.iosInfo).name;
      if (Platform.isMacOS) return (await info.macOsInfo).computerName;
    } on Object {
      // Falls through to the network name.
    }
    final host = Platform.localHostname.split('.').first;
    return host.isEmpty || host == 'localhost' ? 'My device' : host;
  }

  String get name => _name;
  set name(String v) {
    final clean = v.trim();
    if (clean.isEmpty || clean == _name) return;
    _name = clean;
    _prefs.setString('profile_name', clean);
    notifyListeners();
  }

  ThemeMode get theme => switch (_prefs.getString('theme_mode')) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };
  set theme(ThemeMode v) {
    _prefs.setString('theme_mode', v.name);
    notifyListeners();
  }

  bool get visible => _prefs.getBool('visible') ?? true;
  set visible(bool v) {
    _prefs.setBool('visible', v);
    notifyListeners();
  }

  /// Null for the usual place.
  String? get saveFolder => _prefs.getString('save_folder');
  set saveFolder(String? v) {
    v == null
        ? _prefs.remove('save_folder')
        : _prefs.setString('save_folder', v);
    notifyListeners();
  }

  bool get welcomed => _prefs.getBool('welcomed') ?? false;
  void setWelcomed() {
    _prefs.setBool('welcomed', true);
    notifyListeners();
  }
}
