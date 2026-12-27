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

The cloth is the one loud thing. Everything around it is quiet, standard and easy
to use.

## Colour

Named after what they are. Values live in `lib/design/theme.dart`.

| Name | Light | Dark | Job |
|---|---|---|---|
| ground | `#EDF0F7` | `#0C1130` | Behind everything: bleached cotton, or the dye vat |
| surface | `#FFFFFF` | `#161D45` | Lists, sheets |
| sunk | `#E3E8F2` | `#0F1538` | Fields and empty tracks |
| ink, ink2, ink3 | `#141A3D` `#48507A` `#5A628C` | `#F0F2FB` `#B0B8E0` `#8C95C4` | Text: say, support, aside |
| field | `#25317A` | `#1D2763` | The indigo region: you, and any transfer |
| thread | `#FFBE3D` | same | One job: this needs an answer from you |
| done | `#14724A` | `#6CD9A5` | Arrived |
| fail | `#B3243A` | `#FF9AA5` | Did not work |

Light and dark follow the phone: people use this in full sun in a courtyard and in
a dark hostel room.

All text is at least 4.5:1 on every ground it sits on.

## Type

One family, Onest, bundled. It was picked by test: of 22 candidates it is the only
one with the letters people's names need here, Ɛ Ɔ Ŋ Ɖ Ƒ Ɣ Ʋ. Weight and size do
the work: 800 for the one thing on a screen, 600 for names and buttons, 400 to 500
for the rest. Numbers that change have equal widths.

Sizes: 13, 15, 17, 22, 30, 44, and 64 for the number on a wide screen.

## Space and shape

Steps of 4. 20 at the screen edge, 32 between groups, 12 inside a row. Rows are 64
high; anything you can tap is at least 48.

Corners: 14 for buttons and fields, 24 for sheets and panels. Cloth has none: it is
cut straight.

Depth comes from tone, not shadow.

## Motion

- A block lands: its cell fades in over 220 ms.
- Looking for devices: one shuttle passes along the bare threads.
- Finished: one line of light crosses the cloth, once.
- Pressing: 0.97 in 120 ms.
- Screens use the platform's own transition.

Only opacity and position move. The cloth is two small images drawn in up to 120
pieces, in its own layer, and stops drawing when nothing changes. With reduced
motion on, things appear without travelling.

## Words

Plain and short. "Send", "Receive", "Accept", and the same word all the way
through. Errors say what happened and what to do. No "peer", "session" or
"handshake".

## Not this

Radar rings. Cartoon avatars. Progress circles. Glass. Gradients. A phone drawing
in the empty state. Capital-letter labels.
