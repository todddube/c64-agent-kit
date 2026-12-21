# Scrolling

Registers: `c64-hardware` skill, `references/vic-ii.md` (`$D011`, `$D016`, `$D018`).
Working code: `templates/scroll_and_flip.asm` (tested on NTSC and PAL: scrolls, flips,
map wraps seamlessly). Everything marked *computed* or *unverified* has not been run.

## The registers

| Register | Bits | Meaning |
|---|---|---|
| `$D016` | 2-0 `XSCROLL` | picture shifts **right** by 0-7 pixels as the value rises |
| `$D016` | 3 `CSEL` | 1 = 40 columns, **0 = 38 columns** (hides the first and last 8 px) |
| `$D011` | 2-0 `YSCROLL` | picture shifts **down** by 0-7 pixels (default 3) |
| `$D011` | 3 `RSEL` | 1 = 25 rows, **0 = 24 rows** (hides 4 px at top and bottom lines) |

The border hides the newly exposed column: always scroll in 38-column mode (and 24 rows
when scrolling vertically), otherwise the new column pops in visibly. Write
`$D016 = $c0 | xs` (38 col) so the other bits (MCM bit 4) keep their value if the mode is
multicolour: use `lda $d016 / and #$f8 / ora xs` when MCM may be set.

## Soft scroll + hard scroll

Scrolling **left**: XSCROLL counts 7 -> 0 (one pixel per frame, 60 px/s on NTSC). When
it wraps, shift the screen **left by one char** (hard scroll), put the new column on the
right, and set XSCROLL back to 7. Net: -8 px (hard) +7 (soft reset) = -1 px. Scrolling
right is the mirror (0 -> 7, shift right, new column on the left).

Vertical scroll is the same with YSCROLL and 40-byte row moves. YSCROLL also moves the
badline raster position (`raster & 7 == YSCROLL`): changing it *mid-frame* can create or
cancel a badline: that is the basis of FLI and "DMA delay": see the `c64-fli-graphics`
skill. Change it only in the vertical blank.

### Cost of the hard scroll, and how to split it

A naive hard scroll copies 1000 bytes: ~9 cycles/byte unrolled = ~9000 cycles, over half
of an NTSC frame (17095) and impossible next to music and sprites. Options:

1. **Double buffer + split over the 8 soft-scroll frames** (the template). Back screen =
   front shifted by one char + new column, built 3-4 rows per frame (about 3000 cycles in
   the worst frame), flipped with one `$D018` write at the wrap. Needs 1 KB more RAM;
   no tearing possible. Best default.
2. **Single buffer, copy behind the beam.** Shift rows the beam has already drawn. Row
   *r* ends at line 51+8*r*+7, so shifting rows top-to-bottom starting a few lines
   after the beam keeps ahead only if the copy is faster than the beam: easy for left
   shifts when started after line 250 (*computed*, see `screen-paging.md`).
3. **Unrolled copy in the bottom border and vblank only**: ~4000 usable cycles on NTSC
   (no badlines outside lines 48-247), enough for ~450 bytes: not a full screen.
4. **Self-modified ring screen**: instead of moving bytes, keep a wrap-around screen map
   and change the `$D018`/start offset: the VIC cannot start a row mid-screen, so this
   does not work on the C64 (only the 40-byte stride and double buffering do).
5. **Reduce what is shifted**: a game screen is often only 16-20 rows of scrolling map
   plus a static status bar; shift only those rows.

Vertical hard scroll: row moves are contiguous (`dst = src + 40`), so one block copy.
Going up: copy rows ascending; down: descending (overlapping copies).

### New column / row from a tile map

Map data is stored as **metatiles** (2x2 chars, or 4x4 for big maps; one byte each) and
expanded when a new column or row enters:

```
char = tilechars[ tile*4 + (row&1)*2 + (col&1) ]      // 2x2 tiles (template: fetch)
```
- A column of 25 chars needs 13 map lookups; produce one column per hard scroll. A row
  needs 20 lookups. Always generate the *new* edge only, never the whole screen.
