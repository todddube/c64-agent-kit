# Memory banking and game memory layout

Table values: `c64-hardware` skill (`references/memory-map.md`, `vic-ii.md`): look there
first. Tested = ran it. KickAssembler segment behaviour below was built and checked.

## `$01` (CPU port) and `$DD00` (VIC bank): two independent switches

| | Chooses | Affects |
|---|---|---|
| `$01` bits 2-0 (`$00` = `$2F`) | what the **CPU** sees at `$A000`, `$D000`, `$E000` | CPU only |
| `$DD00` bits 1-0 (inverted) | which 16 KB the **VIC** sees | VIC only |

The VIC never sees ROM except the character ROM image (banks 0 and 2) and never sees I/O:
it reads RAM at `$D000-$DFFF` in bank 3. Colour RAM is separate (VIC reads it directly).

`$01` bits: 0 LORAM, 1 HIRAM, 2 CHAREN. BASIC ROM at `$A000` needs LORAM=1 **and** HIRAM=1;
KERNAL at `$E000` needs HIRAM=1; `$D000` is I/O when CHAREN=1 and (LORAM or HIRAM), char ROM
when CHAREN=0 and (LORAM or HIRAM), RAM when both are 0.

| `$01` low 3 bits | `$A000` | `$D000` | `$E000` | Use |
|---|---|---|---|---|
| `%111` `$37` | BASIC | I/O | KERNAL | power-on |
| `%110` `$36` | RAM | I/O | KERNAL | demos: 8 KB more RAM, KERNAL still there |
| `%101` `$35` | RAM | I/O | RAM | **game default**: only I/O is visible |
| `%100` `$34` | RAM | RAM | RAM | 64 KB RAM: copy/decompress anywhere |
| `%011` `$33` | BASIC | char ROM | KERNAL | read the font |
| `%010` `$32` | RAM | char ROM | KERNAL | |
| `%001` `$31` | RAM | char ROM | RAM | read the font (no ROMs) |
| `%000` `$30` | RAM | RAM | RAM | same as `%100` |

Preserve bits 3-5 (tape): `lda $01 / and #$f8 / ora #$35 / sta $01`. With `$35` or `$34`
the IRQ/NMI/RESET vectors `$FFFA-$FFFF` are **RAM**: set them or the machine jumps through
garbage. With `$35` also set `$FFFE`, take NMI (`$FFFA`), and `sei` before the switch.
Cartridges (GAME/EXROM lines) add more configurations; not covered here.

## Always RAM, or RAM under ROM

- Writes to `$A000-$BFFF` and `$E000-$FFFF` hit RAM even while ROM is visible: you can
  **load or decompress straight under the ROMs** without banking. Reading back needs
  the bank switch.
- `$C000-$CFFF` (4 KB) is never banked; `$D000-$DFFF` RAM is reachable only with `$34`/`$30`
  (I/O off, `sei` first: no IRQs, no VIC/SID/CIA access meanwhile).
- Copy under I/O: `sei / lda #$34 / sta $01 / <copy loop> / lda #$35 / sta $01 / cli`.
  Keep the loop short, or the music and frame IRQs are late.
- Zero page and stack are the same 512 bytes in every configuration: no banking there.

### Copying the character ROM to RAM (to edit or animate it)

```
    sei
    lda $01
    and #$f8
    ora #$31                    // CHAREN=0: char ROM at $D000 (no other ROMs)
    sta $01
    ldx #0
!:  lda $d000, x                // 8 pages = 2 KB; do the same for the 2nd KB ($d800...)
    sta CHARSET, x
    lda $d100, x
    sta CHARSET + $100, x
    // ... repeat for each page (or loop with a pointer pair)
    inx
    bne !-
    lda $01
    ora #$04                    // CHAREN=1: I/O back
    sta $01
    cli
```
Upper/graphics set = `$D000-$D7FF`, lower/upper+lower set = `$D800-$DFFF`. The copy
target must not be the VIC's `$1000`/`$9000` ROM shadow (`screen-paging.md`).

## Typical game layout (bank 1 graphics, code outside the VIC bank)

One workable plan; the sizes are budgets, adapt them.

