# FLI timing: NTSC and PAL

Sources: Christian Bauer, *The MOS 6567/6569 video controller and its application in the
Commodore 64* (the "VIC article", https://www.cebix.net/VIC-Article.txt) for the bad-line and
bus rules; base numbers cross-checked with `c64-hardware/references/vic-ii.md`. "Measured" =
run in VICE x64sc (`c64.py mon` / `shot`) with `fli_template.asm`. Cycle numbers are VIC cycles
within a raster line (1-based; VICE's `CYC` column uses the same numbering in these tests).

## The numbers

| | NTSC 6567R8 | PAL 6569 |
|---|---|---|
| Cycles per line | 65 | 63 |
| Lines per frame | 263 | 312 |
| Display window (RSEL=1) | lines 51-250 | lines 51-250 |
| Bad lines possible | lines 48-247 (DEN set during line 48) | same |
| Bad-line DMA (c-accesses) | cycles 15-54 (40), BA low from cycle 12 on a normal bad line | same |
| CPU cycles free per FLI line | 25 (55-65, 1-14) | 23 (55-63, 1-14) |

(6567R56A: 64 cycles/line, 262 lines: **unverified**, not tested here.)

## Per-line sequence for line L inside an FLI area (all measured/derived from the article)

| Cycle | Event |
|---|---|
| 1-13 | CPU free. `$D011` YSCROLL still != L&7, so **no bad line** yet |
| 14 | VIC phase 1: VC reloaded from VCBASE. RC reset to 0 **only if** a bad-line condition holds now (it does not, by design) |
| 14 (end) | our `sta $D011` completes: YSCROLL == L&7, bad-line condition becomes true |
| 15-17 | the bad line starts too late for the first c-accesses: no valid video-matrix data for the first 3 columns = FLI bug (cause per the VIC article, wording ours) |
| 15/18-54 | c-accesses (video matrix, using the `$D018` screen nibble written during line L-1) |
| 16-55 | g-accesses (bitmap), one per column |
| 55 | CPU resumes: unrolled code writes `$D018` for the next line (about cycle 60) and prepares the next `$D011` value |
| 58 | RC incremented / VCBASE=VC handling; the forced bad line keeps the VIC in display state |
| 65 (NTSC) / 63 (PAL) | line ends; next `sta $D011` must complete at its cycle 14 |

Measured effect of the store's completion cycle (NTSC, x64sc, template with `WRITE_CYCLE`): 13 =
garbage picture (RC reset to 0), **14 = correct, 3 bug columns**, 15 = 4 columns, 16 = 5 columns.
PAL checked at 14 only (correct, 3 columns).

The stall (CPU frozen from cycle 16, first read after the write) makes each block self-aligning:
every block starts at cycle 55 of its line whatever the previous block's length, as long as
it fits into the 25 (NTSC) / 23 (PAL) free cycles and ends with the `$D011` store at the right cycle.

## Block used by the template (NTSC; PAL has 2 fewer padding cycles)

```
lda #screen_nibble|$08   2    cycles 55-56
sta $d018                4    57-60   (writes next line's screen)
lda #$38|((L+1)&7)       2    61-62
Delay(cpl+WRITE_CYCLE-66)     63-... (14 on NTSC for WRITE_CYCLE=15; 13 for 14; PAL: -2)
sta $d011                4    ends at cycle 14 of line L+1
```
The macro `Delay(n)` in the template emits `nop`s plus one `bit $ea` when n is odd.

## Stable raster (double IRQ)

A raster IRQ starts 7 cycles after the line begins plus 0-7 cycles of jitter (the instruction
that was running). Cure, in the template:

1. `irq1` on line 49: re-arms the raster compare for line 50, acks `$D019`, `tsx`, `cli`, then
   runs a sled of 2-cycle `nop`s. The second IRQ now interrupts a `nop`, so jitter is 0 or 1.
2. `irq2` on line 50: `txs` (drops irq1's frame; the final `rti` returns to the main loop),
   delay loop to the end of the line, then `lda #50 / cmp $d012 / beq +`. If `$D012` still reads
   50 the CPU was early and the taken branch costs one extra cycle. After it, timing is exact.
3. Pad to cycle 55 of line 51, `jsr` the kernel.

Registers are saved in zero page by `irq1` and restored by `irq2` (`rti` from irq2 uses irq1's frame).
No sprites are enabled: every enabled sprite adds DMA cycles to the lines it covers and changes all of these
constants (**unverified** how; recalibrate with the measurement below).

### Measured constants (x64sc, KERNAL out, no sprites)

| | sync loop (`ldx #`) | sync pad (cycles) | tail pad | kernel entry |
|---|---|---|---|---|
| NTSC | 8 | 4 | 5 | line 51, cycle 55, identical on 4 consecutive frames |
| PAL | 8 | 5 | 3 | line 51, cycle 55, identical on 4 consecutive frames |

How they were found: build with `--vicesymbols`, `c64.py mon ... -c "break exec .kernel_ntsc" -c x -c x -c x`
and read `line, cycle`. Jitter (values alternating by 1): vary the sync pad by single cycles
until it disappears. Then change the tail by the difference between the printed cycle and 55
(mod line length). A pad of 2 cycles per step missed the stable point on PAL (it needs an odd
count), which is why `Delay()` handles odd values.

If you add code before the kernel in the IRQ, or change `irq1`, re-measure. These constants are for
this exact code.
