# Screen paging, page flipping, charset animation

Register facts: the `c64-hardware` skill (`references/vic-ii.md`). This file is the
technique layer. Tested = built and run in VICE (see `templates/scroll_and_flip.asm`).

## What a "page" is

The VIC reads three things, each with its own pointer, all inside the 16 KB VIC bank:

| Thing | Chosen by | Granularity |
|---|---|---|
| screen matrix (1000 B, + sprite pointers at `+$3F8`) | `$D018` bits 7-4 | `$0400` |
| character set (2 KB) / bitmap (8 KB) | `$D018` bits 3-1 / bit 3 | `$0800` / `$2000` |
| the 16 KB bank | `$DD00` bits 1-0 (inverted) | `$4000` |
| colour RAM | nothing: hard-wired at `$D800` | not pageable |

`$D018 = (screen_offset/$400)<<4 | (chars_offset/$800)<<1` with offsets taken inside the
bank. KickAssembler: `.const D018 = ((SCR & $3fff)/$400)<<4 | ((CHR & $3fff)/$800)<<1`.

## Flipping screens (tested)

- **Same bank, `$D018` flip**: one `sta $D018`. Cheapest; use for double-buffered
  scrolling and for animation frames. Remember **sprite pointers are part of the
  screen**: each page needs its own 8 bytes at `screen+$3F8` (write the same values to
  both pages every frame, or keep sprite pointers in the page you flip to).
- **Different bank, `$DD00` flip**: read `$DD00`, `and #$fc`, `ora #bank_bits`, store.
  Never write the whole register: bits 2-7 are the serial bus / RS-232 lines. Use this
  when screen+charset+sprites for each page do not fit one bank (bitmap games, big
  sprite sets). The bank must have its own copy of the charset and sprite data (or a
  shared region: keep common data in `$C000-$CFFF`-style areas visible in both).
  A `$DD00` change takes effect on the VIC's next fetch (immediately), so it is exactly as
  visible mid-frame as a `$D018` change.
- **When**: write `$D018`/`$D016`/`$DD00` after the last display line (the template waits
  for raster line 250, which exists on NTSC and PAL, then flips), so the whole next frame
  is consistent. Mid-frame flips are a feature only when split on purpose (status bar).
  Do not wait on raster lines above `$106` (NTSC has none).
- **Order of work per frame** (as in the template): `wait_frame` -> flip + soft-scroll
  registers -> build the *back* page -> game logic. The back page is never on screen.

## Building the back page cheaply

- Full-screen copy costs ~9 cycles/byte (`lda abs,x`/`sta abs,x` unrolled over four
  pages): ~9000 cycles, over half an NTSC frame. Split it (`scrolling.md`) or generate
  only what changed.
- Only the rows or cells that changed need rewriting if both pages are kept in sync:
  write dirty cells to *both* pages (a "dirty list"), flip, repeat.
- A screen is 1000 bytes in a 1024-byte block: bytes 1000-1015 are free scratch, bytes
  1016-1023 (`+$3F8`) are the sprite pointers.

## Colour RAM cannot be paged

`$D800-$DBFF` is one 1000-nibble array. Workarounds, cheapest first:

1. **Colour per row or per region, set once** (the template). No colour traffic at all.
2. **Colour determined by the character**: order the charset so char ranges share a
   colour class, and make background/foreground differ only by shapes; or use a
   multicolour charset where only chars with colour-RAM bit 3 set are multicolour, so most
   cells keep one colour value (`$08-$0F` = multicolour, `$00-$07` = hires).
3. **Rewrite colour RAM only for cells that change**, in the same frame as the flip.
4. **Full colour copy in one frame behind the beam**: ~9 cycles/byte unrolled, starting
   right after line 250 and going top to bottom, stays ahead of the beam (row *r* is drawn
   at line 51+8*r* of the next frame; a row copy takes ~360 cycles, ~6 lines). Computed,
   not run: measure before relying on it, and remember sprites and badlines steal cycles.
5. Pick a mode whose colour is not in colour RAM: hires bitmap and ECM take colours from
   screen RAM (pageable), standard text does not.

## Charset animation (character animation)

Animate by changing what a char *looks like*, not the screen: one 8-byte write animates
every cell that uses the char (water, lava, conveyor belts, blinking lights).

- **Rewrite glyph bytes** in the charset in RAM: 8 bytes per char per frame. Rotate the
  bytes (`$aa,$55`) for a sideways crawl, ROL/ROR the byte for belts, cycle rows for
  waterfalls.
- **Frame table**: keep N pre-made glyph frames and `copy 8 bytes` each tick (cheap, no
  logic), or keep N whole 2 KB charsets and flip `$D018` bits 3-1 (8 charsets per bank, minus
  the `$1000-$1FFF` ROM shadow in banks 0/2). Flipping charsets animates *everything*
  that uses them in one store.
- **Charset + screen double buffering together**: `$D018` flips both pointers in the same
  write, so "screen A with charset 0 / screen B with charset 1" is one store.
- The character ROM shadow is a trap: in banks 0 and 2 slots `$1000-$1FFF` / `$9000-$9FFF`
  always show ROM glyphs, whatever RAM is there. To animate a copy of the ROM font, copy
  it elsewhere first (`banking-and-layout.md`).

## Multi-bank layouts

| Bank | VIC sees | Typical use | Watch out |
|---|---|---|---|
| 0 `$0000-$3FFF` | zero page, stack, BASIC area | quick demos | ROM glyphs at `$1000`; `$0400` screen default; small |
| 1 `$4000-$7FFF` | plain RAM | **games**: screens + charsets + sprites, code below `$4000` or above `$8000` | nothing hidden |
| 2 `$8000-$BFFF` | RAM + ROM glyphs `$9000` + BASIC ROM area | big bitmaps (`$A000` bitmap) | `$A000` is RAM to the VIC even with BASIC ROM in; ROM glyphs at `$9000` |
| 3 `$C000-$FFFF` | RAM under KERNAL, I/O at `$D000` | **free of ROM shadows**; many demos | Registers at `$D000` live in the middle of the bank: the VIC reads RAM there, the CPU sees I/O unless banked out; `$DD00` sits inside it |

Rules of thumb: bank 1 or bank 3 for anything that needs a full 16 KB of graphics; keep
the code outside the VIC bank so you can use its whole 16 KB; use banks 0/2 only if you
want the ROM font. Switching banks between screens (e.g. title screen in bank 3,
gameplay in bank 1) is one `$DD00` write plus a `$D018` write: do both in the same vblank.
Per-raster-line bank switching (four picture copies for raster bars) is an advanced
trick, shown in the author's Galactic Rasterbar demo (`demos/Galactic Rasterbar/` in the
C64-Projects repo): it needs cycle-exact writes to `$DD00`, see the `c64-vice-debugging`
and `c64-fli-graphics` skills.

## Checklist

- Flip registers written outside the display window (or deliberately split).
- Both pages carry sprite pointers.
- Colour RAM strategy chosen (fixed per row / per char class / rewritten / copied behind
  the beam).
- No graphics in the `$1000`/`$9000` ROM shadow.
- `$DD00` writes preserve bits 2-7; `$DD02` bits 0-1 are outputs.
