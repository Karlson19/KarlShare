# KarlShare Link Protocol, version 5

One protocol, implemented once in Dart (`packages/karlshare_engine/`), run by every
platform.
Versions 1 to 4 are not compatible and are refused with a clear message.

| Port | Use |
|---|---|
| UDP 8987 | Finding devices |
| TCP 8988 | Control link (TLS 1.3) |
| TCP 8989 | Data streams (libsodium) |
| TCP 8990 | A web page for devices without KarlShare (HTTP), only while it is open |

If a TCP port is taken, a device picks a free one and says so in its beacon, its
QR code and its handshake. All integers are big-endian.

## 1. Identity

Each installation has one Ed25519 key pair, made on first run. **The public key
is the device id.** Names and addresses can change; the key is who you are.

## 2. Finding devices

A beacon is one JSON datagram:

```json
{"k":"karlshare","v":5,"t":"here","id":"<64 hex>","name":"Ama's phone","os":"android","port":8988}
```

`t` is `here` (I exist), `who` (I exist, please answer me directly), `bye`, or
`call` (please dial me; see below).
Beacons leave through every real network interface in three ways, because
networks block different ones:

1. broadcast, to `255.255.255.255` and the subnet broadcast address
2. multicast, to `239.255.83.75`
3. **unicast**, asking each address in the local /24 in turn, only while someone
   is looking at the device list. This is the one that works on iOS, which
   blocks the other two, and on routers that drop broadcast.

A beacon is a hint and is never trusted. Identity is proven in section 4.

### Call me back

A firewall or an odd router can let one device dial the other but not the other
way round. Windows blocks incoming connections until told otherwise. So when a
dial fails, or has not succeeded after 1.2 s, the device sends a beacon with
`"t":"call"` and `"to":"<id>"`, once a second for twelve seconds, and the other side
dials instead. It goes back along the way the other device was last heard, which
is what lets it through a firewall that only admits answers.

The caller keeps dialling every two seconds meanwhile, because the network may just
have come back.

This gives the caller nothing: it could have dialled itself, and it still has to
prove who it is. A device that is hidden from others only answers devices it has
met.

## 3. Connecting without discovery

**QR code:** a link holding everything needed to connect.

```
karlshare://join?v=5&i=<id>&k=<one-time secret>&a=<ip,ip>&p=<port>&n=<name>[&s=<wifi name>&w=<wifi password>]
```

It lists every address the device has. The scanner tries them together and keeps
the first that proves the right identity. With `s` and `w` it joins that Wi-Fi
first.

**Typed address:** `192.168.1.20` or `192.168.1.20:8988`.

## 4. The control link

TLS 1.3 with a throwaway certificate. TLS supplies secrecy; identity is proven
inside it by signing the certificate this very connection used, so signatures
cannot be replayed on another connection.

Frames are a `u32` length and a JSON object with a type `t`. Before both sides
are authenticated the limit is 64 KB; afterwards 64 MB.

```
C → S  hello  {v, commit, name, os}            commit = H(nonceC ‖ idC)
S → C  hello  {v, id, nonce, sig, name, os, dataPort}
                                               sig = Sign_S("KLP5-S", certS, commit, nonceS)
C → S  auth   {id, nonce, sig, port, aes, known, qr?}
                                               sig = Sign_C("KLP5-C", certS, nonceC, nonceS, idS)
S → C  ready  {aes, known}
C → S  go     {}
```

`H` is BLAKE2b-256. After `go` both sides are equal: either may offer files,
whichever of them dialled.

A device often has several addresses, and all of them are dialled. The dialling
side keeps the first connection that gets as far as `ready`, says `go` on it, and
closes the rest. The other side uses a connection only once it hears `go`. Without
that the two can settle on different ones and close each other's for ever. If both
sides dialled at the same moment, the connection dialled by the lower id stays.

### First meeting: the six digits

If the devices have never met and no QR code was used, both show the same code:

```
code = H("KLP5-SAS", idC, idS, nonceC, nonceS, certS) mod 1,000,000
```

Someone in the middle gives the two screens different digits. The client commits
to its nonce before seeing the server's, so an attacker gets one guess in a
million, not unlimited tries. Files move only after **both** people confirm: the
sender's device first sends `knock {id}`, which shows the digits on the other
screen and says nothing about the files, and sends the offer once its own person
has said the digits match.Each device then remembers the other's key and never
asks again. `known` tells each side whether the other still remembers it.

Both screens show the digits until both people have agreed to something on this
link, and not after that.

### QR codes skip the digits

The scanner already knows the right id from the screen. It proves it saw the
screen with `qr = H(key = k, certS, idC, nonceS)`.

### Staying alive

Either side sends `ping` after 3 s of silence. After 15 s with nothing received
the link is dead and its transfers go to *reconnecting*.

## 5. A transfer

```
sender                                   receiver
offer {id, epoch, files, key}      →
                                   ←     accept {id, epoch, token, have, filed}   or decline {code}
══ data streams ══════════════════════▶
                                   ←     got {id, b: [[file, first, count], …]}
seal {id, files}                   →     (all of these were read, unchanged)
                                   ←     filed {id, files}
                                   ←     done {id}
```

