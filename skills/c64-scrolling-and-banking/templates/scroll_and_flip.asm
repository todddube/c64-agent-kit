// scroll_and_flip - double-buffered, smooth horizontal scroll over a tile map
// KickAssembler v5.x. Build: python3 <c64-toolchain>/scripts/c64.py build scroll_and_flip.asm
//
// Shows, in one frame loop with no IRQ:
//   - two 40x25 screens (A $0400, B $2000) flipped with ONE write to $D018
//   - soft scroll: $D016 XSCROLL counts 7..0 (one pixel a frame), 38-column mode
//   - hard scroll: when XSCROLL wraps, the screen flips to the buffer that was
//     built meanwhile as "front shifted left one char + one new map column"
//   - the shift is split over the 8 soft-scroll frames (3-4 rows a frame), so
//     the worst frame costs ~3-4 k cycles of the 17095 (NTSC) / 19656 (PAL)
//   - 2x2-char metatiles from a generated 64x13 map that wraps seamlessly
//   - colour RAM is not double-bufferable, so colour is fixed per ROW and set
//     once: nothing to scroll. (References: scrolling.md, screen-paging.md.)
//   - RUN/STOP exits through the KERNAL reset vector
//
// All per-frame work happens right after raster line 250 (bottom border, on
// both standards), so $D016/$D018 change between frames: no tearing, no IRQ.
//
// Memory (VIC bank 0, so the VIC sees $0000-$3FFF; char ROM image at $1000-$1FFF):
//   $0801       BASIC stub          $0810-      code (CPU reads RAM at $1000-$1FFF fine)
//   $0400       screen A            $2000       screen B (1000 bytes)
//   $2400       tile map            $2800       charset (8 chars)
//   $02-$12     zero page variables
// Set SHOW_LOAD = true to turn the border white while the row copy runs: the
// white band is the cost of the split copy.

.const SHOW_LOAD = false

.const SCR_A   = $0400
.const SCR_B   = $2000
.const CHARSET = $2800
.const MAPW    = 64                 // tiles
.const MAPH    = 13                 // tile rows (26 char rows, 25 shown)
.const WORLDW  = MAPW * 2           // chars; must stay a power of two (and #127)
.const D018_A  = ((SCR_A & $3fff) / $400) << 4 | ((CHARSET & $3fff) / $800) << 1
.const D018_B  = ((SCR_B & $3fff) / $400) << 4 | ((CHARSET & $3fff) / $800) << 1
.const B_OFF   = (SCR_B - SCR_A) >> 8       // high-byte distance A -> B ($1C)

.label VIC_CTRL1 = $d011
.label VIC_RASTER = $d012
.label VIC_CTRL2 = $d016
.label VIC_MEMPTR = $d018
.label BORDER = $d020
.label BACKGR = $d021
.label SID = $d400
.label CIA1_PRA = $dc00
.label CIA1_PRB = $dc01
.label CIA1_ICR = $dc0d
.label CIA2_ICR = $dd0d
.label COLRAM = $d800

.label xs      = $02        // soft scroll 7..0 (starts 8 so the first dec gives 7)
.label front   = $03        // 0 = A shown, 1 = B shown
.label mapcol  = $04        // world char column at the left of the FRONT screen
.label foff    = $05        // high-byte offset of the front screen (0 or B_OFF)
.label boff    = $06        // ... of the back screen
.label row     = $07        // row being built
.label cnt     = $08        // rows left in this step
.label wcol    = $09        // world column for fetch
.label tmp     = $0a
.label src     = $0b        // + $0c
.label dst     = $0d        // + $0e
.label mrow    = $0f        // + $10  map row pointer

BasicUpstart2(start)

