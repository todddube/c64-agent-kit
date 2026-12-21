# Sprite DMA and cycle stealing

Source for the facts: Christian Bauer, "The MOS 6567/6569 video controller (VIC-II) and
its application in the Commodore 64" (public text, e.g. cebix.net/VIC-Article.txt);
Pepto's VIC-II notes on c64-wiki / codebase64.org. Items marked **unverified** have not
been measured with this kit.

## Machines
| | NTSC 6567R8 | PAL 6569 |
|---|---|---|
| cycles x lines | 65 x 263 | 63 x 312 |
| per frame | 17095 | 19656 |

## What a sprite costs
- DMA turns **on** when, in cycles 55/56 of a line, an enabled sprite's Y equals the low 8
  raster bits (and DMA is off). It displays from the *next* line, 21 lines (42 expanded).
- DMA turns **off** in cycle 16 when the sprite's MCBASE reaches 63 (after its last line).
- While on, the VIC takes **2 cycles per sprite per line** (three data bytes; the pointer
  fetch also uses the sprite's slot). BA drops 3 cycles earlier, so the CPU can still
  write for 3 cycles and then stalls.
- Budget (CPU cycles left per line, no badline): `65 - 2*n` NTSC, `63 - 2*n` PAL
  for n sprites on that line. Eight sprites: ~49 NTSC. A sprite whose DMA is off costs
  nothing (its pointer fetch takes a cycle the CPU never had).
- **Badline** (line 48..247 where `raster & 7 == $D011 & 7`, DEN on): 40-43 cycles
  stolen for the video matrix. Badline + 8 sprites leaves very few cycles; some sprites'
  DMA slots fall in the same cycles as the badline fetch, so costs do not simply add up:
  the exact overlap for each sprite number is in Bauer's cycle table (**unverified** here).
  Rule: do not put time-critical code on a badline with many sprites active.
- Per frame: `sum over active sprite lines of 2` = 42 cycles per sprite shown full-height,
  so 16 multiplexed sprites cost ~670 cycles/frame in DMA alone.

## Display geometry
- Y register = first display line - 1 (compare at end of line). Last line = Y+21.
- Y wraps at 255+; low bits matter, so PAL lines 256+ repeat 0-55 (ghost twins when the
  bottom border is open).
- NTSC lines run to `$106`; any multiplexer should finish its chain well before
  line 255 and never wait on a raster value above `$106` (nothing here does).

## Collisions (`$D01E` sprite-sprite, `$D01F` sprite-data)
- Set by overlap of non-transparent pixels; both clear on read and can't be written.
- The `$D019` IRQ bits (1 = sprite-data, 2 = sprite-sprite) are raised only when the
  register was still zero (first collision) - **unverified**; polling once per frame is safer.
- In multicolour modes the pair `01` counts as background for sprite-data collisions
  and priority.
- Multiplexed sprites share the 8 hardware bits: a bit says which *slot* collided, and
  that slot holds a different logical sprite on each band, so the registers are nearly
  useless with a multiplexer. Do collisions in software on the sorted list.

## $D017 crunch
Clearing a Y-expand bit in cycle 15 of a line, while the sprite's expand flip-flop is
reset, loads MCBASE with `(%101010 & (MCBASE & MC)) | (%010101 & (MCBASE | MC))` in
cycle 16: the sprite skips or repeats rows. Don't write `$D017` near cycle 15 of lines in
which the sprite is displayed. A deliberate use: the "sprite stretching" effect.

## Measuring in this kit
`c64.py peek --mem` after an instrumented build (counters in zero page, as in
`templates/sprite_mux.asm`); for exact cycles use the stopwatch and `break` with
`RL`/`CY` conditions in the `c64-vice-debugging` skill.
