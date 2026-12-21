# Animation

All animation is **tables + a frame counter**, not code per effect.

## Sprite frames (verified in the skeleton)

A sprite's image is one byte, the block number at `$07F8 + n` (screen base + `$3F8`; block =
address / 64 within the VIC bank). Animating is writing a different byte.

```asm
lda frame ; lsr ; lsr ; lsr ; and #$01 ; tax      // new frame every 8 ticks, 2 frames
lda ship_frames,x ; sta $07f8
ship_frames: .byte 128, 129
```
- **Global clock** (`frame >> n`) is free and good for ambient loops (thrusters, coins).
- **Per-entity timer** for things that must start at their own time (explosions, enemies that
  spawn mid-frame): arrays `e_anim_timer`, `e_frame`, `e_anim_speed`; on timer zero reload
  it, advance `e_frame`, wrap at the frame count. (Assembled, unverified at runtime.)
- **State → animation map**: `anim_base[state]` and `anim_len[state]` tables; the frame
  pointer is `anim_base[state] + e_frame`. Changing state resets `e_frame`/timer to 0.
  Walk, idle, jump, hurt, die become rows of two tables, not branches.
- **One-shot vs loop**: loops wrap, one-shots stop on the last frame (or free the slot when
  an explosion ends: `active = 0`).
- The VIC cannot flip a sprite: draw both directions, or generate the mirrored copies in
  code at start-up into a second set of blocks.
- Pointers go in `$07F8-$07FF` only for the *current* screen; moving the screen or the VIC
  bank moves them too (the `c64-scrolling-and-banking` skill).
- Shape data placement, multicolour, priority and expansion belong to the `c64-sprites` skill.
  Sprite art as text (the macro `SpriteArt` in the skeleton) keeps shapes reviewable in diffs.

## Character animation

- **Charset animation**: redefine a few glyphs' 8 bytes every N frames: water, lava,
  conveyor belts, flickering torches animate **every instance on screen at once** at the
  cost of 8 bytes per glyph per frame. Keep animated glyphs together so one loop updates
  them. Use a second charset and flip `$D018` for bigger changes (needs two charsets in RAM).
- **Screen animation**: change screen RAM codes (e.g. tile frame A to B across a cached list
  of cells). Cost grows with cells; prefer charset animation when many cells share a glyph.
- **Colour cycling**: rotate colour RAM or a gradient through a table (a `colour_table` of
  16-32 bytes, offset by the frame counter). Pure table lookups, extremely cheap; also works
  per-raster-line for `$D021` bars.
- **Border/background flash**: write `$D020`/`$D021` for hit flashes or damage (one store,
  decay with a counter).
- **Scrolling tiles** (conveyor): rotate the glyph bytes (`asl`/`rol` or `lsr`/`ror`).

## Timing and speed

- Per-frame counters, one byte each. At 60 Hz, `frame & 7` = 7.5 changes/s. At 50 Hz 6.25/s:
  slower on PAL. Scale only where it matters (most animation reads fine on both).
- Don't update every entity every frame if it doesn't show: animate far or off-screen
  entities every 2nd-4th frame, or not at all.

## Game-feel animation (cheap and effective)

- **Hit flash**: set `$D020` to white for a frame or two, or switch the sprite colour.
- **Screen shake**: offset the scroll registers from a small decaying table each frame
  (assembled, unverified at runtime): X scroll low 3 bits of `$D016` (OR `#$C8` for 40 cols),
  Y scroll low 3 bits of `$D011` (OR `#$18` for DEN + 25 rows), plus the default scroll
  baseline so the normal picture is stable. Only low 3 bits move, a ±3 pixel shake.
  ```asm
  ldx shake ; beq done ; dec shake
  lda shake_x,x ; ora #$c8 ; sta $d016
  lda shake_y,x ; ora #$18 ; sta $d011
  ```
  The table values should be centred on your normal scroll value (a scrolling game already
  writes `$D016`/`$D011`: add the shake to *that* value, don't overwrite it).
- **Squash/stretch** isn't practical on hardware sprites; use sprite expansion (`$D017`,
  `$D01D`) sparingly and extra frames.
- **Particles**: a pool of tiny entities (chars or one-pixel sprites) with `life` counters;
  same SoA pattern as enemies.
- **Death/respawn blink**: toggle sprite-enable bit on `frame & 4`.
