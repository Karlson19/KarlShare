# What was broken in KarlShare 1.5.0

A review of commit `22b89ab` (v1.5.0+14), written before any code was changed.
File and line numbers refer to that commit: `git show 22b89ab:<path>`.

Every item says how it was established:

- **Reproduced**: the original engine source was compiled unmodified (only its
  Flutter plugins were stubbed) and the failure was made to happen.
- **By reading**: follows directly from the code, but was not executed.

Test machine: i7-8750H laptop, Ubuntu 26.04, NVMe SSD, running on battery.

## The short version

1. **It was slow because of our code, not the Wi-Fi.** 2 GB over loopback, with
   no network involved at all, took 118 s: **18.2 MB/s**. A phone on 5 GHz Wi-Fi
   can move 40 to 100 MB/s.
2. **It could not recover from anything.** No resume, no timeout, no retry. A
   dropped connection lost all progress, and a frozen one hung for ever.
3. **It said "complete" when it was not.** Neither side ever confirmed anything
   to the other.
4. **Anyone on the same Wi-Fi could write files to your device**, including
   outside the download folder, with no prompt.
5. **The iPhone app cannot compile**, and its protocol did not match the others.

## Speed

| # | Finding | Where | How known |
|---|---|---|---|
| S1 | **TLS from `dart:io` is the ceiling.** It encrypts in 8 KB steps, each a round trip to a helper thread. Measured alone: 41 MB/s on one connection. All data used one connection. | `dart_transfer_engine.dart:268` | Reproduced |
| S2 | **SHA-256 in pure Dart runs at 66 MB/s** on this laptop, on the same thread as S1, so the two costs add up. | `dart_transfer_engine.dart:365`, `:519` | Reproduced |
| S3 | **All of it runs on the UI thread.** Encryption calls, hashing, disk writes and animation share one isolate. | `transfer_service.dart:131` | Reproduced: event loop stalls of 73 to 185 ms |
| S4 | On Android every received file is **written twice**: to app storage, then copied to the gallery in 64 KB steps. Needs double the free space. | `StoreChannel.kt:60` | By reading |
| S5 | On Android the system file picker **copies the chosen file into the app cache first**, so picking a 4 GB video means a 4 GB copy before anything is sent. | `documents_provider.dart:19` | By reading |
| S6 | The phone hotspot uses `startLocalOnlyHotspot`, where the system chooses the band, usually 2.4 GHz. The comment says an app cannot choose. It can: a Wi-Fi Direct group accepts a 5 GHz request from Android 10. | `HotspotManager.kt:144` | By reading |

The commit history describes a "turbo" and a benchmark tool. The benchmark sent
an empty buffer over a socket and never touched the disk, the hashing or the
engine, so it could not see S2 to S5.

## Losing files and lying about it

| # | Finding | Where | How known |
|---|---|---|---|
| L1 | **"Sent" means "handed to my own buffer".** The receiver never replies, so a full disk, a failed checksum or a crash on the other side still shows as sent. Quitting the app at the moment it says "complete" lost the file in 24 of 24 runs. | `dart_transfer_engine.dart:299` | Reproduced |
| L2 | **A cancelled transfer is recorded as completed** by the receiver: leaving the loop for any reason emits `transferComplete`. | `dart_transfer_engine.dart:133`, `:202` | By reading |
| L3 | **No resume.** A drop at 90 % deletes the partial file. Retry starts again from zero and re-sends files that already arrived, as `name (1)`. | `dart_transfer_engine.dart:208` | Reproduced |
| L4 | **A frozen peer hangs the sender for ever.** No heartbeat, no timeout. Phone screen off means the other side shows "Sending" until the app is killed. | `dart_transfer_engine.dart:359` | Reproduced: still hanging after 60 s |
| L5 | **Memory is not bounded on the receiver.** The socket reader never pauses, so whenever the disk is slower than the network the difference piles up in RAM. While one file was being finalised, 301 MB of the next 300 MB file sat in memory. A multi-GB file would kill the app. | `karlshare_wire.dart:317` | Reproduced |
| L6 | **The size is never checked.** With the checksum moved to the end, a file that shrinks while being sent is accepted as valid at the wrong size. | `dart_transfer_engine.dart:187` | By reading |
| L7 | **Nothing keeps the transfer alive in the background.** There is no Android foreground service or Wi-Fi lock. The app only holds the screen on. | `AndroidManifest.xml` | By reading |
| L8 | No free-space check, and disk-full reaches the user as a raw exception string. | `dart_transfer_engine.dart:203` | By reading |

