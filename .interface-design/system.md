# KarlShare interface system

Read `DESIGN.md` first: it holds the idea, the mark, the colours, the type and the
motion. This file holds the measurements that repeat.

- **Depth:** tone only. ground, then surface; field, then fieldRaised. The cloth is
  the only thing with a shadow.
- **Base unit:** 4. Screen edge 20 (phone), 40 (wide). Between groups 32.
- **Row** (`KsRow`): 64 high, 12 between parts, title 17/600, second line 15/400
  ink2.
- **Swatch:** the device's cloth, 40 by 40 in rows, straight corners.
- **Button** (`KsButton`): 56 high, 64 on home and welcome, corner 16, 17/600, fills
  the width on phones. One main button on a screen; the others in tone.
- **Chip and small button:** 40 high inside a 48 target.
- **Sheet:** corner 24 at the top, 20 padding, scrolls when it must, the action last.
- **Wall** (`Wall`): the field behind cloth, to the screen's edges, with the panel
  below it cornered at 24.
- **Headline** (`Headline`): picks its own size. Give it `width` inside
  `IntrinsicHeight`.
- **Wide layout from 840:** the wall takes the room, the side column is 400.
- **Focal point on each screen:** home, the cloths; choosing, the pictures;
  transfer, the loom; question, the name of who is asking; code, the digits.
- **Asking for permissions** (`Ready`): one row for each, the button at its side,
  under it with large letters. Done is a green tick and a word. The way on without
  is there from the start, and grey until it works, so nothing moves.
- **One yellow thing at a time.** If two things need an answer, the first in line
  is yellow.
- **Every screen is drawn by tests** in both themes, at 375 and 1440 wide, and
  checked at 320 wide and with letters twice the size: `test/`.
- **A code to scan** (`CodeWall`): the code hangs from the rod like a cloth, white in
  both themes, so a camera can read it. The headline says what to do with it.
- **Who is at the code** (`GuestRow` in `door.dart`): one row each, the newest next to the
  code, who has left at the end. While files move, a strip of cloth 14 high grows under
  the row. Headline and line under it keep their height, so the code never moves while
  someone aims at it. Nothing opens over it by itself, except a question from another
  KarlShare. Several batches from one device: the row adds them up, a tap lists them.
- **A cloth to pull off** (`PullOff`, with `LooseCloth` in it): 22 of slack before the first ring lets go, off
  the rod after 150. Pulled off, it is drawn above everything and takes no touch. Each
  step has a button too, and with reduced motion a tap does it.
- **The page in the browser** (`assets/web`): the same measurements in CSS. Buttons
  side by side when both fit, else one under the other, never wider than 560
  together. Tiles at least 100, gap 6, corner 12. Every control 44 or more. A
  question before anything is thrown away.
