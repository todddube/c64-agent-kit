# Entities, fixed point, tables, collision, random, score

## Entity pools: structure of arrays

The 6502 indexes **bytes**, not records: `lda e_x,x` is 4 cycles in zero page and the
index is the entity number. So store each field in its own array (SoA), not one struct per
entity. In the skeleton:

```asm
.label e_active = $20    // 4 bytes each, X = 0..3
.label e_x      = $24
.label e_ylo    = $28    // 8.8 fixed: low byte = fraction
.label e_yhi    = $2c    //            high byte = pixel (what the VIC gets)
.label e_vlo    = $30
.label e_vhi    = $34
```
- **Zero page** for the hot arrays (3 cycles vs 4, smaller code, `(zp),y` available); put the
  rest in low RAM (`$0334`-`$03FF`, or a page of your own). Zero page is scarce: ~30 bytes of
  fields per hot entity type is already a lot. The `c64-hardware` skill lists what the
  KERNAL owns; once you take over (`sei`, KERNAL not called) most of it is free.
- **Fixed pool, no allocation**: a slot is free when `active == 0`. Spawn = linear scan for
  a free slot (4-16 slots is cheaper than a free list). For 32+ entities keep a *free list*:
  `free_head` and `next[x]` links, push on death, pop on spawn, O(1).
- **Process in one loop** per type, X counting down (`dex / bpl`, no compare). Keep X as the
  entity index across the loop body; use Y for sprite register offsets (`txa; asl; tay`).
- A dead entity is removed by clearing `active` **and** by dropping its sprite-enable bit
  that frame (the skeleton rebuilds the `$D015` mask from `active` every frame, so an
  inactive slot can never collide or show).
- Different kinds sharing one pool use a `type` array and a jump table (the same rts trick
  as the state machine) to run the right update.
- 8 hardware sprites are the cap per frame; a pool bigger than 8 visible things needs
  multiplexing (the `c64-sprites` skill). Characters-as-entities (bullets, pickups) have no cap.

## Fixed-point 8.8

Position and speed are 16-bit: high byte whole pixels, low byte 1/256 fractions. Speed
1.5 px/frame = `$0180`. Add with carry:

```asm
lda e_ylo,x ; clc ; adc e_vlo,x ; sta e_ylo,x
lda e_yhi,x ;       adc e_vhi,x ; sta e_yhi,x      // yhi is the screen y
```
- Signed velocity added to an unsigned position: sign-extend the high byte (`ldy #0; lda v;
  bpl +; dey; + clc; adc xlo; sta xlo; tya; adc xhi; sta xhi`); assembled, unverified at runtime.
- Sprite X is 9 bits (`$D010` holds bit 8 of each sprite). The skeleton avoids it by keeping
  the playfield below x=256. For the full width keep X as a fraction byte plus a 16-bit
  pixel position (`xlo`, `xhi`), and each frame write `$D010` bit n from `xhi` bit 0.
- Screen y of sprites: visible rows are 50-249; x visible 24-343 (a 40-column screen).
  Coordinates are sprite *top-left*; hitboxes should be offset from there.
- Gravity: `vy += g` each frame (8.8), clamp `vy` at terminal velocity; jump sets `vy`
  negative. Table-driven is easier to tune and free of multiplies:

```asm
jump_dy: .fill 24, round(-7 * cos(i*PI/24))     // signed byte per frame: rise, then fall
sine:    .fill 256, round(127.5 + 127.5*sin(toRadians(i*360/256)))   // page-aligned: .align $100
```
  A phase index into `jump_dy` replaces `vy`; stepping it past the end = grounded/falling.
  `sine` indexed by a phase byte gives wobbling enemies, bouncing pickups, circles
  (x = sine[p], y = sine[p+64] is the cosine). Both tables assemble; unverified at runtime.

## Multiplication and division

Almost never needed in per-frame code; when needed use tables. **Quarter squares**:
`a*b = sq(a+b) - sq(a-b)` with `sq(n) = floor(n*n/4)`, two 512-entry tables:
`sq_lo: .fill 512, <floor(i*i/4)`, `sq_hi: .fill 512, >floor(i*i/4)`. The repo
`spritemove/physics_tables.asm` (in the C64-Projects repo) is a working example.
Divide by a constant by multiplying by its reciprocal in 8.8, or use a `/8` as `lsr ×3`.
Coordinates → tile index: `lsr` three times (pixel/8).

## Collision

### Hardware (VIC-II)

