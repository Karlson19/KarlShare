import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<RawDatagramSocket?> open(String name, InternetAddress a, int port, {bool reusePort = false}) async {
  try {
    final s = await RawDatagramSocket.bind(a, port, reuseAddress: true, reusePort: reusePort);
    s.broadcastEnabled = true;
    s.listen((e) {
      if (e == RawSocketEvent.read) {
        final d = s.receive();
        if (d != null) print('   $name got "${utf8.decode(d.data)}" from ${d.address.address}:${d.port}');
      } else if (e != RawSocketEvent.write) {
        print('   $name event $e');
      }
    }, onError: (Object e) => print('   $name ERROR $e'), onDone: () => print('   $name CLOSED'));
    print('$name bound ${s.address.address}:${s.port}');
    return s;
  } catch (e) {
    print('$name NOT bound: ${e.runtimeType} $e');
    return null;
  }
}

Future<void> say(String from, RawDatagramSocket? s, String to, int port, String what) async {
  if (s == null) return;
  try {
    final n = s.send(utf8.encode(what), InternetAddress(to), port);
    print('$from sends "$what" to $to:$port -> $n');
  } catch (e) {
    print('$from sends "$what" to $to:$port THROWS ${e.runtimeType} $e');
  }
  await Future<void>.delayed(const Duration(milliseconds: 400));
}

Future<void> main() async {
  String? ip;
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    print('interface ${i.name} ${i.addresses.map((a) => a.address).join(', ')}');
    ip ??= i.addresses.first.address;
  }
  const p = 45871;
  for (final reusePort in [false, true]) {
    print('\n=== reusePort $reusePort');
    final port = p + (reusePort ? 1 : 0);
    final l1 = await open('L1', InternetAddress.anyIPv4, port, reusePort: reusePort);
    final l2 = await open('L2', InternetAddress.anyIPv4, port, reusePort: reusePort);
    final s = await open('S', InternetAddress(ip!), 0);
    final t = await open('T', InternetAddress(ip), 0);
    s!.multicastHops = 1;
    final net = ip.substring(0, ip.lastIndexOf('.'));
    await say('S', s, '255.255.255.255', port, 'everyone');
    await say('S', s, '$net.255', port, 'subnet');
    await say('S', s, '239.255.77.77', port, 'group');
    await say('S', s, ip, port, 'own address');
    await say('L1', l1, ip, s.port, 'answer from L1');
    await say('L2', l2, ip, s.port, 'answer from L2');
    await say('T', t, ip, s.port, 'from T');
    await say('S', s, '$net.77', port, 'nobody there');
    await Future<void>.delayed(const Duration(seconds: 4));
    await say('S', s, '$net.77', port, 'nobody there, again');
    await say('S', s, '$net.255', port, 'still there?');
    for (final x in [l1, l2, s, t]) {
      x?.close();
    }
  }
  exit(0);
}