- `files` is a list of `[path, size, modified]`. Paths use `/` and may hold
  folders.
- `have` says which blocks the receiver already holds and `filed` which files are
  finished, so **resuming is just offering the same `id` again**. `epoch` counts
  the offers, so an answer to an old one is ignored.
- `got` means written to disk and checked. The sender's progress bar counts only
  these.
- `seal` protects against a file edited while it was being sent: the sender
  checks its size and time again before sealing it.
- **Only `done` makes a transfer complete.**

Also:

- `pause`, `resume`, `cancel {code}`
- `drop {file, code}`: leave one file out and carry on with the rest
- `again {file, block}`: send this block again
- `halt {code}`: stop here but keep everything, for example when the disk is full
- `continue {id}`: the receiver asks for the offer again after a lost link
- `bye {code}`: sent instead of a transfer message when the digits did not match

There is no message that asks for a file or a folder listing. A connected device
can offer files, and that is all it can do.

## 6. Data streams

The side that dialled the control link also opens the data streams, whichever
way the files travel, so only one device has to be reachable.

A stream opens with `"KLPD" ‖ u8 5 ‖ token[16] ‖ u16 index`. The sender then
writes a random 16-byte prefix and records:

```
u32 length ‖ AEAD( u32 file ‖ u32 length ‖ u64 offset ‖ u64 xxh64 ‖ data )
```

- **A block is 1 MiB.** It is the unit of sending, checking, confirming and
  resuming. Files shorter than that are one block.
- **Cipher:** AEGIS-256 when both devices have AES hardware, otherwise
  XChaCha20-Poly1305. Both come from libsodium.
- **Key:** 32 random bytes, new for every offer, sent inside the TLS link.
- **Nonce:** the random prefix, then a counter. The token and stream index are
  authenticated with each record, so records cannot be moved between streams.
- **xxHash64** covers the block from the sender's disk to the receiver's, and is
  kept in the receiver's journal so a resumed file can be re-checked.
- Closing the connection ends the stream. Blocks that were not confirmed by then
  are sent again on another one.

## 7. What the receiver does with a name

Names come from another device, so they are treated as hostile. Each path is
split; empty parts, `.` and `..` are dropped; characters that any supported
system forbids become `_`; Windows device names get a prefix; long names are
shortened. The result can only be inside the save folder.

Blocks are written into a hidden folder inside the save folder and the file is
renamed into place when whole. A half-received file is never visible under its
real name, and an existing file is never overwritten.

## 8. Devices without KarlShare

An iPhone, or anything else with a browser, can send and receive through a page.
The page is served by the device that has KarlShare, and only while its screen with
the code is open.

**It is plain HTTP and it is not encrypted.** A browser accepts HTTPS only with a
certificate from an authority, and none is given for an address like 192.168.1.20.
With a certificate of our own, Safari shows a warning that people should not learn
to click away. So whoever can listen in on that Wi-Fi can read what is sent this
way. Both screens say so. On a Wi-Fi the phone makes itself, only those who scanned
its code are on it.

What it does protect is who gets in. Every address holds a long random word:

| Address | What it is |
|---|---|
| `/<word>` | What the QR code holds. Gives the visitor a word of their own and sends them on |
| `/` | For typing the address. Asks for the six digits shown beside the code |
| `POST /digits` | Checks them. After eight wrong tries there are new digits and a wait of 30 s |
| `/g/<own word>/` | The page |
| `…/now` | What is offered and how far things are. Asked again and again while the page is open |
| `…/file/<n>/<name>` | One file. Ranges work, so a browser can carry on |
| `…/show/<n>`, `…/small/<n>` | A photo to look at, and its small picture |
| `…/all/<name>` | All of them as one ZIP that is made while it is sent. `?n=3,5` for some |
| `POST …/send` | The names and sizes of what the visitor wants to send |
| `POST …/send/<id>/<n>?at=N` | One file, from byte N. `GET` says how much has arrived |
| `…/live` | An event stream with one number, sent at once when it changes: `hand` below |
| `POST …/touched` | The cloth was put down here. 409 when there is nothing in the hand |
| `POST …/stop/<id>`, `…/again/<id>`, `…/bye` | Stop, carry on, and leaving the page |

- There are no cookies. Closing the screen makes every one of these words useless.
- The `Host` of each request has to be an IP address. That stops a website from
  reaching the page through the visitor's own browser under a name of its own.
- The page loads nothing from anywhere else, and its content policy forbids it to.
- Names of files that come in are treated as in section 7. A file that breaks off is
  carried on from the last byte that was written.
- When KarlShare itself is given away, `now` has `gift`, and `app` with its number,
  name and size. It is fetched like any other file. `hand` is 0 while the cloth hangs
  on the rod, and otherwise counts how often it was pulled off. A visitor that sends
  `touched` is remembered with that number, so an old touch never answers for a new
  one.
- An app that comes over plain HTTP could be swapped on its way by somebody who
  controls the Wi-Fi. Give it away on a Wi-Fi you trust, or on the one the phone makes.
- What a browser says about itself ("iPhone") is only a label, never a permission.
