import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'crypto.dart';
import 'link.dart';
import 'model.dart';

/// Adapters that never lead to a nearby device: containers, virtual machines,
/// VPNs, mobile data.
final _virtual = RegExp(
  r'^(docker|br-|veth|virbr|vmnet|vboxnet|vmenet|tailscale|zt|wg|tun|tap|utun|'
  r'ppp|ipsec|rmnet|ccmni|pdp_ip|rev_rmnet|dummy|clat|v4-|lo|awdl|llw|anpi|'
  r'vEthernet|VirtualBox|VMware|Hyper-V)',
  caseSensitive: false,
);

/// This device's IPv4 addresses that others could reach, best first.
Future<List<String>> ownAddresses() async {
  final List<NetworkInterface> all;
  try {
    all = await NetworkInterface.list(type: InternetAddressType.IPv4);
  } on OSError {
    return const [];
  }
  final ranked = <(int, String)>[];
  for (final i in all) {
    if (_virtual.hasMatch(i.name)) continue;
    for (final a in i.addresses) {
      if (a.isLoopback || a.address.startsWith('169.254.')) continue;
      ranked.add((_isPrivate(a.address) ? 0 : 1, a.address));
    }
  }
  ranked.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final r in ranked) r.$2];
}

bool _isPrivate(String ip) {
  final p = ip.split('.').map(int.parse).toList();
  return p[0] == 10 ||
      (p[0] == 192 && p[1] == 168) ||
      (p[0] == 172 && p[1] >= 16 && p[1] < 32);
}

class _Seen {
  _Seen(this.name, this.os, this.port, this.outdated);
  String name;
  String os;
  int port;
  bool outdated;
  final Map<String, DateTime> addresses = {};

  /// Where its last word came in, and from which port. An answer that goes back
  /// the same way passes firewalls that let nothing else in.
  final Map<String, (RawDatagramSocket, int)> heard = {};
}

class NearbyDevice {
  const NearbyDevice(
    this.id,
    this.name,
    this.os,
    this.addresses,
    this.port, {
    this.outdated = false,
  });
  final String id;
  final String name;
  final String os;
  final List<String> addresses;
  final int port;
  final bool outdated;
}

/// Finds other devices, and lets them find this one (docs/PROTOCOL.md
/// section 2). Everything heard here is a hint; the link proves identity.
class Discovery {
  Discovery({
    required this.id,
    required this._name,
    required this.os,
    required this.port,
    required this.onChanged,
    required this.onCalled,
    this.listenPort = beaconPort,
  });

  final String id;
  final String os;
  final int port;
  final int listenPort;
  final void Function() onChanged;

  /// Another device asks us to dial it, because it cannot dial us.
  final void Function(String id, String address, int port) onCalled;

  String _name;
  bool _visible = true;
  bool _looking = false;
  List<String> addresses = const [];

  static final _group = InternetAddress('239.255.83.75');
  static final _everyone = InternetAddress('255.255.255.255');
  static const _expiry = Duration(seconds: 10);

  RawDatagramSocket? _listener;
  final Map<String, RawDatagramSocket> _senders = {};
  final Map<String, _Seen> _seen = {};

  /// Ways to reach everyone that did not work from an address. A Mac often
  /// allows only the one with the network's own address, and each refusal costs
  /// the socket, so they are left alone for a minute.
  final Set<(String, InternetAddress)> _refused = {};
  Timer? _beat;
  int _beats = 0;
  bool _sweeping = false;
  bool _stopped = false;

  List<NearbyDevice> get devices => [
    for (final e in _seen.entries)
      NearbyDevice(
        e.key,
        e.value.name,
        e.value.os,
        _recentFirst(e.value.addresses),
        e.value.port,
        outdated: e.value.outdated,
      ),
  ];

  static List<String> _recentFirst(Map<String, DateTime> m) =>
      (m.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
          .map((e) => e.key)
          .toList();

  Future<void> start() async {
    await _listen();
    await refresh();
    _beat = Timer.periodic(
      const Duration(milliseconds: 2500),
      (_) => _onBeat(),
    );
  }

  // Dart closes a socket for good when a single message could not be sent, for
  // example while the Wi-Fi is gone for a moment. Without opening again by
  // themselves, both kinds of socket would be silent from then on.

  Future<void> _listen() async {
    if (_listener != null || _stopped) return;
    try {
      final l = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        listenPort,
        reuseAddress: true,
        // Elsewhere the line above is enough for two on one computer.
        reusePort: Platform.isMacOS || Platform.isIOS,
      );
      if (_listener != null || _stopped) return l.close();
      _listener = l
        ..broadcastEnabled = true
        ..readEventsEnabled = true
        ..listen(
          (e) => _receive(l, e),
          onError: (Object _) {},
          onDone: () {
            if (!identical(_listener, l)) return;
            _listener = null;
            unawaited(_listen());
          },
        );
      _joinGroup();
    } on SocketException {
      // Another program owns the port. We can still ask and be answered, and
      // the next refresh tries again.
    }
  }