| Range | Content | Notes |
|---|---|---|
| `$0002-$00FF` | zero page | game state, pointers; `$FB-$FE` always free |
| `$0100-$01FF` | stack | |
| `$0200-$03FF` | free-ish | KERNAL buffer, vectors: only if the KERNAL stays |
| `$0400-$0FFF` | small tables, SID tune (relocated) | a PSID tune keeps its own load address |
| `$1000-$3FFF` | **code** (12 KB) | outside bank 1: whole of `$4000` stays graphics |
| `$4000-$43FF` | screen A (+ sprite ptrs `$43F8`) | double buffer |
| `$4400-$47FF` | screen B | |
| `$4800-$4FFF` | charset (tiles) | 2 KB |
| `$5000-$5FFF` | sprite shapes (64 blocks of 64 B) | pointers = `(addr-$4000)/64` |
| `$6000-$7FFF` | more sprites / tile maps / animation frames | |
| `$8000-$BFFF` | level data, tables, music data | decompress into here |
| `$C000-$CFFF` | engine variables, always-visible code | never banked |
| `$D000-$DFFF` | I/O (VIC/SID/CIA/colour RAM) | RAM under it for data if wanted |
| `$E000-$FFFF` | RAM (KERNAL out) | vectors at `$FFFA`: set them |

Sprite pointer in bank 1: block `n` at `$4000+n*64`; pointers at `$43F8`/`$47F8`
(screen+`$3F8`, **per page**). Bank 3 version: screens `$C000/$C400`, but the `$D000` hole
means the VIC sees RAM there while the CPU sees I/O: keep graphics out of
`$D000-$DFFF` unless you only write them with I/O off.

## KickAssembler: segments, `.pseudopc`, memory blocks (tested)

```
.segmentdef Code  [start=$0810]
.segmentdef Data  [start=$2000, max=$20ff]        // overflow becomes an error
.segmentdef Level [start=$4000, outBin="level.bin"]   // a separate binary
.segment Code
    BasicUpstart2(go)
.segment Data
    tab: .fill 16, i
.file [name="game.prg", segments="Code,Data"]
```
- A segment with `max=` that overflows: `the memoryblock 'Data' ($2000-$213b) is out of
  segment bounds ($0000-$20ff)` (seen). That is the cheap layout guard: give every region
  a `max`.
- Segments write **nothing** unless a `.file` (or `outBin`/default output) picks them up.
- `.file [name=, segments=]` produces one `.prg`; the gap between blocks is **zero-filled**
  (the template's prg is 8 KB for ~1.5 KB of content: $0810 to $2840). Avoid that for
  release by keeping blocks adjacent, or by building data as separate files
  (`outBin`) that the loader or cruncher places.
- Two blocks overlapping in one segment are reported by KickAssembler (a `* =` that lands
  on the previous block): do not suppress it, it is a layout collision (overlap message
  not reproduced here, only the `max` one). `.memblock "name"` starts a named block (also what `-showmem` lists).
- `.pseudopc $c000 { ... }` assembles for the **run** address while the bytes are stored at
  the current address: for code that is copied to `$C000` or zero page at start-up
  (relocation: copy loop in the stub, label addresses inside the block are run addresses).
- `.import binary "level.bin"` pulls data in; `.import binary "x.bin",2` skips a 2-byte
  load-address header; `-showmem` (one-off flag, never in `KickAss.cfg`) prints the
  segment map: use it once to check, then drop it.
- Labels you want in the debugger: `c64.py build ... --vicesymbols`.

## Relocating code and decompression in place

- **Relocate at start-up**: the BASIC stub loads at `$0801`; a small copier moves the real
  code to its run address (`.pseudopc`) and jumps there. Use when the final address is
  under a ROM or in the VIC bank you want clean.
- **Decompress in place**: crunch the data (Exomizer `mem`/`raw`; see `build-and-release.md`),
  leave the packed bytes at the *end* of the destination range, so the output pointer
  never overtakes the input (the packer prints a safety offset: keep at least that much
  distance; `exomizer sfx` handles it for you). Exomizer's own docs and the
  decruncher source shipped with it (`exodecrunch.s`/`exodecrunch.asm`) cover the
  calling convention; do not copy it: assemble it from the distribution.
- **Load straight under ROM**: decompress to `$E000-$FFFF`/`$A000-$BFFF` freely (writes go
  to RAM), then switch to `$35`/`$34` and use it. Mind `sei`, and that you must set the
  hardware vectors at `$FFFA`.
- **Level data on demand**: keep levels crunched in RAM (or on disk) and decompress the
  next level into the other buffer during play: needs a time budget; split into chunks
  if the decruncher blocks for more than a frame (Exomizer's is not interruptible).
- *Unverified* in this skill: decrunch-in-place with a hand-assembled decruncher (only the
  sfx wrapper was run; `build-and-release.md`).
