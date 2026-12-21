---
name: c64-fli-graphics
description: "FLI, AFLI and IFLI graphics on the Commodore 64: forcing a bad line on every raster line so each pixel row gets its own colour data (multicolor FLI, hires AFLI, interlaced IFLI), plus the related VIC-II tricks FLD, bad-line manipulation and DMA delay, stable raster (double IRQ, cycle-exact $D011/$D018 writes), the FLI bug (first 3 columns), VIC bank and 8-screen memory layout, NTSC 6567R8 (65 cycles, 263 lines) first and PAL 6569 (63 cycles) second, and how to author or convert FLI pictures. Includes a KickAssembler FLI template that builds and runs on both standards. Use for: FLI, AFLI, IFLI, FLD, flexible line distance, bad line, badline, DMA delay, stable raster, cycle-exact raster code, $D011 trick, more colours per 8x8 cell, interlace, converting Koala or Art Studio art to FLI."
---

# C64 FLI, FLD and bad-line tricks

Register addresses, the VIC bank rules and the base cycle numbers live in the `c64-hardware`
skill (its vic-ii.md reference); read it, do not recall it. Building, screenshots and the VICE
monitor go through the `c64-toolchain` and `c64-vice-debugging` skills.

## Start from the template

`templates/fli_template.asm` is a complete multicolor FLI program (generated test pattern,
no art needed). It runs a double IRQ for a stable raster, then 196 unrolled one-line blocks.

```sh
cp <this skill>/templates/fli_template.asm myfli.asm
python3 <c64-toolchain skill>/scripts/c64.py build myfli.asm
python3 <c64-toolchain skill>/scripts/c64.py shot bin/myfli.prg --seconds 3 --out /tmp/fli.png
```
Tested: builds, and shows per-line colour bands with a 3-column bug on the left, on NTSC and on
PAL (`--pal`). RUN/STOP exit code is copied from the `c64-demo-framework` skill and is
**unverified** in this template.

## How FLI works (one paragraph)

Normally the VIC reads the 40 screen-matrix bytes (colours) only on a bad line, every 8th line.
FLI makes *every* line a bad line, and points `$D018` at a different one of 8 screen matrices
each line, so every pixel row has its own colour pairs (8 colour sets per cell instead of 1).
The trick is in *when* the bad line is forced: write `$D011` so that YSCROLL equals the current
line's low 3 bits **after cycle 13**. If the condition were true at cycle 14, the VIC would reset
its row counter RC to 0 and show pixel row 0 again; true a little later, RC keeps counting and the
bitmap advances normally. The price is that the first c-accesses are missed: the **FLI bug**.
Details, per-cycle tables and measured values: `references/fli-timing.md`.

## Rules that decide whether it works

1. **Every line costs the whole line.** From the forced bad line the VIC owns the bus from
   cycle 15 to 54; the CPU gets cycles 55..65 and 1..14 only (NTSC 25 per line, PAL 23). No music
   or game logic inside the FLI area: do it in the 63 lines (NTSC) outside it, or in lines
   where you stop forcing bad lines.
2. **The first line must be cycle exact** (double IRQ). After that the DMA stall re-aligns
   the CPU to cycle 55 each line, so the unrolled code is self-synchronising. That also means a
   wrong start cycle breaks the whole picture, so measure it (below).
3. **Write cycle matters.** `$D011` store completing at cycle 14: 3-column bug, correct picture.
   Cycle 15: 4 columns. Cycle 16: 5 columns. Cycle 13: garbage (measured, x64sc, both standards).
4. **NTSC first.** 65 cycles/line, 263 lines, display lines 51-250, bad lines 48-247 so FLI covers
   lines 51-247 (the last 3 lines of a hires image repeat the previous line's colours). PAL: 63
   cycles, same lines. The 6567R56A (64 cycles, 262 lines) is **unverified** here: the template
   detects it as NTSC and would need its own timing constants.
5. **VIC bank 1 in the template** (`$4000`): 8 screens `$4000-$5FFF`, bitmap `$6000-$7F3F`,
   `$D018 = (n<<4) | $08`. Colour RAM `$D800` is shared by all 8 lines of a cell and cannot be
   changed per line (in MC mode that is the `%11` colour).
6. Never wait on a raster line above `$106`; the template's last IRQ line is 50.

## Measuring that it is stable

```sh
python3 <c64-toolchain skill>/scripts/c64.py mon prg --seconds 3 --labels prg.vs \
  -c "break exec .kernel_ntsc" -c x -c x -c x     # build with --vicesymbols
```
Each stop prints `line/$hex, cycle`. Identical values on every frame = no jitter (the template
reads `51/$033, 55/$37` on NTSC and PAL). Jitter of ±1 means the sync read in the second IRQ is not
at the line boundary: change the `syncPad` constant in steps of 1 cycle (`Delay()` accepts odd values);
then move the `tail` constant so the first block starts at line 51, cycle 55.

## Where to go next

| Need | Read |
|---|---|
| Cycle tables NTSC/PAL, double-IRQ explained, measured constants | `references/fli-timing.md` |
| The FLI bug and how to hide it, AFLI/IFLI, FLD, DMA delay, sprites in FLI, 6567R8 vs R56A vs 6569 | `references/fli-bug-and-modes.md` |
| Pictures: converters, file formats, importing into KickAssembler | `references/fli-assets.md` |
| Sprite multiplexing alongside FLI, SID music timing, scrolling/banking | the `c64-sprites`, `c64-sid-music`, `c64-scrolling-and-banking` skills |
