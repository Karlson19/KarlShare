/// Everything that crosses the line between the engine and the app: plain,
/// immutable values that can be sent between isolates.
library;

import 'dart:math';
import 'dart:typed_data';

/// One block is the unit of sending, checking, confirming and resuming.
const int blockSize = 1 << 20;

/// How finely [TransferView.picture] shows what has arrived.
const int pictureCells = 120;

const int protocolVersion = 5;
const int beaconPort = 8987;
const int controlPort = 8988;
const int dataPort = 8989;

/// A name for a transfer that no other transfer has.
String newTransferId() {
  final random = Random.secure();
  return [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

int blocksFor(int size) => (size + blockSize - 1) ~/ blockSize;

/// Why something did not work. The app turns these into sentences; the engine
/// never sends text for people to read.
enum Problem {
  /// No address answered.
  unreachable,

  /// Something answered, but it runs KarlShare 1.x.
  outdated,

  /// The device that answered is not the one we asked for.
  wrongDevice,

  /// The other person said the six digits did not match, or we did.
  codeMismatch,

  /// The control link works but the data port does not.
  dataBlocked,

  /// The link stayed down for longer than we are willing to wait.
  connectionLost,
  storageFull,
  fileTooLarge,
  noPermission,
  sourceMissing,
  sourceChanged,
  corrupted,

  /// The other device no longer has this transfer.
  gone,
  internal;

  static Problem parse(Object? name) =>
      values.asNameMap()[name] ?? Problem.internal;
}

enum TransferState {
  connecting,

  /// First meeting: waiting for the person here to compare the six digits.
  confirming,

  /// Waiting for the person on the other device to say yes.
  waiting,

  /// Incoming, waiting for the person here to say yes.
  asking,
  active,
  paused,
  reconnecting,

  /// Stopped by a restart or a long disconnection. Can be resumed.
  interrupted,
  completed,
  declined,
  cancelled,
  failed;

  bool get isFinal =>
      this == completed || this == declined || this == cancelled;

  /// Counts as work in progress: keeps the phone awake and the link up.
  bool get isLive => switch (this) {
    connecting ||
    confirming ||
    waiting ||
    active ||
    paused ||
    reconnecting => true,
    _ => false,
  };
}

/// Something to send.
class SourceItem {
  const SourceItem({
    required this.location,
    required this.name,
    this.size = -1,
    this.modified = 0,
  });

  /// An absolute path (a file or a folder) or, on Android, a `content://` URI.
  final String location;

  /// Where it goes on the other device, relative and with `/` separators.
  final String name;

  /// Bytes, or -1 to look it up.
  final int size;

  /// Milliseconds since the epoch, or 0 when unknown.
  final int modified;

  bool get isUri => location.startsWith('content://');

  Map<String, Object?> toJson() => {
    'l': location,
    'n': name,
    's': size,
    'm': modified,
  };

  static SourceItem fromJson(Map<String, dynamic> j) => SourceItem(
    location: j['l'] as String,
    name: j['n'] as String,
    size: j['s'] as int,
    modified: j['m'] as int,
  );
}

/// One file as both devices know it.
class FileEntry {
  const FileEntry(this.path, this.size, this.modified);

  final String path;
  final int size;
  final int modified;

  int get blocks => blocksFor(size);

  List<Object> toJson() => [path, size, modified];

  /// Null when the other device sent something that is not a file entry.
  static FileEntry? fromJson(Object? j) {
    if (j case [final String path, final int size, final int modified]
        when size >= 0 && size < 1 << 50) {
      return FileEntry(path, size, modified);
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is FileEntry &&
      other.path == path &&
      other.size == size &&
      other.modified == modified;

  @override
  int get hashCode => Object.hash(path, size, modified);
}

/// A device we can see, are linked to, or have met before.
class PeerView {
  const PeerView({
    required this.id,
    required this.name,
    required this.os,
    this.addresses = const [],
    this.nearby = false,
    this.linked = false,
    this.paired = false,
    this.alwaysAccept = false,
    this.outdated = false,
  });

  /// Hex of its public key.
  final String id;
  final String name;
  final String os;
  final List<String> addresses;
  final bool nearby;
  final bool linked;
  final bool paired;
  final bool alwaysAccept;

  /// Runs KarlShare 1.x, which this version cannot talk to.
  final bool outdated;
}

enum FileStatus { queued, moving, done, skipped }

/// A change to one file inside a transfer.
class FileChange {
  const FileChange(
    this.index,
    this.doneBytes,
    this.status, {
    this.savedAs,
    this.problem,
  });

  final int index;
  final int doneBytes;
  final FileStatus status;

  /// Where a received file ended up.
  final String? savedAs;
  final Problem? problem;
}

/// The state of one transfer at one moment.
class TransferView {
  const TransferView({
    required this.id,
    required this.outgoing,
    required this.peerId,
    required this.peerName,
    required this.peerOs,
    required this.state,
    required this.fileCount,
    required this.totalBytes,
    required this.doneBytes,
    required this.doneFiles,
    required this.startedAt,
    this.skippedFiles = 0,
    this.speed = 0,
    this.averageSpeed = 0,
    this.secondsLeft,
    this.code,
    this.pausedByPeer = false,
    this.peerAccepted = false,
    this.problem,
    this.detail,
    this.folder,
    this.picture,
    this.viaBrowser = false,
  });

  final String id;
  final bool outgoing;
  final String peerId;
  final String peerName;
  final String peerOs;
  final TransferState state;
  final int fileCount;
  final int totalBytes;

  /// Bytes the receiver has written and checked, on both devices.
  final int doneBytes;
  final int doneFiles;
  final int skippedFiles;
  final DateTime startedAt;

  /// Bytes per second, smoothed.
  final double speed;

  /// Bytes per second over the time data was actually moving.
  final double averageSpeed;
  final int? secondsLeft;

  /// The six digits, only when these devices have not met before.
  final String? code;
  final bool pausedByPeer;
  final bool peerAccepted;
  final Problem? problem;
  final String? detail;

  /// The folder received files are saved in.
  final String? folder;

  /// Which parts have arrived: [pictureCells] equal slices of the whole
  /// transfer, each 0 to 255. The same on both devices.
  final Uint8List? picture;

  /// The other side has no KarlShare: it uses the page of [OpenDoor].
  final bool viaBrowser;

  double get progress => totalBytes == 0
      ? (state == TransferState.completed ? 1 : 0)
      : (doneBytes / totalBytes).clamp(0, 1).toDouble();
}

// ---- engine → app ----------------------------------------------------------

sealed class EngineEvent {
  const EngineEvent();
}

class EngineReady extends EngineEvent {
  const EngineReady({
    required this.id,
    required this.controlPort,
    required this.dataPort,
    required this.addresses,
  });

  final String id;
  final int controlPort;
  final int dataPort;

  /// This device's own addresses, most useful first.
  final List<String> addresses;
}

class PeersChanged extends EngineEvent {
  const PeersChanged(this.peers);
  final List<PeerView> peers;
}

/// Sent once when a transfer appears, before its first [TransferChanged].
class TransferListed extends EngineEvent {
  const TransferListed(this.id, this.files);
  final String id;
  final List<FileEntry> files;
}

class TransferChanged extends EngineEvent {
  const TransferChanged(this.view, [this.files = const []]);
  final TransferView view;
  final List<FileChange> files;
}

class TransferRemoved extends EngineEvent {
  const TransferRemoved(this.id);
  final String id;
}

class InviteChanged extends EngineEvent {
  const InviteChanged(this.link);

  /// The text of the QR code, or null when there is none.
  final String? link;
}

/// The answer to [Connect].
class ConnectResult extends EngineEvent {
  const ConnectResult(this.request, {this.peer, this.problem});
  final int request;
  final PeerView? peer;
  final Problem? problem;
}

/// Android only: the engine needs a file descriptor for a `content://` URI.
class OpenUri extends EngineEvent {
  const OpenUri(this.request, this.uri);
  final int request;
  final String uri;
}

/// Android only: these files are finished, tell the gallery about them.
class FilesSaved extends EngineEvent {
  const FilesSaved(this.paths);
  final List<String> paths;
}

/// The web page for devices without KarlShare opened, changed or closed.
class DoorChanged extends EngineEvent {
  const DoorChanged(this.door);

  /// Null when it is closed.
  final DoorView? door;
}

/// The engine would like a small picture of [item] for that page.
class WantPicture extends EngineEvent {
  const WantPicture(this.request, this.item);
  final int request;
  final SourceItem item;
}

class EngineFault extends EngineEvent {
  const EngineFault(this.problem, this.detail);
  final Problem problem;
  final String detail;
}

/// A page on this device's own web server, for phones without KarlShare.
class DoorView {
  const DoorView({
    required this.addresses,
    required this.secret,
    required this.digits,
    required this.guests,
    required this.fileCount,
    required this.totalBytes,
    this.missing = 0,
    this.reading = false,
    this.hand = 0,
  });

  /// `192.168.1.20:8990`, the most useful first. Empty without a network.
  final List<String> addresses;

  /// Knowing this is being invited. It is in the code and nowhere else.
  final String secret;

  /// For those who type the address instead of scanning the code.
  final String digits;
  final List<GuestView> guests;

  /// What is offered on the page.
  final int fileCount;
  final int totalBytes;

  /// Picked by name, but no longer there.
  final int missing;

  /// Folders are still being opened up.
  final bool reading;

  /// Which time the person here took it into their hand, counted from 1. 0
  /// while there is nothing in it.
  final int hand;

  /// The text of the QR code.
  String? get link =>
      addresses.isEmpty ? null : 'http://${addresses.first}/$secret';
}

/// A browser that opened the page.
class GuestView {
  const GuestView({
    required this.id,
    required this.name,
    required this.os,
    required this.here,
    this.touched = 0,
  });

  /// The [TransferView.peerId] of everything it sends and takes.
  final String id;
  final String name;
  final String os;

  /// Its page is open now.
  final bool here;

  /// The last [DoorView.hand] that was put down on it, or 0.
  final int touched;
}

/// One of the files that make up the page.
class PageFile {
  const PageFile(this.type, this.bytes);
  final String type;
  final Uint8List bytes;
}

// ---- app → engine ----------------------------------------------------------

/// Which device to talk to.
sealed class Target {
  const Target();
}

/// A device that is nearby, linked or paired.
class ToPeer extends Target {
  const ToPeer(this.id);
  final String id;
}

/// The contents of a scanned QR code.
class ToInvite extends Target {
  const ToInvite(this.link);
  final String link;
}

/// `192.168.1.20` or `192.168.1.20:8988`.
class ToAddress extends Target {
  const ToAddress(this.address);
  final String address;
}

sealed class EngineCommand {
  const EngineCommand();
}

class Connect extends EngineCommand {
  const Connect(this.request, this.target);
  final int request;
  final Target target;
}

class Send extends EngineCommand {
  const Send(this.id, this.target, this.items);

  /// Chosen by the app, from [newTransferId], so it can follow the transfer
  /// from the first event.
  final String id;
  final Target target;
  final List<SourceItem> items;
}

class Accept extends EngineCommand {
  const Accept(this.id, {this.always = false});
  final String id;
  final bool always;
}

class Decline extends EngineCommand {
  const Decline(this.id);
  final String id;
}

/// The person here compared the six digits.
class ConfirmCode extends EngineCommand {
  const ConfirmCode(this.id, {required this.matches});
  final String id;
  final bool matches;
}

class Pause extends EngineCommand {
  const Pause(this.id);
  final String id;
}

/// Continues a paused, interrupted or failed transfer.
class Resume extends EngineCommand {
  const Resume(this.id);
  final String id;
}

class Cancel extends EngineCommand {
  const Cancel(this.id);
  final String id;
}

/// Forgets a finished transfer.
class Dismiss extends EngineCommand {
  const Dismiss(this.id);
  final String id;
}

class CreateInvite extends EngineCommand {
  const CreateInvite({this.ssid, this.password, this.addresses = const []});
  final String? ssid;
  final String? password;

  /// Addresses to list first, such as this phone's address on its own hotspot.
  final List<String> addresses;
}

class RevokeInvite extends EngineCommand {
  const RevokeInvite();
}

class SetName extends EngineCommand {
  const SetName(this.name);
  final String name;
}

/// Whether other devices can see this one.
class SetVisible extends EngineCommand {
  const SetVisible(this.visible);
  final bool visible;
}

/// Whether someone is looking at the device list right now.
class SetLooking extends EngineCommand {
  const SetLooking(this.looking);
  final bool looking;
}

class SetSaveFolder extends EngineCommand {
  const SetSaveFolder(this.path);
  final String path;
}

class SetAlwaysAccept extends EngineCommand {
  const SetAlwaysAccept(this.peerId, this.always);
  final String peerId;
  final bool always;
}

class Unpair extends EngineCommand {
  const Unpair(this.peerId);
  final String peerId;
}

/// The answer to [OpenUri]: a descriptor the engine now owns, or a problem.
class UriOpened extends EngineCommand {
  const UriOpened(this.request, {this.fd, this.problem});
  final int request;
  final int? fd;
  final Problem? problem;
}

/// Opens the web page for devices without KarlShare, or changes what it offers.
class OpenDoor extends EngineCommand {
  const OpenDoor({
    this.items = const [],
    this.page = const {},
    this.addresses = const [],
    this.app,
    this.isGift = false,
  });

  /// Everything on offer from now on.
  final List<SourceItem> items;

  /// KarlShare itself, for an Android phone that does not have it.
  final SourceItem? app;

  /// The page is open to hand over [app], and not for files.
  final bool isGift;

  /// `index.html` and what it asks for. Only needed the first time.
  final Map<String, PageFile> page;

  /// Addresses to list first, such as this phone's address on its own hotspot.
  final List<String> addresses;
}

/// The person here has taken what is on offer into their hand, or put it back.
/// While they hold it, every open page can be touched to put it down there.
class HoldInHand extends EngineCommand {
  const HoldInHand(this.held);
  final bool held;
}

/// Closes it once nothing is moving through it any more.
class CloseDoor extends EngineCommand {
  const CloseDoor();
}

/// The answer to [WantPicture]: a PNG or JPEG, or null.
class PictureReady extends EngineCommand {
  const PictureReady(this.request, this.bytes);
  final int request;
  final Uint8List? bytes;
}

/// The network changed: look again straight away.
class NetworkChanged extends EngineCommand {
  const NetworkChanged();
}
