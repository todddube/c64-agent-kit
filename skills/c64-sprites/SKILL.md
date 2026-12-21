---
name: c64-sprites
description: "Commodore 64 sprites in depth: pointers at screen+$3F8 and the VIC bank, hires vs multicolour, X/Y expand and the $D017 crunch bug, X MSB ($D010), priority ($D01B), sprite collision registers ($D01E/$D01F) and their gotchas, sprite DMA cycle stealing and badline interplay on NTSC (65 cycles, 263 lines) and PAL, raster-IRQ sprite multiplexing (sort by Y, 21-line reuse, IRQ chain, cycle budget), sprites in the open border, animation frame tables, pre-shifted/rotated frames, sprite editors (SpritePad). Includes a tested KickAssembler 16-sprite multiplexer. Use when sprites are missing, flicker, are cut off or ghost, when asked for more than 8 sprites, sprite animation, collision detection, or sprites over borders."
---

# C64 sprites

Register bits and the pointer/bank rules are in the `c64-hardware` skill
(`references/vic-ii.md`). This skill is what happens **when you use them hard**. NTSC first
(65 cycles x 263 lines = 17095/frame), PAL (63 x 312 = 19656) second.

## Start from the multiplexer template

`templates/sprite_mux.asm`: 16 sine-moving sprites on the 8 hardware sprites; insertion
sort on last frame's order, double-buffered list, a top IRQ (line 16) plus one reload IRQ
per extra sprite, X MSB handled, a 2-frame animation (disc/ring), generated shapes,
RUN/STOP exit. **Tested** (build, NTSC and PAL screenshots, counters over 108 s NTSC):

```sh
python3 <c64-toolchain skill>/scripts/c64.py build <this skill>/templates/sprite_mux.asm --odir /tmp/mux
python3 <c64-toolchain skill>/scripts/c64.py shot /tmp/mux/sprite_mux.prg --seconds 4 --out /tmp/mux.png
python3 <c64-toolchain skill>/scripts/c64.py peek /tmp/mux/sprite_mux.prg --seconds 8 --mem 0006 0006   # late frames: expect 0
```
Design and numbers: `references/multiplexing.md`. Cycle stealing: `references/sprite-dma-timing.md`.

## Rules that prevent most sprite bugs

1. **Pointers** are at `screen + $03F8 + n` (default `$07F8`); value = address within the
   VIC bank / 64. Moving the screen with `$D018` or the bank with `$DD00` moves the
   pointers too. Shapes can't sit where the VIC sees char ROM (`$1000-$1FFF` in bank 0/2).
2. **Y register = first display line - 1.** The VIC compares Y with the raster at the end
   of a line, so a sprite shows on lines Y+1..Y+21 (42 lines if Y-expanded). Visible
   top-left pixel of a 40x25 screen: X=24, Y=50.
3. **X is 9 bits**: `$D000+2n` plus bit n of `$D010`. Update `$D010` from a shadow byte
   (`and`/`ora` with a per-slot mask); it is not readable per sprite.
4. **Never rewrite a sprite's X/Y/pointer while it is being drawn**: the change takes
   effect mid-shape (cut, shifted or swapped image). Reuse a slot only from line Y+22 on.
5. **Y < 56 gets a ghost twin on PAL when the bottom border is open** (see the
   `c64-demo-framework` skill's `references/borders-and-blanking.md`). Keep Y >= 56.
6. **Collision registers** `$D01E/$D01F` clear on read: read once per frame into a
   variable, test bits from the copy. They say *which sprites*, not where. Pixel-exact or
   per-pair work is software (box tests, using the Y-sorted list to stop early).
7. **Multicolour**: bit pairs `01`=`$D025`, `11`=`$D026` (shared by all sprites), `10`=own
   colour `$D027+n`; pixels are 2 wide, so X moves in 1-pixel steps but shapes in 2.
8. **Priority**: lower number in front; `$D01B` bit n puts sprite n behind foreground
   pixels (char bit pair `10`/`11` in multicolour text; `01` counts as background).
9. **`$D017` crunch bug**: clearing a Y-expand bit exactly in cycle 15 of a line (flip-flop
   not set) corrupts the sprite's MCBASE and garbles its rows. Don't toggle `$D017` during
   a sprite's lines; change it in the gap between reuses, away from cycle 15. (Per Bauer's
   VIC article; the fix timing is **unverified** in this kit.)
10. **Each active sprite costs ~2 CPU cycles per line** it is on, and 3 cycles of BA warning
    before the first one. 8 sprites = ~16+ cycles a line; plan raster code per line.
11. **Screenshots of moving sprites can tear**: `c64.py shot` stops at an arbitrary raster
    line and VICE shows the new frame above it and the old one below, so sprites crossing
    that line look cut. Not a bug. Choose `--boot` so the stop lands in the bottom border
    (`(boot + seconds*clock) % cycles_per_frame` near line 255 NTSC) for a clean shot.

## Border and animation notes

- Sprites show through the open top/bottom border (24-row trick); the side border needs
  cycle-exact `$D016` writes and a stable raster: see the `c64-demo-framework` skill and
  the `c64-scrolling-and-banking` skill. Sprites in the closed border are hidden.
- **Animation**: keep frames contiguous (blocks `N, N+1, ...`) and animate by changing the
  *pointer* only: `ptr = base + frame_table[tick >> shift]`. Per-sprite phase offset =
  add the sprite index. Pointer writes are free; 64-byte blocks, 63 used (byte 64 is free
  for your own flags, but keep it zero if you rely on blank data).
- **Rotation / pre-shift**: generate frames at build time with KickAssembler scripting
  (the template builds its disc and ring that way). Smooth X below 8 px needs no
  pre-shift (X is per pixel); pre-shifting is for *bitmap/char* blitting, not sprites.
  Rotation = N pre-rotated frames (16 or 32) indexed by angle.
- **Editors**: SpritePad (exports raw/KickAssembler data), Sprite Editor in CharPad's
  family, VICE's own sprite view (`c64-vice-debugging` skill). Hand-drawn art as strings
  assembled by script macros is also fine (see the Spritro demo in the C64-Projects repo).
- In-repo working examples (by description): `spritemove/main.asm` is a 4-16 ball
  multiplexer with write lists, border held open and collisions, ~64 late frames in 4400
  at 16 balls on NTSC; `scroller/` reuses all 8 sprites below its logo.

## Related skills
`c64-hardware`, `c64-demo-framework`, `c64-vice-debugging`, `c64-code-review`,
`c64-fli-graphics`, `c64-sid-music`, `c64-game-architecture`, `c64-scrolling-and-banking`.
