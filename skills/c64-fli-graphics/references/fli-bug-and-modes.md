# FLI bug, AFLI/IFLI, FLD, DMA delay

Marked **unverified** = not run in this repository; written from the VIC-II article and
general knowledge. Only the FLI template (multicolor FLI, NTSC+PAL) was actually run.

## The FLI bug (first 3 columns): tested

With the `$D011` store completing at cycle 14 the first 3 columns (24 pixels) of every FLI line
show wrong colours (x64sc: a grey/yellow block; tested). The VIC starts the bad line late, so the
first c-accesses do not read the video matrix; per the VIC article the data comes from whatever
the CPU bus last carried (cause: reasoning from the article, the exact value is **unverified**).
With the store at cycle 15 / 16 the bug is 4 / 5 columns wide (tested). Ways to hide it:

- **Sprites** over the 24 pixels: they must be enabled on every FLI line, so their DMA eats into
  the free cycles and all pad constants must be re-measured (**unverified**).
- **Border / XSCROLL**: CSEL=0 (38 columns) hides only 8 px of the 24 (**unverified** combination).
- **Art**: keep the first 3 columns dark or neutral. Cheapest, and what most FLI pictures do. The template
  leaves the bug visible on purpose.

## AFLI (hires FLI)

Same kernel, `$D016` = `$08` (MCM clear): hires bitmap, 8 screens give 2 colours per *pixel row* of
each 8-px cell (colour RAM unused). 320x192ish at 2 colours per 8x1. Change `$D016` init and the
bitmap data only. **Unverified** here (not run).

## IFLI (interlaced FLI)

Two FLI frames, alternating each video frame; the eye blends them to give more colours. Needs two bitmaps
and two sets of 8 screens: more than 16 KB, so two VIC banks switched through `$DD00` each frame (or
both inside one bank only if nothing else lives there). The `$D016` XSCROLL can differ by one pixel
between frames for horizontal blending. 59.83 Hz on NTSC, 50.12 Hz on PAL, so flicker is
more visible on PAL. **Unverified** here.

## FLD (flexible line distance)

Write `$D011` each line (before cycle 14) so YSCROLL never matches the current line: the bad line is
postponed, and the character row (and everything below it) moves down one line per write. Cheap: no DMA
in the delayed lines, so the CPU has all cycles. Needs a stable-ish raster but not
cycle exactness (the store must be before cycle 14 / ideally about cycle 12). **Unverified** here.
(The same `$D011` bad-line condition the FLI template relies on; see `fli-timing.md`.)

## DMA delay

Setting YSCROLL after the bad line has begun (cycles 15-54) in the cycles the VIC already stole shifts the bad line
by a few cycles / lines: an irregular first-line start used for scrolling effects and the "bad
line" split. **Unverified** here; the article's section on `$D011` mid-line changes is the primary source.

## Sprites in FLI

Every enabled sprite steals 2 cycles per line (more at the first line of a sprite) after the bad line's DMA.
The kernel's free cycles 55-65 and 1-14 are exactly where sprite fetches also happen, so
a sprite-bearing FLI area is a recalibration of all pad constants. **Unverified** here. Place code
that moves sprites in the 63 lines (NTSC) outside the FLI area.

## VIC-II variants

| | 6567R8 (NTSC) | 6567R56A (early NTSC) | 6569 (PAL) |
|---|---|---|---|
| Cycles/line, lines | 65, 263 | 64, 262 | 63, 312 |
| FLI timing constants | measured in this skill | **unverified** | measured in this skill |

The article gives all three line lengths. For the R56A, re-run the measurement in `fli-timing.md`.
Real-hardware behaviour vs VICE (x64sc is cycle exact, x64 is not): the template's measurements are
x64sc only; run on real hardware and compare the 3-column bug width before trusting the constants.