* = $0810 "Code"
start:
    sei
    ldx #$ff
    txs
    cld
    lda #$7f                    // CIA IRQ/NMI sources off and acked
    sta CIA1_ICR
    sta CIA2_ICR
    lda CIA1_ICR
    lda CIA2_ICR
    lda #<nmi_rti               // RESTORE must not warm-start BASIC. Two stores
    sta $0318                   // is a tiny window: the c64-demo-framework skill
    lda #>nmi_rti               // has the atomic version
    sta $0319

    lda #$00
    sta BORDER
    sta BACKGR
    sta SID + 24                // volume 0
    sta front
    sta mapcol
    sta foff
    lda #B_OFF
    sta boff
    lda #8
    sta xs

    // colour RAM: one colour per row, set once (never scrolled)
    ldx #24
!row:
    ldy rowlo, x                // colour RAM row = screen A row + $D400
    sty dst
    lda rowhi, x
    clc
    adc #>(COLRAM - SCR_A)      // screen A row address + $D400 -> colour RAM row
    sta dst + 1
    ldy #39
    lda rowcolor, x
!c: sta (dst), y
    dey
    bpl !c-
    dex
    bpl !row-

    // fill screen A from the map (world columns 0..39)
    lda #0
    sta wcol
!col:
    lda #0
    sta row
!r: jsr fetch
    pha
    ldx row
    lda rowlo, x
    sta dst
    lda rowhi, x
    sta dst + 1
    ldy wcol
    pla
    sta (dst), y
    inc row
    lda row
    cmp #25
    bne !r-
    inc wcol
    lda wcol
    cmp #40
    bne !col-

    lda #D018_A
    sta VIC_MEMPTR
    lda #$c0                    // 38 columns, XSCROLL 0, multicolour off
    sta VIC_CTRL2

main_loop:
    jsr wait_frame              // returns in the bottom border: change state now
    dec xs
    bpl no_wrap
    lda #7                      // soft scroll wrapped: hard scroll = flip
    sta xs
    lda front
    eor #1
    sta front
    tax
    lda d018_tab, x
    sta VIC_MEMPTR              // THE flip
    lda foff                    // swap the offsets
    ldx boff
    sta boff
    stx foff
    inc mapcol
    lda mapcol
    and #WORLDW - 1
    sta mapcol
no_wrap:
    lda xs
    ora #$c0
    sta VIC_CTRL2               // soft scroll, same frame as the flip
.if (SHOW_LOAD) {
    lda #1
    sta BORDER
}
    jsr copy_step               // build the back screen, step 7 - xs of 0..7
.if (SHOW_LOAD) {
    lda #0
    sta BORDER
}
    jsr check_exit
    jmp main_loop

//------------------------------------------------------------------
// copy_step: rows firstrow[s] .. +count[s]-1 of the back screen =
// the front screen shifted left one char, last column from the map.
//------------------------------------------------------------------
copy_step:
    lda #7
    sec
    sbc xs
    tax
    lda firstrow, x
    sta row
    lda rowcount, x
    sta cnt
!next:
    ldx row
    lda rowlo, x
    sta dst
    clc
    adc #1
    sta src                     // source = front row + 1
    lda rowhi, x
    adc foff                    // carry from the +1 above
    sta src + 1
    lda rowhi, x
    clc
    adc boff
    sta dst + 1
    ldy #0
!c: lda (src), y
    sta (dst), y
    iny
    cpy #39
    bne !c-
    lda mapcol                  // new right-hand column = world col + 40
    clc
    adc #40
    and #WORLDW - 1
    sta wcol
    jsr fetch                   // row in `row`, column in `wcol` -> A
    ldy #39
    sta (dst), y
    inc row
    dec cnt
    bne !next-
    rts

//------------------------------------------------------------------
// fetch: char at world column `wcol`, char row `row` -> A.
// metatile = map[(row>>1)*MAPW + (wcol>>1)]; char = tilechars[tile*4 + (row&1)*2 + (wcol&1)]
//------------------------------------------------------------------
fetch:
    lda row
    lsr
    tax
    lda maprow_lo, x
    sta mrow
    lda maprow_hi, x
    sta mrow + 1
    lda wcol
    lsr
    tay
    lda (mrow), y               // tile number
    asl
    asl
    sta tmp
    lda row
    and #1
    asl
    sta mrow                    // scratch
    lda wcol
    and #1
    ora mrow
    clc
    adc tmp
    tax
    lda tilechars, x
    rts

