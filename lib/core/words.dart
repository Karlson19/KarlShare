import 'package:karlshare_engine/karlshare_engine.dart';

/// Everything the app says about numbers and problems, in one place, so that
/// the same thing is always said the same way.

String sizeText(num bytes) {
  // Phones and laptops count in thousands; so do we.
  if (bytes < 1000) return '${bytes.round()}\u00A0B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var v = bytes / 1000, u = 0;
  while (v >= 999.5 && u < units.length - 1) {
    v /= 1000;
    u++;
  }
  final digits = v >= 100 || u == 0
      ? 0
      : v >= 10
      ? 1
      : 2;
  var text = v.toStringAsFixed(digits);
  if (digits > 0) text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  // A space that does not break: a number stays with its unit.
  return '$text\u00A0${units[u]}';
}

/// "1.24 of 4.1 GB": the unit once when it is the same.
String partText(int done, int total) {
  final a = sizeText(done).split('\u00A0'), b = sizeText(total).split('\u00A0');
  return a[1] == b[1]
      ? '${a[0]} of ${b[0]}\u00A0${b[1]}'
      : '${a[0]}\u00A0${a[1]} of ${b[0]}\u00A0${b[1]}';
}

String speedText(double perSecond) {
  final mb = perSecond / 1e6;
  if (mb >= 10) return '${mb.round()}\u00A0MB/s';
  if (mb >= .1) return '${mb.toStringAsFixed(1)}\u00A0MB/s';
  return '${sizeText(perSecond)}/s';
}

String count(int n, String one, [String? many]) =>
    '${_grouped(n)} ${n == 1 ? one : many ?? '${one}s'}';

String _grouped(int n) => n.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (m) => '${m[1]},',
);

/// How long something still takes. Rounded the way a person would say it.
String leftText(int? seconds) {
  if (seconds == null) return 'Working out the time';
  if (seconds < 3) return 'Almost done';
  if (seconds < 60) return '$seconds seconds left';
  final minutes = (seconds / 60).round();
  if (minutes < 60) return '${count(minutes, 'minute')} left';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '${count(h, 'hour')} left' : '$h h $m min left';
}

String tookText(double seconds) {
  if (seconds < 1) return 'under a second';
  if (seconds < 60) return count(seconds.round(), 'second');
  final m = seconds ~/ 60, s = (seconds % 60).round();
  if (m < 60) return s == 0 ? count(m, 'minute') : '$m min $s s';
  return '${m ~/ 60} h ${m % 60} min';
}

String dayText(DateTime at, {DateTime? now}) {
  now ??= DateTime.now();
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(at.year, at.month, at.day)).inHours;
  // In hours, because a day with a clock change is not 24 hours long.
  final n = (days / 24).round();
  if (n == 0) return 'Today';
  if (n == 1) return 'Yesterday';
  const week = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  if (n > 1 && n < 7) return week[at.weekday - 1];
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  final day = '${at.day} ${months[at.month - 1]}';
  return at.year == now.year ? day : '$day ${at.year}';
}

String clockText(DateTime at) =>
    '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

String osText(String os) => switch (os) {
  'android' => 'Android',
  'ios' => 'iPhone or iPad',
  'macos' => 'Mac',
  'windows' => 'Windows',
  'linux' => 'Linux',
  _ => 'Device',
};

/// Six digits, in two halves that can be read aloud.
String codeText(String code) =>
    code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

/// What went wrong, and what to do about it.
class Trouble {
  const Trouble(this.title, this.help, {this.retry = true});

  final String title;
  final String help;

  /// Whether trying again can help.
  final bool retry;

  static Trouble of(
    Problem problem, {
    required String peer,
    required bool outgoing,
    String? detail,
  }) {
    final other = peer.isEmpty ? 'the other device' : peer;
    switch (problem) {
      case Problem.unreachable:
        return Trouble(
          'Could not reach ${peer.isEmpty ? 'that device' : peer}',
          'Check that KarlShare is open on it and that both devices are on the '
              'same Wi-Fi. Or scan its code.',
        );
      case Problem.outdated:
        return Trouble(
          '${_start(other)} has an old KarlShare',
          'This version cannot talk to version 1. Update KarlShare there, then '
              'try again.',
        );
      case Problem.wrongDevice:
        return Trouble(
          'A different device answered',
          'The address now belongs to someone else. Scan the code on $other '
              'to be sure.',
          retry: false,
        );
      case Problem.codeMismatch:
        return const Trouble(
          'The digits did not match',
          'Nothing was sent. Someone may be standing between the two devices. '
              'Try again on a network you trust, or scan the code instead.',
          retry: false,
        );
      case Problem.dataBlocked:
        return Trouble(
          'A firewall is in the way',
          'The devices can talk, but no files get through. Allow KarlShare in '
              'the firewall on ${outgoing ? other : 'this device'}, TCP port '
              '8989, then try again.',
        );
      case Problem.connectionLost:
        return Trouble(
          'Lost touch with $other',
          'What has arrived is kept. Bring the devices close together again '
              'and carry on.',
        );
      case Problem.storageFull:
        final short = _short(detail);
        return Trouble(
          outgoing ? '${_start(other)} is full' : 'Not enough space here',
          '${short == null ? '' : 'It needs $short more. '}'
          '${outgoing ? 'Once there is room, carry on from here.' : 'Delete something, then carry on.'}',
        );
      case Problem.fileTooLarge:
        return const Trouble(
          'A file is too big for that drive',
          'Memory cards in the FAT32 format stop at 4 GB for each file. Save '
              'to another folder.',
        );
      case Problem.noPermission:
        return Trouble(
          outgoing ? '${_start(other)} may not save files' : 'Cannot save here',
          outgoing
              ? 'Someone has to allow it on that device.'
              : 'Allow KarlShare to save files, or choose another folder in '
                    'Settings.',
        );
      case Problem.sourceMissing:
        return const Trouble(
          'The file is gone',
          'It was moved or deleted after it was chosen.',
          retry: false,
        );
      case Problem.sourceChanged:
        return const Trouble(
          'The file changed while it was being sent',
          'Close whatever is writing to it and send it again.',
          retry: false,
        );
      case Problem.corrupted:
        return const Trouble(
          'The files kept arriving damaged',
          'Every damaged piece was thrown away. Try another network.',
        );
      case Problem.gone:
        return Trouble(
          '${_start(other)} no longer has this transfer',
          'Send the files again.',
          retry: false,
        );
      case Problem.internal:
        return const Trouble(
          'Something in KarlShare broke',
          'What has arrived is kept. Try again.',
        );
    }
  }

  static String _start(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// From `needed/free` in bytes.
  static String? _short(String? detail) {
    final parts = detail?.split('/');
    if (parts == null || parts.length != 2) return null;
    final needed = int.tryParse(parts[0]), free = int.tryParse(parts[1]);
    if (needed == null || free == null || free >= needed) return null;
    return sizeText(needed - free);
  }
}

/// Why one file was left out, in a few words.
String skippedText(Problem? p) => switch (p) {
  Problem.sourceMissing => 'Left out: it was moved or deleted',
  Problem.sourceChanged => 'Left out: it changed while being sent',
  Problem.fileTooLarge => 'Left out: too big for that drive',
  Problem.corrupted => 'Left out: it kept arriving damaged',
  Problem.noPermission => 'Left out: not allowed to read it',
  _ => 'Left out',
};
