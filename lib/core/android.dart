import 'dart:io';

import 'package:flutter/services.dart';
import 'package:karlshare_engine/karlshare_engine.dart';

/// What only Android can do for us. On every other platform these calls do
/// nothing and answer null, so the rest of the app need not ask where it is.
class Android {
  Android._();
  static final instance = Android._();

  static const _channel = MethodChannel('karlshare/android');
  static final isHere = Platform.isAndroid;

  Future<T?> _ask<T>(String method, [Object? arguments]) async {
    if (!isHere) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null; // In tests.
    }
  }

  void listen(void Function(String event, Object? value) handler) {
    if (!isHere) return;
    _channel.setMethodCallHandler((call) async {
      handler(call.method, call.arguments);
    });
  }

  Future<({int sdk, String model, Map<Object?, Object?>? waiting})?>
  start() async {
    final m = await _ask<Map<Object?, Object?>>('start');
    if (m == null) return null;
    return (
      sdk: m['sdk']! as int,
      model: m['model']! as String,
      waiting: m['waiting'] as Map<Object?, Object?>?,
    );
  }

  Future<String?> saveFolder() => _ask('saveFolder');
  Future<void> multicast(bool on) => _ask('multicast', on);

  /// Keeps the phone awake, and shows progress, while files move.
  Future<void> working({
    required String id,
    required String title,
    required String text,
    required int percent,
    required bool paused,
  }) => _ask('working', {
    'id': id,
    'title': title,
    'text': text,
    'percent': percent,
    'paused': paused,
  });
  Future<void> idle() => _ask('idle');

  /// A notification that someone wants to send something.
  Future<void> ask(String id, String title, String text) =>
      _ask('ask', {'id': id, 'title': title, 'text': text});
  Future<void> unask() => _ask('unask');

  Future<Hosted> host() async {
    final m = await _ask<Map<Object?, Object?>>('host', {'fast': true});
    if (m == null) return const Hosted.no('unsupported');
    if (m['problem'] case final String why) return Hosted.no(why);
    return Hosted(
      ssid: m['ssid']! as String,
      password: m['password']! as String,
      ip: m['ip'] as String?,
      mhz: m['mhz'] as int?,
    );
  }

  Future<void> unhost() => _ask('unhost');

  Future<bool> join(String ssid, String password) async =>
      await _ask<bool>('join', {'ssid': ssid, 'password': password}) ?? false;
  Future<void> leave() => _ask('leave');

  Future<WifiState> wifi() async {
    final m = await _ask<Map<Object?, Object?>>('wifi');
    return (
      wifi: m?['wifi'] as bool? ?? true,
      location: m?['location'] as bool? ?? true,
      connected: m?['connected'] as bool? ?? true,
      hotspot: m?['hotspot'] as bool? ?? false,
    );
  }

  /// `wifi`, `location` or `app`.
  Future<void> openSettings(String which) => _ask('settings', which);

  Future<List<SourceItem>> pickFiles() async => _items(await _ask('pickFiles'));
  Future<List<SourceItem>> pickFolder() async =>
      _items(await _ask('pickFolder'));
  Future<List<SourceItem>> describe(List<String> uris) async =>
      _items(await _ask('describe', uris));

  static List<SourceItem> _items(List<Object?>? list) => [
    for (final m in (list ?? const []).cast<Map<Object?, Object?>>())
      SourceItem(
        location: m['uri']! as String,
        name: m['name']! as String,
        size: m['size']! as int,
        modified: m['modified']! as int,
      ),
  ];

  Future<int?> openFd(String uri) => _ask('openFd', uri);

  /// A small JPEG of a picture.
  Future<Uint8List?> small(String uri) => _ask('small', uri);
  Future<void> scan(List<String> paths) => _ask('scan', paths);

  Future<List<PhoneApp>> apps() async => [
    for (final m
        in (await _ask<List<Object?>>('apps') ?? const [])
            .cast<Map<Object?, Object?>>())
      PhoneApp(
        id: m['id']! as String,
        name: m['name']! as String,
        apks: (m['apks']! as List).cast<String>(),
        size: m['size']! as int,
      ),
  ];

  /// KarlShare itself, to give to a phone that does not have it.
  /// [quick] when this phone has Quick Share to hand it over with.
  Future<({SourceItem app, bool quick})?> self() async {
    final m = await _ask<Map<Object?, Object?>>('self');
    if (m == null) return null;
    return (
      app: SourceItem(
        location: m['path']! as String,
        name: 'KarlShare.apk',
        size: m['size']! as int,
        modified: m['modified']! as int,
      ),
      quick: m['quick'] == true,
    );
  }

  /// Opens Quick Share with KarlShare in it. False when it did not open.
  Future<bool> giveAway() async => await _ask<bool>('giveAway') ?? false;

  Future<Uint8List?> appIcon(String id) => _ask('appIcon', id);
  Future<bool> install(List<String> apks) async =>
      await _ask<bool>('install', apks) ?? false;
}

/// The switches, whether nearby devices can be reached, and whether that is
/// through the hotspot of this phone, which the person turned on themself.
typedef WifiState = ({bool wifi, bool location, bool connected, bool hotspot});

/// A Wi-Fi network this phone made for others to join, or why it could not.
class Hosted {
  const Hosted({
    required String this.ssid,
    required String this.password,
    this.ip,
    this.mhz,
  }) : problem = null;
  const Hosted.no(String this.problem)
    : ssid = null,
      password = null,
      ip = null,
      mhz = null;

  final String? ssid;
  final String? password;
  final String? ip;
  final int? mhz;

  /// `unsupported`, `disallowed`, `busy`, `location` or `permission`. `refused`
  /// means the person kept their own hotspot.
  final String? problem;
}

class PhoneApp {
  const PhoneApp({
    required this.id,
    required this.name,
    required this.apks,
    required this.size,
  });

  final String id;
  final String name;

  /// More than one when the app came from the Play Store in pieces.
  final List<String> apks;
  final int size;
}