- Maps wider than 256 tiles: index through row pointers (`map_row_lo/hi`, a 13-entry
  table in the template) or in *chunks*: map of chunk numbers -> chunk of 4x4 tiles ->
  tiles. 3 levels keep a 2-3 KB level in a few hundred bytes of data.
- **Attributes**: a table `tile -> colour` (one byte) is what colour RAM needs; see below.

### 8-way scrolling

X and Y soft counters are independent; each wraps on its own. The hard scroll is one of
(left, right, up, down, or a diagonal = both in one frame). With double buffering:
build the back screen shifted by (dx, dy) in 8 steps. The hard part is two axes
wrapping at different times: plan the next hard scroll when a wrap happens, choose its
direction from the current movement, and limit speed to <= 1 px/frame per axis so the
build (8 frames) always finishes before the next wrap. If the direction reverses while a
back screen is half built, rebuild it (cheap: 8 frames of work) or reverse only on a
wrap boundary. *Unverified*: 8-way is not in the template; derive it from the
horizontal case.

## Colour RAM while scrolling

Colour RAM cannot be double-buffered (`screen-paging.md`). Scrolling options:
- **Constant per row** (template) or per char class: nothing moves.
- **Shift colour RAM together with the flip**: copy it in the same frame, starting just
  after line 250 and going top to bottom (stays ahead of the beam, *computed*), 9 cycles
  per byte unrolled; or split in halves across two frames if the colour change tolerates
  a one-frame stagger on the edge rows.
- **Colour from the char**, not from cells: sort tiles so one metatile = one colour
  (4 chars share a colour); then only the new column's colour is written (40 bytes), but
  the whole of colour RAM still shifts, so this reduces generation cost, not copy cost.
- **Bitmap/ECM**: colours in screen RAM; they page with the screen.

## Parallax by raster split

Split the screen into bands (sky, hills, ground) with a raster IRQ per band; each IRQ
writes its own XSCROLL (and, for hard scroll, different charsets or screen areas).
Each band keeps its own soft counter (sky 1/4 speed, hills 1/2, ground 1) so each band
needs its own hard scroll too (split rows into bands). Write `$D016` early in the
line before the band's first badline (a write inside the line makes a 1-char tearing
at the split, fixable with a stable raster/double IRQ: the `c64-vice-debugging` and
`c64-fli-graphics` skills). The simplest parallax needing no per-band hard scroll:
a **background in sprites** or **a charset-animated layer** (rotating glyph bytes gives
sub-char motion of one layer for free). IRQ chain code: the author's `scroller/`
project (DYCP over chained raster IRQs, KERNAL banked out) in the C64-Projects repo.

## Scrolling with sprites

- Sprites live in screen coordinates and do not scroll: X = 24..343 is the 40-column
  window (`c64-hardware`); to follow the world, subtract the camera from the world X:
  `screen_x = world_x - camera_x` (16 bit, `$D010` carries bit 8), and hide (disable or
  park off-screen) when out of range.
- In 38-column mode the border covers 7 px more at each side of the sprite window, so
  sprites near the edges are partly hidden (sprites are drawn under the border).
- If the hard scroll flips at the wrap, update sprite positions in the **same frame** as
  the XSCROLL write, so objects do not jump 1 px against the background.
- Sprite pointers sit in the screen block: with double buffering, set them on the page you
  are about to show (`screen-paging.md`).
- Sprite multiplexing with scroll: see the `c64-sprites` skill.

## Pitfalls
- Hard scroll off by one pixel (jump): soft counter and flip not in the same vblank.
- Scrolling in 40-column mode: the new column flashes in.
- `$D016` written as a constant `$c0|xs`: clobbers MCM (bit 4) in multicolour mode.
- A copy that overruns the 1000-byte screen into the sprite pointers (`$03F8`).
- Reading the map past its width: wrap the world column with `and #(WIDTH-1)` (power of
  two) or compare, not by hoping.
