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

**No forced write to the disk after each file.** The system is left to write when it
likes, as nearly every program that copies files does, because forcing it makes
the sender wait for the slowest part of a cheap phone. How much time this saves
was not measured. What it can cost: if the power goes within seconds of a file
arriving, that file can be damaged although both screens said it arrived.

**A name that looks free may not be.** Android hides files that an earlier
install of the app made, so the check says "free" and the rename then fails. The
engine tries the next name instead of leaving the file out.

**Everything Android asks for, on one screen, and only when it is needed.** Making a
Wi-Fi or scanning a code takes two or three things from the phone: a permission, a
switch, sometimes both. `Ready` shows them together, each with its reason, and is
skipped when nothing is missing. *Turned down:* asking for everything at the first
start, because people say no to what they do not understand yet, and Android stops
asking after the second no.

**Photos and videos are asked for together.** Android keeps two permissions behind one
question. Asked for alone, the first is answered, the gallery library then sees that
something is allowed and never asks for the second, and the other tab says there is
nothing on the phone. Phones that were asked the old way get the missing half when the
tab is opened. Where somebody allowed only some, an empty tab says that, and not that
there are none.

**The phone's own hotspot counts as a network.** Devices on it are reached already,
so there is no Wi-Fi to make. On many phones the Wi-Fi switch is off meanwhile, and
turning it on would end the hotspot. Android tells apps nothing about it, so the app
looks for a network adapter with the names makers give to hotspots. If a maker uses
another name, the app offers to turn Wi-Fi on, as it did before.

**One no is enough.** Some phones cannot run their hotspot and a Wi-Fi of ours
together, so Android asks which one may stay. It asks again for every try, and there
were two tries, for two frequencies. Now the app stops when the hotspot is still on
after the first. Receive points to the hotspot instead, and says that a separate
Wi-Fi can end it, because a laptop may be getting its internet from there.

**Whichever side can connect, connects.** Firewalls and some routers let two
devices talk in one direction only. If dialling fails, the other device is asked to
dial instead. *Turned down:* asking people to open ports, which is the advice most
such apps give.

**The side that dials picks the connection.** A device can have several addresses
and all are tried. At first each side kept what it liked best, and with a slow phone
they kept closing each other's choice for minutes. The dialler now says "go" on one,
and only that one counts.

## The app

**`ValueNotifier` and one scope object, no state library.** The engine already
owns the state and reports every change. The app needs something that listens and
redraws, which Flutter has. *Turned down:* Riverpod and go_router, which 1.5 used.
There are about ten screens and one of them is home.

**A cloth instead of an avatar.** The pattern comes from the device's public key,
so it cannot be chosen, copied by picking the same picture, or run out. It is an
aid for the eye only. The six digits are what proves who is there.

**The home screen is the app.** No tabs. People open it to do one thing, and both
halves of that thing are on the first screen.

**The mark is two half circles, not a letter.** Two earlier marks, a K woven as
cloth and a K folded from a ribbon, were turned down by the owner. This one is one
whole cut once, with each half slid past the other: it says "share" without a
letter, works in one colour and still reads at 16 pixels. No trademark search was
done.

**The opening hides the start instead of adding to it.** The engine and the home
screen get ready behind it, a tap ends it, and it is short when files are waiting.

**On Android the engine belongs to the process, not to the window.** A foreground
service keeps the process, the Wi-Fi and the processor awake while files move, so
closing the window or turning off the screen does not stop them.

**The Mac app is not sandboxed.** Files go to any folder the person picked and a
transfer can be carried on the next day, both of which the sandbox forbids
without extra bookkeeping. The App Store would need that work first.

**Hive stays, for history.** It is what 1.5 used, so old history is kept.

**Kotlin, Gradle and the Android plugin were moved to current versions**, because
current versions of the plugins the app uses ask for them.

## iPhones and everything else without KarlShare

**A page in the browser, from the phone itself.** Between Android and iPhone the
problem is the app that one of the two does not have. The device with KarlShare
serves a small page on the Wi-Fi, the other scans a code with its camera, and that is
all. It works with no internet. *Turned down:* waiting for the iPhone app, which
needs a Mac, a paid account and Apple's approval, and still leaves the person who has
not installed it. *Turned down:* a website in the middle, because files would go over
the internet, or the page would at least need it to open.

**Plain HTTP, and both screens say so.** See section 8 of the protocol. The
alternative was a certificate warning in Safari on the first screen a new person
sees. Between two KarlShares nothing changed: that stays encrypted.

**Reading the code is the yes.** Between two KarlShares a person confirms six digits
once. Here the code is on the screen of the one who opened the page a moment ago, so
whoever can scan it was shown it. Closing the screen ends it for everyone.

**Several people, one code.** Each visitor gets a word of their own and is a line of
their own on the screen, so one person can give the same photos to a whole family.
The code stays on the screen while files move: the next one is waiting to scan it.
Each line shows how far that visitor is, and one tap on it opens what they sent.
*Turned down:* opening the transfer by itself, as between two KarlShares. It hid the
code from the second person, and ten visitors left ten finished screens to close.

**Giving away the app by hand.** Somebody without KarlShare used to be the end of the
story. The one thing every Android phone has is a camera and a browser, so the page
hands over the app itself: the very file this phone runs, which costs no data. The
gesture is the point of it. The cloth comes off one screen, is nowhere for a moment,
and falls out of the same fingers on the next. No sensor sees a hand move between two
phones. It does not have to: one screen knows that the cloth was pulled off, the other
that it was touched, and the engine is what they share. *Turned down:* knocking the
phones together and watching with the camera, because a browser on a local address
gets neither. *Turned down:* NFC, because Android removed Beam and many phones here do
not have it. Whoever cannot or does not want to pull has a button for each step.

**Quick Share first, the code second.** The landing needs both phones on one network,
and joining somebody's hotspot is just what a person without the app does not want to
do. A phone with nothing of ours on it can be reached without a network by one thing
only: Quick Share, which Google and Samsung put there. So the same pull opens it with
our APK inside. The price is that nothing can be shown on the other screen, and that
Quick Share does not say how it went, so ours only says what they do next. *Turned
down:* hiding the code away. Where both phones are on the same Wi-Fi, the landing is
the better show.

**A computer hands it on only if it has it.** A phone always has its own APK. A
computer needs one next to it, and never fetches one: that would be the data this is
meant to save.

**One ZIP for many files.** Safari saves one file for each tap. The page explains how
to get the photos from the ZIP into Photos, and opens that help by itself. A single
photo needs none of it: hold it, then Save to Photos.

**The page has no framework and no build step.** It is one HTML file, one style sheet
and two scripts, together 75 KB without the typeface. It has to load at once
from a phone. The cloth is drawn by a second version of the same code in JavaScript,
and a test holds the two against each other.
