---
name: c64-scrolling-and-banking
description: "Commodore 64 advanced paging and release engineering: double-buffered screens and page flipping ($D018/$DD00), colour RAM workarounds, charset animation, multi-bank VIC layouts; hardware fine scrolling ($D016/$D011 XSCROLL/YSCROLL, 38/24-column modes), soft+hard scroll split across frames, tile/metatile maps, 8-way and parallax scrolling, sprites over scrolling; $01 banking, copying under ROM/IO, game memory layouts, KickAssembler segments/.pseudopc, relocation and in-place decompression; and building releases (.prg/.d64 with c1541, BasicUpstart2, Exomizer, loaders, Ultimate II+/EasyFlash, NTSC/PAL, release checklist). Use for 'scroll the screen', 'smooth scrolling', 'double buffer', 'page flip', 'tile map', 'memory layout', 'bank out the KERNAL', 'make a d64', 'crunch with exomizer', 'release build'."
---

# C64 scrolling, paging, banking and release

Read the register facts in the `c64-hardware` skill first (its vic-ii.md,
`memory-map.md`); this skill is the technique layer on top. Build and run through the
`c64-toolchain` skill's `c64.py`. Budgets are NTSC first (17095 cycles/frame, 263 lines),
PAL second (19656, 312); never wait on a raster line above `$106`.

## Start from the template

`templates/scroll_and_flip.asm` builds and runs (tested on NTSC and PAL in VICE): two
screens flipped with one `$D018` write, a 38-column soft scroll (`$D016`) that wraps into a
hard scroll built **into the back screen over the 8 soft frames** (3-4 rows a frame,
worst frame ~3 k cycles), 2x2 metatiles from a generated, seamlessly wrapping map, colour
fixed per row because colour RAM cannot be double-buffered. No IRQ: everything happens
after raster line 250. `SHOW_LOAD = true` paints the border while the copy runs.

```sh
python3 <c64-toolchain>/scripts/c64.py build templates/scroll_and_flip.asm
python3 <c64-toolchain>/scripts/c64.py peek bin/scroll_and_flip.prg --seconds 2 --mem 02 0a   # xs, front, mapcol...
python3 <c64-toolchain>/scripts/c64.py peek bin/scroll_and_flip.prg --seconds 3 --mem 02 0a   # mapcol advanced, front flipped
```
`templates/build_release.sh SRC.asm NAME` is the release pipeline (build, `exomizer sfx
sys`, `c1541` -> `dist/NAME.d64`); tested: the `.d64` autostarts and scrolls
(`c64.py shot dist/NAME.d64 --boot 12000000 ...`, disks need a longer boot).

## Which reference

| Question | File |
|---|---|
| flip screens or banks, colour RAM, charset animation, multi-bank layout | `references/screen-paging.md` |
| XSCROLL/YSCROLL, 38/24 modes, splitting the hard scroll, tile maps, 8-way, parallax, sprites | `references/scrolling.md` |
| `$01` combinations, copy under ROM/IO, char ROM copy, game memory layout, KickAssembler segments, relocation, decompression | `references/banking-and-layout.md` |
| `.prg` vs `.d64`, autostart, Exomizer/packers, loaders, Ultimate II+/EasyFlash, NTSC/PAL, checklist | `references/build-and-release.md` |

## Rules that avoid the usual bugs

1. Change `$D011/$D016/$D018/$DD00` only in the vertical blank (after line 250 on both
   standards), unless you are deliberately splitting the screen.
2. Scroll in 38 columns (24 rows vertically) so the new edge is hidden; write
   `$D016` with the MCM bit preserved if the mode is multicolour.
3. A hard scroll must flip in the **same frame** as XSCROLL wraps to 7 (left scroll),
   and sprites move that frame too.
4. Sprite pointers are `screen+$3F8` **per screen**: both pages need them.
5. Colour RAM is not pageable: fix it per row/char class, rewrite only changed cells,
   or copy it top-to-bottom behind the beam (computed, unverified).
6. Never put graphics at `$1000-$1FFF` / `$9000-$9FFF` (char ROM shadow, banks 0/2).
7. Preserve `$DD00` bits 2-7 and `$01` bits 3-5; `sei` before banking the KERNAL out and set
   `$FFFA/$FFFE` when it is out.
8. Give every KickAssembler segment a `max`; check once with `-- -showmem`, then drop it.
9. Re-test the **crunched** file and the `.d64`, not just the raw build; test NTSC and PAL.

## Related skills
`c64-demo-framework` (takeover skeleton, exit), `c64-kickassembler` (segments syntax),
`c64-vice-debugging` (cycle measurement), `c64-sprites` (multiplexing, pointers),
`c64-fli-graphics` (YSCROLL/badline tricks, per-line `$DD00`), `c64-sid-music` (tune
placement), `c64-game-architecture` (how this fits a game loop).
