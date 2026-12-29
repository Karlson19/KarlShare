import 'dart:io';

final _off = (Platform.environment['KS_OFF'] ?? '').split(',').toSet();
bool off(String part) => _off.contains(part);
