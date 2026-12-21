// fli_template - a plain FLI picture (multicolor bitmap, 8 screen matrices) for the
// 6567R8 NTSC VIC-II first, 6569 PAL second. KickAssembler v5.x.
// Build:  python3 <c64-toolchain skill>/scripts/c64.py build fli_template.asm
//
// What it shows: a generated test pattern (colour bands that change on EVERY raster line,
// which a normal multicolor bitmap cannot do). The three columns at
// the left edge show the FLI bug (see references/fli-bug-and-modes.md (and fli-timing.md)).
//
// Memory (VIC bank 1 = $4000-$7FFF):
//   $0801      BASIC stub, $0810 code, then the two generated kernels (about 9 KB)
//   $4000-$5FFF  8 screen matrices ($0400 apart; screen n = $4000 + n*$400)
//   $6000-$7F3F  bitmap
//   $D800        colour RAM (one set, shared by all 8 lines of a cell: filled at start)
//   $D018 = n<<4 | $08  (screen n, bitmap at bank+$2000)
//
// Frame (every number below is measured on the target video standard, see
// references/fli-timing.md):
//   irq1 on line 49 -> irq2 on line 50 (double IRQ, stable raster) ->
//   first FLI block starts at cycle 55 of line 51 -> 196 unrolled blocks, one per line,
//   each ends with the `sta $d011` that forces the NEXT line to be a (late) bad line.
//   After line 247 the CPU is free until line 49 of the next frame.
//
// Credit: RetroDubTRVA / c64-agent-kit

.label WRITE_CYCLE = 14         // cycle of line L at which the $d011 store completes; 14 = 3-column bug
.label FIRST_LINE  = 51         // first display line (RSEL=1)
.label LAST_BLOCK  = 246        // last block sets up line 247, the last bad line

.label ntsc   = $02             // 1 = NTSC, 0 = PAL
.label irq2lo = $04
.label irq2hi = $05
.label sa     = $06
.label sx     = $07
.label sy     = $08

BasicUpstart2(start)

// Pad with nops/bit: exactly n cycles (n >= 2, n != 3 handled via bit $ea)
.macro Delay(n) {
    .var r = n
    .if ((r & 1) == 1) {
        bit $ea                 // 3 cycles, no side effects
        .eval r = r - 3
    }
    .for (var i = 0; i < r / 2; i++) nop
}

* = $0810 "Code"
start:
    sei
    ldx #$ff
    txs
    cld
    lda #$7f
    sta $dc0d
    sta $dd0d
    lda $dc0d
    lda $dd0d
    jsr detect_video
    lda ntsc
    bne !+
    lda #<irq2_pal
    ldx #>irq2_pal
    jmp !++
!:  lda #<irq2_ntsc
    ldx #>irq2_ntsc
!:  sta irq2lo
    stx irq2hi

    lda #$35                    // I/O + RAM only: $fffa-$ffff are ours now
    sta $01
    lda #<nmi_ignore
    sta $fffa
    lda #>nmi_ignore
    sta $fffb
    lda #<irq1
    sta $fffe
    lda #>irq1
    sta $ffff

    lda #$00
    sta $d020
    sta $d021
    lda $dd02
    ora #$03
    sta $dd02
    lda $dd00
    and #$fc
    ora #$02                    // %10 = VIC bank 1 ($4000-$7fff)
    sta $dd00
    lda #$18                    // multicolor, 40 columns
    sta $d016
    lda #$08                    // screen 0, bitmap at bank+$2000
    sta $d018
    lda #$3b                    // DEN, BMM, RSEL, YSCROLL=3: line 51 is a normal bad line
    sta $d011

    ldx #$00                    // colour RAM (pair 11): index & 15, a plain gradient
!:  txa
    and #$0f
    sta $d800, x
    sta $d900, x
    sta $da00, x
    sta $db00, x
    inx
    bne !-

    lda #49
    sta $d012
    lda #$01
    sta $d01a
    sta $d019
    cli

main_loop:
    jsr check_exit
    jmp main_loop

//------------------------------------------------------------------
// irq1 - line 49. Not cycle exact. Re-arms for line 50 and lets irq2 interrupt a nop
// sled, so irq2 starts with at most 1 cycle of jitter.
//------------------------------------------------------------------
irq1:
    sta sa
    stx sx
    sty sy
    lda irq2lo
    sta $fffe
    lda irq2hi
    sta $ffff
    lda #50
    sta $d012
    lda #$01
    sta $d019
    lda #$3b                    // YSCROLL back to 3 for the next frame
    sta $d011
    tsx                         // irq2 will `txs` back to here and rti to the main loop
    cli
    .fill 24, $ea
    jmp *                       // never reached