wait_frame:                     // returns as the raster leaves line 250 (both standards)
    lda #$fa
!:  cmp VIC_RASTER
    bne !-
!:  cmp VIC_RASTER
    beq !-
    rts

check_exit:                     // RUN/STOP quits
    lda #$7f
    sta CIA1_PRA
    lda CIA1_PRB
    and #$80
    beq exit_demo
    lda #$ff
    sta CIA1_PRA
    rts

exit_demo:
    lda #$00
    ldx #$18
!:  sta SID, x
    dex
    bpl !-
    lda #$1b
    sta VIC_CTRL1
    lda #$c8
    sta VIC_CTRL2               // 40 columns, XSCROLL 0 again
    lda #$15
    sta VIC_MEMPTR              // screen $0400, ROM charset
    lda #$2f
    sta $00
    lda #$37
    sta $01
    lda #$ff
    sta CIA1_PRA
    jmp ($fffc)                 // no cli: $fffc does its own sei

nmi_rti:
    rti

//------------------------------------------------------------------ tables
d018_tab:   .byte D018_A, D018_B
firstrow:   .byte 0, 3, 6, 9, 12, 15, 18, 21        // 8 steps cover rows 0..24
rowcount:   .byte 3, 3, 3, 3, 3, 3, 3, 4
rowlo:      .fill 25, <(SCR_A + i * 40)
rowhi:      .fill 25, >(SCR_A + i * 40)
rowcolor:   .byte 6, 6, 14, 14, 14, 14, 3, 3, 3, 3, 13, 13, 13, 5, 5, 5, 5, 5, 8, 8, 8, 9, 9, 9, 9
maprow_lo:  .fill MAPH, <(map + i * MAPW)
maprow_hi:  .fill MAPH, >(map + i * MAPW)
// tile -> 4 chars (TL, TR, BL, BR)
tilechars:
    .byte 0, 0, 0, 0            // 0 sky
    .byte 2, 2, 2, 2            // 1 brick
    .byte 1, 1, 1, 1            // 2 checker
    .byte 3, 3, 3, 3            // 3 pillar
    .byte 4, 5, 6, 7            // 4 diamond

* = $2400 "Map"
.function maptile(i) {
    .var r = floor(i / MAPW)
    .var c = mod(i, MAPW)
    .if (r >= 11) { .return 1 }
    .if (r == 0 && mod(c, 2) == 0) { .return 2 }
    .if (r >= 8 && mod(c, 16) == 3) { .return 3 }
    .if (r == 3 && mod(c, 16) == 5) { .return 4 }
    .if (r == 6 && mod(c, 16) == 13) { .return 4 }
    .return 0
}
map:
    .fill MAPW * MAPH, maptile(i)

* = CHARSET "Charset"
    .byte 0, 0, 0, 0, 0, 0, 0, 0                                   // 0 blank
    .byte $aa, $55, $aa, $55, $aa, $55, $aa, $55                   // 1 checker
    .byte $ff, $80, $80, $80, $ff, $08, $08, $08                   // 2 brick
    .byte $7e, $7e, $7e, $7e, $7e, $7e, $7e, $7e                   // 3 pillar
    .byte $01, $03, $07, $0f, $1f, $3f, $7f, $ff                   // 4 diamond TL
    .byte $80, $c0, $e0, $f0, $f8, $fc, $fe, $ff                   // 5 TR
    .byte $ff, $7f, $3f, $1f, $0f, $07, $03, $01                   // 6 BL
    .byte $ff, $fe, $fc, $f8, $f0, $e0, $c0, $80                   // 7 BR