  Future<void> _speakFrom(String address) async {
    if (_senders.containsKey(address) || _stopped) return;
    try {
      final s = await RawDatagramSocket.bind(InternetAddress(address), 0);
      if (_senders.containsKey(address) || _stopped) return s.close();
      _senders[address] = s
        ..broadcastEnabled = true
        ..multicastHops = 1
        ..listen(
          (e) => _receive(s, e),
          onError: (Object _) {},
          onDone: () {
            if (!identical(_senders[address], s)) return;
            _senders.remove(address);
            unawaited(_speakFrom(address));
          },
        );
    } on SocketException {
      // The address went away between listing and binding.
    }
  }

  /// For tests: what Dart does after a message that could not be sent.
  void closeSockets() {
    _listener?.close();
    for (final s in _senders.values) {
      s.close();
    }
  }

  /// Re-reads the network and announces straight away.
  Future<void> refresh() async {
    final now = await ownAddresses();
    if (_stopped) return;
    final before = addresses;
    addresses = now;
    for (final gone in _senders.keys.toSet().difference(now.toSet())) {
      _senders.remove(gone)?.close();
      _refused.removeWhere((way) => way.$1 == gone);
    }
    await _listen();
    for (final a in now) {
      await _speakFrom(a);
    }
    if (_stopped) return;
    if (before.join() != now.join()) {
      _joinGroup();
      onChanged();
    }
    _announce(ask: true);
  }

  void _joinGroup() {
    final l = _listener;
    if (l == null) return;
    unawaited(() async {
      try {
        for (final i in await NetworkInterface.list(
          type: InternetAddressType.IPv4,
        )) {
          if (_virtual.hasMatch(i.name)) continue;
          try {
            l.joinMulticast(_group, i);
          } on OSError {
            // Already joined, or this adapter has no multicast.
          } on SocketException {
            // Same.
          }
        }
      } on OSError {
        // No adapters.
      }
    }());
  }

  set name(String v) {
    if (_name == v) return;
    _name = v;
    _announce();
  }

  bool get visible => _visible;

  set visible(bool v) {
    if (_visible == v) return;
    if (!v) _say('bye');
    _visible = v;
    if (v) _announce();
  }

  set looking(bool v) {
    if (_looking == v) return;
    _looking = v;
    if (v) {
      _beats = 0;
      unawaited(refresh());
    }
  }

  void _onBeat() {
    _beats++;
    if (_beats % 24 == 0) _refused.clear();
    _expire();
    if (_beats % 2 == 0) {
      unawaited(refresh());
    } else {
      _announce(ask: _looking);
    }
    // Straight away, then every 15 s, and only while someone is looking.
    if (_looking && _beats % 6 == 1) unawaited(_sweep());
  }

  void _expire() {
    final now = DateTime.now();
    final before = _seen.length;
    _seen.removeWhere((_, s) {
      s.addresses.removeWhere((_, t) => now.difference(t) > _expiry);
      s.heard.removeWhere((a, _) => !s.addresses.containsKey(a));
      return s.addresses.isEmpty;
    });
    if (_seen.length != before) onChanged();
  }

  List<int> _beacon(String type, {String? to}) => utf8.encode(
    jsonEncode({
      'k': 'karlshare',
      'v': protocolVersion,
      't': type,
      'id': id,
      'name': _name,
      'os': os,
      'port': port,
      'to': ?to,
    }),
  );

  final Set<String> _calling = {};

  /// Asks a nearby device to dial us, until [stopCalling].
  void call(String peerId) {
    _calling.add(peerId);
    _call(peerId);
  }

  void stopCalling(String peerId) => _calling.remove(peerId);

  void _call(String peerId) {
    final seen = _seen[peerId];
    if (seen == null || _stopped) return;
    final data = _beacon('call', to: peerId);
    for (final address in seen.addresses.keys) {
      final to = InternetAddress(address);
      if (seen.heard[address] case (final socket, final port)) {
        try {
          socket.send(data, to, port);
        } on SocketException {
          // That adapter has gone.
        }
      }
      for (final s in _senders.values) {
        _sendTo(s, data, to);
      }
    }
  }

  void _announce({bool ask = false}) {
    if (ask) {
      _say('who');
    } else if (_visible) {
      _say('here');
    }
  }