// irq2 - line 50, jitter <= 1 cycle. Removes it, then waits for cycle 55 of line 51.
// SYNC_LOOP / SYNC_PAD / TAIL are measured per standard (see references/fli-timing.md).
.macro Irq2(cpl, syncLoop, syncPad, tail, kernel) {
    txs
    ldx #syncLoop
!:  dex
    bne !-
    Delay(syncPad)
    lda #50
    cmp $d012                   // still line 50 = we were early: beq costs 1 cycle more
    beq !+
!:  Delay(tail)
    jsr kernel
    lda #$01
    sta $d019
    lda #49                     // next frame's irq1
    sta $d012
    lda #<irq1
    sta $fffe
    lda #>irq1
    sta $ffff
    ldy sy
    ldx sx
    lda sa
    rti
}

// Measured on x64sc: see references/fli-timing.md for how
.const NTSC_SYNC_LOOP = 8
.const NTSC_SYNC_PAD  = 4
.const NTSC_TAIL      = 5
.const PAL_SYNC_LOOP  = 8
.const PAL_SYNC_PAD  = 5
.const PAL_TAIL       = 3

irq2_ntsc:
    Irq2(65, NTSC_SYNC_LOOP, NTSC_SYNC_PAD, NTSC_TAIL, kernel_ntsc)
irq2_pal:
    Irq2(63, PAL_SYNC_LOOP, PAL_SYNC_PAD, PAL_TAIL, kernel_pal)

//------------------------------------------------------------------
// The FLI kernel: one block per line L = 51..246. Block L starts at cycle 55 of line L
// (the VIC has just finished the bad line's DMA) and:
//   - selects the screen matrix for line L+1 (written at about cycle 60, harmless to line L)
//   - loads the $d011 value whose YSCROLL equals (L+1) & 7
//   - waits, and stores $d011 so the store completes at cycle WRITE_CYCLE of line L+1.
//     At cycle 14 YSCROLL still differs, so no bad line is seen yet (RC is NOT reset);
//     the store makes the condition true, the VIC takes the bus and fetches the matrix.
// The CPU is then frozen by the DMA until cycle 55, which is where the next block starts.
//------------------------------------------------------------------
.macro FliKernel(cpl) {
    .for (var L = FIRST_LINE; L <= LAST_BLOCK; L++) {
        lda #((((L + 1 - FIRST_LINE) & 7) << 4) | $08)
        sta $d018
        lda #($38 | ((L + 1) & 7))
        Delay(cpl + WRITE_CYCLE - 66)
        sta $d011
    }
    rts
}
kernel_ntsc: FliKernel(65)
kernel_pal:  FliKernel(63)

//------------------------------------------------------------------
detect_video:                   // same routine as the c64-demo-framework skill
    lda #$00
    sta ntsc
!:  bit $d011
    bmi !-
!wait:
    bit $d011
    bpl !wait-
!track:
    lda $d012
    cmp ntsc
    bcc !+
    sta ntsc
!:  bit $d011
    bmi !track-
    lda ntsc
    ldx #$00
    cmp #$20
    bcs !+
    inx
!:  stx ntsc
    rts

check_exit:                     // RUN/STOP quits through the RESET vector
    lda #$7f
    sta $dc00
    lda $dc01
    and #$80
    beq exit_demo
    lda #$ff
    sta $dc00
    rts

exit_demo:
    sei
    lda #$00
    sta $d01a
    sta $d015
    ldx #$18
!:  sta $d400, x
    dex
    bpl !-
    lda #$01
    sta $d019
    lda #$c8
    sta $d016
    lda #$15
    sta $d018
    lda #$1b
    sta $d011
    lda $dd00
    ora #$03                    // VIC bank 0 again
    sta $dd00
    lda #$2f
    sta $00
    lda #$37
    sta $01
    lda #$ff
    sta $dc00
    jmp ($fffc)                 // no cli: the reset does its own sei

nmi_ignore:
    rti

//------------------------------------------------------------------
// Data, generated by the assembler.
// Bitmap: columns 0-9 all pair 01, 10-19 pair 10, 20-29 pair 11, 30-39 a four-pair mix.
// Screen n, cell row r: the colour pair depends on k = r*8 + n, the raster line within the
// picture, so colour bands change on EVERY line (8 per cell row), which plain multicolor
// bitmap mode cannot do. Colour RAM (pair 11) cannot change per line: it is a plain
// per-column gradient, written by the loop in `start`.
//------------------------------------------------------------------
.var rain = List().add(2, 8, 7, 13, 3, 14, 6, 4)
.for (var n = 0; n < 8; n++) {
    * = $4000 + n * $400 "Screen"
    .for (var r = 0; r < 25; r++)
        .for (var c = 0; c < 40; c++) {
            .var k = (r * 8 + n) / 2
            .byte (rain.get(k & 7) << 4) | rain.get((k + 4) & 7)
        }
}
* = $6000 "Bitmap"
.for (var r = 0; r < 25; r++)
    .for (var c = 0; c < 40; c++)
        .for (var l = 0; l < 8; l++)
            .byte (c < 10) ? $55 : ((c < 20) ? $aa : ((c < 30) ? $ff : $1b))
