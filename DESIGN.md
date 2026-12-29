# How KarlShare looks, and why

## The idea

In Daboya, in northern Ghana, indigo cloth is woven in narrow strips that are
sewn side by side into a smock, the fugu. Thread by thread, a strip grows until it
is whole.

KarlShare does the same with a file. It cuts it into blocks, sends them along
several streams, and each one lands in its own place. So the app shows exactly
that: **the cloth**. Bare threads are what is still to come. Woven cloth is what
has arrived and been checked. Nothing about it is decoration: the picture comes
from the engine, block by block, and both phones show the same one.

Every device has its own pattern, made from its key. The same device always looks
the same, and two devices will not share one by accident. That replaces cartoon
avatars. It helps the eye; the proof of who someone is stays with the key itself.

On the home screen the cloths hang from a rod, one for each device nearby, and
drop into place when a device is found. They are the buttons: tap one to send
there, or on a computer drop files on it.

The cloth is the one loud thing. Everything around it is quiet, standard and easy
to use.

## The mark

One whole, cut once, each half slid past the other: something of yours, moving to
someone else, and both still one piece. It is two flat half circles, white and
gold on indigo. It is not a letter with decoration, it has no texture, and it
still reads at 16 pixels and in one colour.

`lib/design/mark.dart` draws it, and everything else comes from there: the icons
(`tool/draw_icon_test.dart`), the opening, and the row in settings. The halves
have moved half a radius each, along a cut at 45 degrees. In one colour a small gap
keeps them apart. Never outline it, shade it, or put it on a pattern.

It has its own three colours, `#1B2583`, `#FFFFFF` and `#FFB92E`, used nowhere else
in the app.

## The opening

`lib/screens/opening.dart`. The system shows a white disc on the mark's indigo.
The app takes over from exactly that picture, cuts the disc into the mark, says
the name, and then the screen itself opens along the same cut, with the app
behind it.

- About a second and a half, and it adds no waiting: the app gets ready behind it.
- A tap ends it. It is short when files or a link are waiting.
- It counts frames, not only time, so a slow phone shows it slower instead of
  skipping it.
- With reduced motion the mark stands still and fades.

## Colour

Named after what they are for. Values live in `lib/design/theme.dart`.

| Name | Light | Dark | Job |
|---|---|---|---|
| ground | `#EDF0F7` | `#080C24` | Behind everything |
| surface | `#FFFFFF` | `#0C1130` | Lists, sheets, the side column |
| sunk | `#E3E8F2` | `#212B5E` | Fields and quiet buttons |
| ink, ink2, ink3 | `#141A3D` `#48507A` `#5A628C` | `#F0F2FB` `#B0B8E0` `#939CCB` | Text: say, support, aside |
| field | `#D9E1F6` | `#151D4E` | The wall the cloth hangs against |
| fieldRaised | `#F4F7FE` | `#27326F` | Buttons and cards on that wall |
| primary | `#25317A` | `#E7EBFA` | The one main button |
| thread | `#FFBE3D` | same | One job: this needs an answer from you |
| done | `#14724A` | `#6CD9A5` | Arrived |
| fail | `#B3243A` | `#FF9AA5` | Did not work |

Light and dark follow the phone: people use this in full sun in a courtyard and in
a dark hostel room.

All text is at least 4.5:1 on every ground it sits on, and a test checks that
(`test/access_test.dart`).

## Type

One family, Onest, bundled. It was picked by test: of 22 candidates it is the only
one with the letters people's names need here, Ɛ Ɔ Ŋ Ɖ Ƒ Ɣ Ʋ. Weight and size do
the work: 800 for the one thing on a screen, 600 for names and buttons, 400 to 500
for the rest. Numbers that change have equal widths.

Sizes: 13, 15, 17, 22, 30, 44, and 64 for the number on a wide screen. A headline
takes the largest of these at which its longest word still fits, so a long name or
large system letters never break a word.

## Space and shape

Steps of 4. 20 at the screen edge, 32 between groups, 12 inside a row. Rows are 64
high; anything you can tap is at least 48.

Corners: 16 for buttons, 14 for fields, 24 for sheets and panels. Cloth has none:
it is cut straight.

Depth comes from tone. Only the cloth has a shadow, because it hangs.

There is no navigation bar. The home screen is the app; everything else is one
step from it and goes back to it. From 840 wide, what was sent lately moves into a
column of 400 beside the cloth.

## Motion

- A device appears: its cloth drops from the rod, swings and settles.
- A block lands: its cell of the cloth is woven in.
- Something is still coming: a shuttle runs along the edge being woven.
- Finished: the cloth comes off the loom, once.
- Giving KarlShare away: the cloth is really pulled off. It lets go of the rod ring by
  ring, nearest to the fingers first, with a tick in the hand for each. Off the rod it
  hangs from the fingers. On the other phone it falls out of them, flies to the rod and
  is woven while the app arrives. Let go too early and it flies back.
- Pressing: 0.97 in 120 ms.
- Screens use the platform's own transition.

The cloth is a mesh drawn over two small images, in a layer of its own. It stops
computing when it hangs still. While files move, the loom redraws at most every
40 ms, and only if at least a pixel has changed: drawing must never take power
from sending. With reduced motion on, things appear without travelling.

## The page an iPhone opens

The same world in a browser: the cloth of the device that sends hangs from the rod,
its name is the headline, and the files are on the sheet below. It weaves while files
move. It takes light or dark from the iPhone. One main button at a time, and it says
how many files it saves. What Safari does with a file is explained where it is
needed, in the words that Apple's own buttons have.

## Words

Plain and short. "Send", "Receive", "Accept", and the same word all the way
through. Errors say what happened and what to do. No "peer", "session" or
"handshake".

## Not this

Radar rings. Cartoon avatars. Progress circles. Glass. Gradients. A phone drawing
in the empty state. Capital-letter labels.