  void _say(String type) {
    // An invisible device may still ask, but does not say who it is.
    final data = _visible ? _beacon(type) : _anonymousQuestion;
    if (!_visible && type != 'who') return;
    for (final MapEntry(key: address, value: s) in _senders.entries) {
      final failed = <(String, InternetAddress)>[];
      var sent = false;
      for (final to in [_everyone, ..._subnetBroadcasts(address), _group]) {
        final way = (address, to);
        if (_refused.contains(way)) continue;
        _sendTo(s, data, to) ? sent = true : failed.add(way);
      }
      // When nothing goes out it is the network that is away, not the way.
      if (sent) _refused.addAll(failed);
    }
  }

  static final _anonymousQuestion = utf8.encode(
    jsonEncode({'k': 'karlshare', 'v': protocolVersion, 't': 'who'}),
  );

  /// Dart does not reveal netmasks. Almost every home, hotspot and office Wi-Fi
  /// is a /24; iPhone hotspots are a /28.
  static List<InternetAddress> _subnetBroadcasts(String ip) {
    final p = ip.split('.');
    final net = '${p[0]}.${p[1]}.${p[2]}';
    return [
      if (net == '172.20.10') InternetAddress('172.20.10.15'),
      InternetAddress('$net.255'),
    ];
  }

  bool _sendTo(RawDatagramSocket s, List<int> data, InternetAddress to) {
    try {
      return s.send(data, to, listenPort) > 0;
    } on SocketException {
      // Blocked by this network or this system. The other methods remain.
      return false;
    }
  }

  /// Asks every address in the subnet, one at a time and gently.
  Future<void> _sweep() async {
    if (_sweeping) return;
    _sweeping = true;
    try {
      final data = _visible ? _beacon('who') : _anonymousQuestion;
      for (final own in _senders.keys.toList()) {
        final net = own.substring(0, own.lastIndexOf('.'));
        for (var host = 1; host < 255; host++) {
          if (!_looking || _stopped) return;
          final to = '$net.$host';
          // Asked for each time: it may be another one by now.
          final s = _senders[own];
          if (s != null && to != own) _sendTo(s, data, InternetAddress(to));
          if (host % 16 == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
        }
      }
    } finally {
      _sweeping = false;
    }
  }

  void _receive(RawDatagramSocket? socket, RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final d = socket?.receive();
    if (d == null || d.data.length > 1024) return;
    final Object? j;
    try {
      j = jsonDecode(utf8.decode(d.data));
    } on FormatException {
      return;
    }
    if (j is! Map<String, dynamic>) return;
    if (j['k'] != 'karlshare') return _maybeOld(j, d.address.address);
    if (j['v'] is! int || j['id'] == id) return;

    if (j['t'] == 'who' && _visible) {
      // Answer directly: this gets through networks that block broadcast. The
      // well-known port reaches the asker's listener too.
      _sendTo(socket!, _beacon('here'), d.address);
      if (d.port != listenPort) {
        try {
          socket.send(_beacon('here'), d.address, d.port);
        } on SocketException {
          // The asker has gone.
        }
      }
    }
    final theirId = j['id'];
    if (fromHex(theirId, 32) == null) return;
    if (j['t'] == 'bye') {
      if (_seen.remove(theirId) != null) onChanged();
      return;
    }
    final theirPort = j['port'];
    if (theirPort is! int || theirPort < 1 || theirPort > 65535) return;
    if (j['t'] == 'call') {
      if (j['to'] == id && j['v'] == protocolVersion) {
        onCalled(theirId as String, d.address.address, theirPort);
      }
      return;
    }
    _note(
      theirId as String,
      cleanName(j['name']),
      cleanName(j['os']),
      theirPort,
      d.address.address,
      outdated: j['v'] != protocolVersion,
    );
    _seen[theirId]?.heard[d.address.address] = (socket!, d.port);
    // Right after it spoke is when its firewall is most likely to let us in.
    if (_calling.contains(theirId)) _call(theirId);
  }

  /// KarlShare 1.x beacons: worth showing, so people know to update.
  void _maybeOld(Map<String, dynamic> j, String address) {
    if (j['v'] != 1 || j['id'] is! String || j['platform'] is! String) return;
    _note(
      'old:${j['id']}',
      cleanName(j['name']),
      cleanName(j['platform']),
      controlPort,
      address,
      outdated: true,
    );
  }

  void _note(
    String id,
    String name,
    String os,
    int port,
    String address, {
    required bool outdated,
  }) {
    var s = _seen[id];
    if (s == null && _seen.length >= 64) return;
    final changed =
        s == null || s.name != name || !s.addresses.containsKey(address);
    s ??= _seen[id] = _Seen(name, os, port, outdated);
    s
      ..name = name
      ..os = os
      ..port = port
      ..outdated = outdated
      ..addresses[address] = DateTime.now();
    if (changed) onChanged();
  }

  void stop() {
    if (_stopped) return;
    if (_visible) _say('bye');
    _stopped = true;
    _beat?.cancel();
    _listener?.close();
    for (final s in _senders.values) {
      s.close();
    }
    _senders.clear();
  }
}
