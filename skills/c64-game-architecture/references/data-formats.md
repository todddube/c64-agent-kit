# Data: tables, tiles, maps, compression, tools

## Speed tables

- `.align $100` before any table indexed by a full byte: every `lda table,x` then takes 4
  cycles with **no page-crossing penalty** (+1 cycle when `table+x` crosses a page). In
  tight loops a crossed page costs 1 cycle per access.
- KickAssembler generates tables at assemble time: sine (`.fill 256, round(127.5 +
  127.5*sin(toRadians(i*360/256)))`), screen row addresses, quarter squares, colour ramps,
  charset-to-flag maps. Cheaper to write and to change than runtime generation; costs bytes
  only. (Assembled; see `entities-and-collision.md`.)
- Split 16-bit tables into `_lo` and `_hi` arrays, both indexed by X (no `asl`, no `iny`).

## Tiles and metatiles

| Level | Size | Contains |
|---|---|---|
| Char | 8×8 px, 1 byte | the screen RAM code; colour from `$D800` (one colour per cell) or a per-char attribute table |
| Tile | 2×2 chars (16×16 px) | 4 char codes; 1 byte in the map |
| Metatile / block | 4×4 chars or 4×3 | 16 char codes (+ flags) |

A 40×25 screen is 1000 bytes raw. With 2×2 tiles the same screen is 20×13 = 260 map bytes
plus a 4-byte-per-tile table. Large levels are `map[row][col]` of tile indices, drawn by
reading the tile table into screen RAM (and colour RAM from `tile_colour[tile]`).
- Store char-code tables for tiles **column-wise** (`tl`, `tr`, `bl`, `br` arrays, each 256
  long) so one index in X reads all four with `lda tl,x`, `lda tr,x`...
- A `tile_flags[tile]` or `char_flags[char]` byte (solid, ladder, hazard, pickup, door) feeds
  collision. See `entities-and-collision.md`.
- Draw one screen row (or one column) per frame while scrolling, not the entire screen:
  see the `c64-scrolling-and-banking` skill.

## Level formats

- **Fixed-size screens**: each screen is 1000 bytes (or less), linked by a neighbour table:
  `left/right/up/down[screen]`. Trivial, but needs a decompress or memory for each screen.
- **Tile map**: `width × height` bytes + header; rows addressed via a row table.
- **Object lists**: enemies/pickups/doors as `x, y, type` triplets sorted by x (or by screen).
  A cursor walks the list as the camera advances, spawning each entry when it comes
  into view. Much smaller than baking enemies into the map.
- **Per-level header**: tileset id, colours (`$D021/22/23`, border), music, start position,
  scroll limits, time. One small record per level.

## RLE (run-length encoding)

A decoder for an escape-byte RLE: literal bytes pass through; `$FF, count, value` repeats
`value` `count` times; `$FF, 0` ends. The logic assembled in KickAssembler (with `!+`/`!-` labels) but was **not run**; the text below uses bare `+`/`-` for readability:

```asm
// src = compressed data, dst = destination; Y stays 0
rle:  lda (src),y ; inc src ; bne +  ; inc src+1
  +   cmp #$ff   ; bne literal
      lda (src),y ; inc src ; bne +  ; inc src+1
  +   tax ; beq done                 // $ff,0 = end
      lda (src),y ; inc src ; bne +  ; inc src+1
  +   sta tmp ; lda tmp
  -   sta (dst),y ; inc dst ; bne + ; inc dst+1
  +   dex ; bne - ; beq rle
literal: sta (dst),y ; inc dst ; bne rle ; inc dst+1 ; bne rle
done: rts
```
- Pick the escape byte that is **rare in the data** (or the tool's own scheme: CharPad can
  export RLE-compressed maps; check its manual).
- RLE wins on screens with big flat areas (sky, walls). For general data use a packer
  (Exomizer, ZX0, Pucrunch, LZSA) at build time and a decompressor at load or level start:
  they decompress at roughly 10-50 KB/s, so do it between levels, not per frame.
- Compress the levels that are big; the code and the tables should stay raw.

## Tools and workflows

| Tool | For | Typical output imported by KickAssembler |
|---|---|---|
| **CharPad** (Subchrist Software) | charsets, tiles, maps (incl. multicolour, attribute data) | `.ctm`, plus binary export of charset, tiles, map, attributes: `.import binary "chars.bin"` |
| **SpritePad** (Subchrist) | sprite sets and animations | `.spd`, binary shapes: `.import binary "sprites.bin"` aligned to a 64-byte block |
| **Tiled** (mapeditor.org) | big tile maps, object layers | export CSV/JSON; convert to `.byte` rows with a small script, or a KickAssembler script reading a CSV |
| **Multipaint, Pixcen, Koala** | bitmap / sprite art | Koala import in KickAssembler (see the `c64-kickassembler` skill) |
| **GoatTracker, SID-Wizard, DefleMask** | music | PSID (`LoadSid`) or the `c64-sid-music` skill |

Workflow rule: keep **source art in the repo** (`.ctm`, `.spd`, `.tmx`), keep the exported
binaries next to it, and import binaries from the `.asm` (`.import binary "x.bin"`). Mention in a
header comment which tool and export settings produced them. (Tool names and formats are
from their public documentation; none were run for this skill.)

## Memory layout of a game

A typical NTSC/PAL game in the first 64 KB (bank 0 or another VIC bank):

| Address | Use |
|---|---|
| `$0002-$00FF` | variables, entity pools (zero page) |
| `$0100-$01FF` | stack |
| `$0200-$03FF` | KERNAL/BASIC area: free after takeover (keep `$0318` NMI vector) |
| `$0400-$07FF` | screen RAM (+ sprite pointers `$07F8`) |
| `$0801-$0FFF` | BASIC stub + code |
| `$1000-$1FFF` | music (VIC bank 0 sees char ROM here; charset cannot live here) |
| `$2000-$3FFF` | sprite shapes or a bitmap |
| `$4000-$CFFF` | code, level data, tables, extra charsets |
| `$D000-$DFFF` | I/O (or RAM when banked out) |

Place by `* = $xxxx "Name"`, check once with `-- -showmem`. Budget: code is rarely the
problem, **art and levels** are. A 64 KB machine with a tune, a font and a few sprites has
about 40 KB for code and levels; use RLE and tiles early.
