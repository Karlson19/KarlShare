# Decisions

What was chosen, what was turned down, and why.

**Replace the transfer layer instead of patching it.** The old protocol had no
replies, no resume and no sender identity. Those are properties of the protocol,
so no patch to one side adds them.

**One Dart engine for every platform.** There were three: Dart, Kotlin (unused)
and Swift (not compiled in, and incompatible). One engine means the code tested
on Linux is the code that runs on an iPhone. *Turned down:* a Rust core. It
would be somewhat faster, but every contributor would need a Rust cross-compiling
setup, and the Dart version is already faster than Wi-Fi.

**libsodium for file data, TLS for control.** `dart:io` TLS peaked at 41 MB/s per
connection. libsodium encrypts at over 1,200 MB/s per core on the same laptop. TLS still
carries the handshake and the keys, because it is standard and its speed does
not matter there. *Turned down:* unencrypted data, as some rivals do.

**xxHash64 for block checks, not SHA-256.** Attackers are already stopped by the
authenticated encryption. The block hash is there for bad disks, bad memory and
our own bugs. It runs at 3,000 MB/s in Dart; SHA-256 ran at 66.

**Four streams, each in its own isolate.** Uses several cores, keeps the UI
thread free, and lets the link stay full when one stream loses a packet.

**The dialling side opens all connections.** Files travel either way over them,
so a firewall on one device no longer breaks sending back.

**5 GHz Wi-Fi Direct group before the ordinary hotspot.** Android lets an app
request 5 GHz for a Wi-Fi Direct group, and any phone can join one as normal
Wi-Fi. The ordinary hotspot, usually 2.4 GHz, is the fallback.

**Everything received goes in one folder**, `Download/KarlShare` on Android.
Files are written there directly and renamed when whole, so nothing is copied
twice and folders keep their shape. Photos still show up in the gallery.

**Discovery without the mDNS plugin.** It had no Linux version. Asking each
address in turn works everywhere, including on iOS.

**Consent every time, digits only once.** A new device shows six digits on both
screens. A known one asks for a tap. "Always accept from this device" is opt-in.