- `$D01E` sprite-sprite, `$D01F` sprite-background: one bit per sprite, set on **pixel**
  overlap of non-transparent pixels, **cleared when read**, latched for the whole frame.
  Read it once into a variable: `lda $D01E; sta tmp`, then test bits.
- Good for "did the ship touch anything" (skeleton: ship = bit 0, enemies = bits 1-4). Bad
  for "which two": with several sprites you only know *who* collided, not with *whom*.
  Pool design: keep non-colliding things (bullets in the skeleton, effects) out of the
  pairs you care about, or check them in software.
- Sprite-background: counts "foreground" pixels only: hires bit set, multicolour `%10`/`%11`
  (not `%01`). Useful for walls in a char-based playfield without any map lookup.
- Collisions register only while sprites are *enabled*, and stale latches survive state
  changes: **read and discard `$D01E` in `play_enter`** (the skeleton does).
- Can also raise an IRQ (`$D01A` bits 1/2), rarely worth it.

### Software AABB with an unsigned range test

Axis-aligned boxes, one subtraction per axis, no signed compare:

```asm
// bullet 8x8 vs enemy 16x16 (top-left coordinates): hit when -8 <= bx-ex < 16
lda b_x ; sec ; sbc e_x,x ; clc ; adc #8 ; cmp #24 ; bcs miss
lda b_y ; sec ; sbc e_yhi,x ; clc ; adc #8 ; cmp #24 ; bcs miss
```
A negative difference wraps to `>= $80` and fails `cmp`. (`margin = bullet width`,
`size = bullet width + enemy width`.) Works as long as the two sizes sum under 128. Tested in
the skeleton (bullet kills enemy, score rises). 9-bit X: compare the 16-bit difference, or
play inside x<256. Order of work: **move everything, then collide, then spawn, then render**,
so the display never shows an overlap that was already resolved.

### Tile and background collision

If the world is a char map, don't test pixels. Convert the entity's *feet/edges* to a cell and
index the map (or the screen RAM itself, when the playfield is not scrolled):

```asm
cx = X-24, cy = Y-50        // sprite coords to playfield pixels
cell = (cy>>3)*40 + (cx>>3) // row_lo/row_hi tables hold the row start addresses
lda (src),y  -> char code -> lookup solid_table[char] (or: all chars >= N are solid)
```
- Check the leading edge only in the direction of movement (two cells for a 16-px-wide
  sprite). Resolve **X then Y separately** and snap to the tile edge on hit.
- A 256-byte `tile_flags` table indexed by char code (solid, ladder, hazard, pickup) keeps
  collision data out of the code. Scrolled maps: index the map by (world position), not the screen.
- Row address tables: `row_lo: .fill 25, <($0400 + i*40)` (assembled).

## Random numbers

- **LFSR** (8-bit Galois, taps `$B8`, period 255, never 0): `lda rnd; lsr; bcc +; eor #$B8; + sta rnd`.
  Cheap and deterministic. A **seed of 0 locks it forever**: `ora #1`.
- **SID noise** ($D41B): voice 3 oscillator with noise waveform, max frequency, gate off
  (`$D40E/$D40F = $FF`, `$D412 = $80`), read `$D41B` for a free random byte. Not
  reproducible: use for the seed or for effects, LFSR for gameplay that must replay.
  Voice 3 then cannot be used for music (or use another voice's `$D41B` from a tune that
  leaves it silent).
- Seed from timing: mix the frame counter at the moment the player presses fire on the title
  (skeleton) so each game differs. For attract-mode demos keep a fixed seed.
- Range reduction without divide: `and #$1F` for 0-31, or `cmp #N; bcc ok; sbc #N` once for
  a range a bit under 256 (skeleton: x in 28-227).

## Score (BCD)

Decimal mode makes the 6502 add BCD: `sed; clc; adc score_lo; sta score_lo; lda score_hi;
adc #0; sta score_hi; cld`. Rules:
- Only `adc`/`sbc` honour `D`; `cmp` and `inc` do not. Always `cld` straight after.
- With IRQs enabled, an IRQ handler that does arithmetic runs in decimal mode on NMOS 6502
  unless it starts with `cld`. In an IRQ-driven game put `cld` first in every handler, or
  `sei` around the `sed`.
- Display: `pha; lsr ×4; ora #$30; sta screen; pla; and #$0F; ora #$30; sta screen+1`
  (screen codes `$30`-`$39` are digits). Redraw on change only when that costs matter.
- 4 digits = 2 bytes, 6 digits = 3 bytes. High score: compare high byte first, then low.
- Lives, level, ammo: plain binary, convert to digits only to display.
