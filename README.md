<img src="docs/images/mark.png" width="88" alt="">

# KarlShare

Send files of any size straight to a device near you, at the speed of the Wi-Fi
between you. No internet, no account, no cable.

![Four phone screens: devices nearby, a request with six digits to compare, a transfer on its way, and a finished one](docs/images/phone.webp)

<sub>Drawn by the app's own tests, with made-up names and speeds.</sub>

## Get it

| Your device | Download |
|---|---|
| Android 7 or later | [karlshare.apk](https://github.com/Karlson19/KarlShare/releases/latest/download/karlshare.apk) |
| Windows 10 or 11 | [karlshare-windows-setup.exe](https://github.com/Karlson19/KarlShare/releases/latest/download/karlshare-windows-setup.exe) |
| Mac, macOS 12 or later | [karlshare-macos.dmg](https://github.com/Karlson19/KarlShare/releases/latest/download/karlshare-macos.dmg) |
| Ubuntu, Mint, Debian | [karlshare-linux.deb](https://github.com/Karlson19/KarlShare/releases/latest/download/karlshare-linux.deb) |
| iPhone, iPad | nothing to install, see [below](#to-and-from-an-iphone-without-an-app) |

Phones and computers warn about apps from outside a store. What they say and what to
tap is in the [notes of the release](https://github.com/Karlson19/KarlShare/releases/latest).

## What it does

- **Any size.** A file goes from disk to disk in 1 MiB blocks and is never held in
  memory. An 8 GB file takes no more memory than a 2 GB one.
- **It carries on.** If the connection drops, or an app is closed, the transfer
  continues where it was. Blocks that arrived are not sent again.
- **Nothing arrives without a yes.** The first time two devices meet, both show the
  same six digits. After that they recognise each other.
- **Encrypted** between two KarlShares, every byte, with keys that exist only on the
  two devices.
- **"Received" means received.** Every block is checked on arrival, and the sender
  shows a file as sent only after the other side has said it is whole.
- **An iPhone needs no app.** It scans a code and sends or saves in Safari.
- **It gives itself away.** Pull KarlShare off your screen, touch the phone of a
  friend, and it lands there. No Play Store, no data.
- **One protocol** for Android, iPhone, Windows, macOS and Linux.

Every device has its own woven pattern, made from its key, so you can see who you
are sending to. The idea comes from the indigo strip cloth of Daboya in northern
Ghana, and [DESIGN.md](DESIGN.md) says what was made of it.

![The Linux app: four devices nearby hang as cloths, with what was sent lately beside them](docs/images/desktop.webp)

## How two devices find each other

1. **By themselves**, on the same Wi-Fi.
2. **By QR code**, when the network hides devices from each other.
3. **With no router**, when an Android phone makes a Wi-Fi of its own. Other phones
   scan its code, and a computer joins it like any Wi-Fi.
4. **By typed address**, when nothing else works.

When one of them cannot be reached, because of a firewall for example, it is asked to
connect from its side instead.

## To and from an iPhone, without an app

![The code on an Android phone, and what the iPhone shows: the photos offered, saving, and where they are](docs/images/iphone.webp)

Choose files and tap **To an iPhone**, or **From an iPhone** under Receive. The iPhone
points its camera at the code, and a page opens that your own device serves. It can
save what you offer and send you anything back. Nothing goes over the internet, and
several people can use the same code: it stays on your screen, with how far each of
them is. It works for any device with a browser.

With no Wi-Fi around, an Android phone makes one, and shows a code for joining it
first.

This way is **not encrypted**: a browser accepts no certificate for a device on your
own Wi-Fi. Use it on a Wi-Fi you trust, or on the one the phone makes. Files that are
sent from the iPhone need the page open and the screen on until they are done.
[More on how it works](docs/PROTOCOL.md#8-devices-without-karlshare).

## To an Android phone that does not have it

Tap **Give KarlShare**, take hold of the cloth on your screen and pull until it comes
off the rod. There are two ways from there, and neither goes over the internet:

- **With Quick Share**, which nearly every Android phone has. It opens with KarlShare
  in it, you tap the other phone, and they accept. The two phones need no network.
- **With the code**, when both are on the same Wi-Fi. The other phone scans it first,
  and a page opens that your own phone serves. Touch that screen once the cloth is
  off yours: it falls out of your fingers, hangs itself up there, and is woven while
  the app comes over.

What Android asks after that cannot be left out, and the app or the page goes through
it: it wants to be allowed, once, to install an app from outside a store. Samsung's
Auto Blocker has to be off for the moment.

Two things to know before you hand it to people:

- **Build it for every phone**, not one file for each kind, and sign it with your
  own key: see [Build it](#build-it). A copy signed with the debug key can never be
  updated by a real release.
- **Android will ask who made it.** During 2027 Google extends its
  [developer verification](https://developer.android.com/developer-verification) to
  all certified Android devices. From then on, an app from a developer who has not
  registered installs only through a slow detour.

## Where it stands

Version 2 is a rewrite of the engine and of the whole app. It cannot talk to
version 1, which had [serious faults](docs/REVIEW-v1.5.md): among others, anyone on
the same Wi-Fi could write files to your device. Please do not use 1.x on a Wi-Fi you
share.

| | Builds | Engine tested | App tried by hand |
|---|---|---|---|
| Linux | yes | yes | yes, on a virtual screen |
| Android | yes | by transfers to and from Linux | on an emulator and one Samsung phone |
| Windows | yes | yes | installed and opened on a test machine |
| macOS 12 or later | yes | yes | installed and opened on a test machine |
| iPhone, iPad (the app) | yes | not yet | no, and only Apple's store could hand it out |
| iPhone (the page) | needs nothing | yes | in Safari's engine on Linux, not on an iPhone yet |

Windows, macOS and iOS cannot be built on the Linux machine this was written on. The
[Check workflow](.github/workflows/check.yml) builds them, and runs the engine's
tests on Windows and macOS.

Two limits of the app come from Apple: an iPhone cannot make its own Wi-Fi for others, and it
stops a transfer soon after you leave the app. The transfer continues when you come
back.

## How fast

On the test laptop, with nothing in the way, version 1 moved 22 MB/s and version 2
moves 372 to 489 MB/s. On a link made to behave like good 5 GHz Wi-Fi, it was 17
before and is 70 now, where the link itself allows 75. How each number was measured,
and what has not been measured, is in [docs/MEASUREMENTS.md](docs/MEASUREMENTS.md).

## Build it

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.50 or later.

```sh
flutter pub get
flutter run                             # on whatever is connected
flutter build apk --target-platform android-arm,android-arm64
flutter build linux                     # needs libgtk-3-dev and ninja-build
```

The first build compiles libsodium, so it takes a few minutes.

`tool/release/linux.sh`, `macos.sh` and `windows.ps1` pack a build into `dist/`. For a
release, make a draft with the signed `karlshare.apk` on it, then push its tag: the
[Check workflow](.github/workflows/check.yml) builds the rest and adds it. Publishing
the draft is left to you.

The Android build is one file for all phones, because it is also what **Give
KarlShare** hands on. With `--split-per-abi` it is smaller, but a copy may not run on
the next phone. The computer hands on `data/KarlShare.apk` from its own folder, and
does not show the button without it.

To sign an Android release, put `key.properties` in `android/` with `storeFile`,
`storePassword`, `keyAlias` and `keyPassword`. Without it the APK is signed with the
debug key of your computer: fine for trying out, but it cannot update an app that was
signed elsewhere.

A firewall is usually no problem, because the other device can connect instead. If
both have one, let in UDP 8987 and TCP 8988 and 8989. An iPhone cannot be asked to
connect another way, so its page needs TCP 8990 to be let in.

## Try the engine without the app

The engine is a plain Dart package with a small command-line program. On one
computer, then on the other:

```sh
cd packages/karlshare_engine
dart run bin/ks.dart receive --to ~/Downloads
```

```sh
cd packages/karlshare_engine
dart run bin/ks.dart send 192.168.1.20 film.mkv
```

Or open the page for a browser, with the files to offer:

```sh
cd packages/karlshare_engine
dart run bin/ks.dart web film.mkv
```

## Test it

```sh
flutter analyze
flutter test                                    # draws and checks every screen
cd packages/karlshare_engine && dart test       # real transfers, broken on purpose
KS_BIG=1 dart test test/big_test.dart           # a 4.5 GB file, needs 5 GB free
tool/test_full_disk.sh                          # a disk that runs full (Linux)
tool/one_way.sh <ks> <file>                     # past a firewall that lets nobody in (Linux)
```

The engine's tests drop connections half way, change bytes on the way, kill the
receiver, fill the disk, edit a file while it is being sent, and pretend to be
someone else. The app's tests draw every screen, light and dark, for a phone and a
computer, into `build/screens`.

## Find your way

| | |
|---|---|
| `packages/karlshare_engine` | Finding, connecting, encrypting, sending. No Flutter in it |
| `lib/core` | What the app knows, and the words it uses |
| `lib/design` | The cloth, the mark, colours and type |
| `lib/screens` | The screens |
| `assets/web` | The page an iPhone opens |
| `android/…/karlshare` | What only Android can do: hotspot, background, file access |
| [docs/PROTOCOL.md](docs/PROTOCOL.md) | What travels between two devices |
| [docs/DECISIONS.md](docs/DECISIONS.md) | What was chosen, and what was turned down |
| [docs/REVIEW-v1.5.md](docs/REVIEW-v1.5.md) | What was wrong with version 1 |

Built by Karlson Achegeba. Onest, the typeface, is under the
[SIL Open Font License](assets/fonts/OFL.txt).
