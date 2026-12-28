# How fast it is, and how that was measured

Every number here was measured, on the machine and in the way described. None is a
promise about your Wi-Fi.

Machine: laptop with an i7-8750H, 14 GB of memory, NVMe SSD, Ubuntu 26.04. Sender
and receiver are separate processes that talk over the network stack, with the
real protocol, encryption, checks and disk writes. Received files were compared
with the originals by SHA-256. The programs were compiled ahead of time, as in the
app; under `dart run` they use far more memory, because the compiler is in there too.

## The engine alone

Loopback, so no Wi-Fi in the way. This shows the limit of the code.

| 2 GB file, SSD to SSD | Speed | Memory, sender | Memory, receiver |
|---|---|---|---|
| Version 1.5.0 | 22 MB/s | not measured | grows with the file |
| Version 2, AES hardware | 372 to 489 MB/s | about 24 MB | 135 to 170 MB |
| Version 2, no AES hardware | 458 MB/s | about 24 MB | 135 to 170 MB |

An 8 GB file moved at 405 MB/s and arrived identical, with the same memory use.
(1.5.0 measured 18 MB/s on battery, which is the number in the
[review](REVIEW-v1.5.md), and 22 MB/s on mains.)

## On a link that behaves like Wi-Fi

Loopback shaped with `tc` to a fixed speed, delay and loss. 512 MB.

| Link | 1.5.0 | Version 2 | Most the link allows |
|---|---|---|---|
| 600 Mbit/s, 2 ms, 0.05 % loss | 17.4 MB/s | 70.3 MB/s | 75 MB/s |
| 150 Mbit/s, 5 ms, 0.2 % loss | 5.9 MB/s | 17.5 MB/s | 18.75 MB/s |

So on both, the link is now the limit and not the code.

## The real apps, phone and laptop

The release builds of the Android and the Linux app, sending through their own
screens. The phone is Google's Android 17 emulator, held to four processor cores and
2.5 GB of memory, so this is a test of whether transfers survive and not of speed:
its network carries 3.0 MB/s to the phone and 4.8 MB/s from it with no app at all.

One 2.3 GB film, laptop to phone, while this was done to it:

| What happened | What the transfer did |
|---|---|
| The laptop could not dial the phone, which sits behind address translation | The phone was asked to call back. Connected 2.2 s after the tap |
| Screen off for 47 s, forced into deep sleep | Kept going, at 3.2 MB/s |
| App in the background for 40 s | Kept going, at 3.7 MB/s |
| Wi-Fi off for 25 s | Moving again 14 s after the phone had an address, by itself |
| App killed, opened again after 20 s | Checked the 763 MB it had, moving again after 31 s, by itself |
| Paused from the laptop with the screen off (an earlier run) | Both stopped at the same byte and said who paused |

It arrived in 742 s, all of that included, at 3.4 MB/s while data was moving. The
SHA-256 was the same as the original's.

The same film went back from the phone to the laptop through Android's share menu,
with the phone's screen off and forced into deep sleep from the first seconds on:
820 s, 2.8 MB/s, the same SHA-256.

## A real phone

A Samsung Galaxy A36 with Android 17, and the Linux laptop connected to the phone's own
hotspot, on 2.4 GHz. Release builds, one file of 200 MB. The phone's network without
the app is one plain TCP connection, measured once just before.

| | Without the app | KarlShare | SHA-256 |
|---|---|---|---|
| Laptop to phone | 2.9 MB/s | 4.1 MB/s, 48 s | the same |
| Phone to laptop, through the share menu | 5.1 MB/s | 8.5 MB/s, 23 s | the same |

The two found each other by themselves. While sending, the app took a quarter of one of
the phone's processor cores and 218 MB of memory.

## Not measured

- Two real phones with each other, and any phone on 5 GHz Wi-Fi.
- A real phone with its screen off or the app in the background.
- iPhone, Mac and Windows, on any link.
- Battery use.

To measure it yourself, run the two commands under "Try the engine without the
app" in the [README](../README.md) on two computers.

## The page for iPhones

A Samsung Galaxy A36 served the page and a laptop opened it, as an iPhone would. Each
file was compared afterwards and was the same.

| | One file | Several, as one ZIP |
|---|---|---|
| Over the phone's own hotspot, 2.4 GHz | 10.0 MB/s | 10.2 MB/s |
| Over a USB cable, to leave the Wi-Fi out | 37.9 MB/s | 37.7 MB/s |

So here the Wi-Fi set the pace, not the phone. A ZIP of 4.5 GB from the laptop to
itself went at 91 MB/s, was found whole by two other programs, and took 54 MB of
memory. The browser was WebKitGTK, which shares its engine with Safari. **No iPhone
was used.**