## Security

| # | Finding | Where | How known |
|---|---|---|---|
| X1 | **A stranger can write files anywhere the app can.** The file name from the network is joined to the folder path unchecked. Sending the name `../../../PWNED.txt` wrote outside the download folder. On a PC this is enough to take over the account. | `dart_transfer_engine.dart:452` | **Reproduced** |
| X2 | **No consent.** The receiver starts with the home screen and accepts every file from every device. | `home_screen.dart:54` | Reproduced |
| X3 | **The receiver never identifies the sender.** `_verifyPeer` returns early when there is no client certificate, and none is ever requested. | `dart_transfer_engine.dart:418` | By reading |
| X4 | **The QR code's fingerprint is never checked.** It is generated and scanned, then ignored ("forward-looking"), so the first connection can be intercepted. | `connect_code.dart:11`, `send_connect_screen.dart` | By reading |

Anyone still running 1.5.0 should avoid shared Wi-Fi until they update.

## Finding and connecting to devices

| # | Finding | Where | How known |
|---|---|---|---|
| C1 | **The wrong address goes in the hotspot QR code.** It takes the first private IPv4 address on any interface. With mobile data on, that is often the carrier's 10.x address. | `HotspotManager.kt:200` | By reading |
| C2 | The PC has the same guess. With Docker, a VPN or two adapters it can advertise an unreachable address, and only one is ever offered. | `desktop_net.dart:11` | By reading |
| C3 | The beacon is sent only to `255.255.255.255`, which leaves through one interface, and many routers drop it. | `lan_beacon.dart:104`, `LanDiscovery.kt:106` | By reading |
| C4 | The mDNS plugin has no Linux version, so on Linux the "bulletproof" second method does nothing. | `nsd_discovery.dart` | By reading |
| C5 | Devices are identified by IP address, so one device on two networks appears twice, and one that changes address is a stranger. | `discovery_provider.dart:96` | By reading |
| C6 | Hotspot sharing always demands Location, even on Android 13+, where the nearby-devices permission is enough. | `receive_screen.dart:73` | By reading |
| C7 | There is no way to type an address when both the radar and the camera fail. | all screens | By reading |
| C8 | Sending back opens a new connection to the other device, so a firewall on either side breaks one direction. | `transfer_provider.dart:172` | By reading |

## Platforms

| # | Finding | Where | How known |
|---|---|---|---|
| P1 | **The iOS app does not compile.** `AppDelegate.swift` uses `TransferEngine` and `DiscoveryService`, but none of the files in `Discovery/` or `Transfer/` belong to the Xcode project. | `ios/Runner.xcodeproj/project.pbxproj` | By reading |
| P2 | Even if it did, it could not talk to the others: it hashes the public key where they hash the certificate, does not read the v3 device name, and insists on a client certificate nobody sends. | `TLSConnection.swift:78`, `KarlshareProtocol.swift` | By reading |
| P3 | **The macOS release build has no network access.** The sandbox is on and neither network permission is granted. | `macos/Runner/Release.entitlements` | By reading |
| P4 | About 1,400 lines of Kotlin (`TransferEngine`, `KarlshareKeystore`, `PeerTrustStore`, `KarlshareProtocol`, `WifiDirectManager`) are dead code. | `android/…/transfer`, `…/discovery` | By reading |
| P5 | Fonts are downloaded from Google at run time, in an app whose purpose is to work offline. With no internet it falls back to system fonts. | `app_typography.dart:21` | By reading |
| P6 | The gallery shows only the newest 120 items, and Android 11+ hides most installed apps because the manifest declares no package queries. | `media_library_provider.dart:119`, `AndroidManifest.xml` | By reading |
| P7 | Without `key.properties`, release builds are silently signed with the debug key of whichever machine built them, and such an APK cannot update one built elsewhere. | `android/app/build.gradle.kts` | By reading |

## Tests

All 9 tests passed and none of them ran the engine. `transfer_session_test`
drives a fake service. `tool/loopback_test.dart`, which the comments cite as
proof that the engine is verified, re-implements the protocol by hand and never
imports `DartTransferEngine`. That is how all of the above shipped with a green
test run.

## What was decided

The protocol has no replies, no resume and no sender identity, so these are not
bugs that can be patched one at a time. The connection and transfer layer was
replaced. The design is in [PROTOCOL.md](PROTOCOL.md) and the reasons are in
[DECISIONS.md](DECISIONS.md).
