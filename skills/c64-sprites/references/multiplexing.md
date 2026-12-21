# Sprite multiplexing

Reuse the 8 hardware sprites down the screen: a sprite slot that has finished its 21 lines
gets a new Y/X/pointer/colour from a raster IRQ before the next sprite starts.
`templates/sprite_mux.asm` implements this; the numbers below are from it.

## Algorithm
1. **Move** N logical sprites (the template: 16, sine paths).
2. **Sort by Y** ascending. Use insertion sort on *last frame's order*: sprites move a few
   pixels a frame, so the list is nearly sorted and the cost is ~N compares plus a few
   shifts. Keep an index array (`ord[]`), not the data itself.
3. **Build a back list** in sorted order: Y, X low, pointer, colour, X-MSB and/mask. Entry
   `k >= 8` reuses slot `k & 7` (entry `k-8`'s slot).
4. **Spacing clamp**: `Y[k] = max(Y[k], Y[k-8] + 24)`; past a limit (line 239) drop it for
   the frame. 21 lines drawn + the line the IRQ runs on + margin: the template's 24 is
   `SPACING`. Keeping the clamp monotone means the list stays sorted.
5. **Double buffer**: IRQs read `front`, the main loop writes `back = front ^ 16`; the top
   IRQ swaps when `ready` is set, and tells the main loop with `swapped`. A slow main loop
   means a repeated frame ("late"), never a torn one. The cost is one frame of latency.
6. **IRQ chain**: top IRQ (line 16) loads entries 0-7 and arms entry 8 at `Y[8]-3`. Each
   reload IRQ writes slot `k&7`, then arms `Y[k+1]-3`; after the last entry it re-arms
   line 16. Lead of 3 lines absorbs badline/DMA latency (measured: <= 1 line late).
7. If the next line has already passed (`raster + 1 >= next`), handle it in the same IRQ.
   **Acknowledge `$D019` after writing the new compare line**, not at IRQ entry: a match
   latched for the old line while you worked would otherwise fire a spurious second IRQ
   (it did: the top IRQ ran mid-frame and swapped lists early until this was fixed).

## Rules
- Reload only a slot whose sprite has finished: IRQ line >= Y_old + 21. Writing earlier
  cuts or shifts the old sprite.
- Write order inside a reload does not matter once the slot is idle; X MSB via a shadow
  byte of `$D010`.
- Y >= 56 for PAL ghost safety; keep all IRQ lines < 256 so bit 8 of the compare line
  (`$D011` bit 7) is never touched, and never wait for a line above `$106`.
- KERNAL in: use `$0314` and finish with `jmp $ea81`; mask CIA 1 timer IRQs with
  `lda #$7f / sta $dc0d` (**load the value again after reading `$dd0d`**; forgetting it
  left the KERNAL timer IRQ calling the raster handler twice a frame).
- Priority follows hardware slot number, so sorted order gives top-of-screen sprites the
  front-most slots. To keep a chosen sprite in front, give it a lower slot, i.e. sort key.
- Bunching: 9+ sprites within 24 lines of each other cannot all show; the clamp pushes
  some down. Games usually limit sprites per band or flicker (rotate which one is dropped).

## Budget (NTSC unless noted)
Measured in the template, 16 sprites: top IRQ ~270 cycles, each reload ~100 cycles plus
KERNAL entry/exit (~60); update+sort+build roughly 5500 cycles including IRQ and DMA
time: the list is typically complete by raster line ~100 of a frame that starts at line
16 (counter `$07`; start-up passes and rare maxima up to ~line 190 were seen, never past
the frame). **Late frames: 0 in 108 s on NTSC** (`$06`). PAL was checked for 20 s, also 0.
Spritemove's 16-ball version with physics: ~1.2% late frames; collisions cost ~1500
cycles each, so cap resolutions per frame.
Not tested: more than 16 sprites; sprites with `$D017`/`$D01D` expansion; multicolour
sprites in the mux; real hardware.

## Variants (unverified here)
- Per-line sprite doubling by changing pointers while displaying (a pointer change takes
  effect on the next line fetched).
- Sort with a bucket-by-Y table (one list per band) when N is large; radix by Y/8.
- Move work out of the IRQ: write lists generated in the main loop, as spritemove does.
