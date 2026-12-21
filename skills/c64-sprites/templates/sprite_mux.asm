// sprite_mux - 16 moving sprites on the VIC's 8 hardware sprites (a raster-IRQ multiplexer)
// KickAssembler v5.x. Build: python3 <c64-toolchain>/scripts/c64.py build sprite_mux.asm
//
// How it works (see the skill's references/multiplexing.md):
//   - 16 logical sprites move on sine paths. The main loop sorts them by Y (insertion
//     sort on LAST frame's order: nearly sorted, so cheap) and writes the result into a
//     BACK list. A top IRQ (line 16) swaps back/front if the list is ready, loads
//     sorted entries 0-7 into hardware sprites 0-7, then a chain of IRQs, one per
//     entry 8-15, reloads hardware sprite (k & 7) at line Y[k]-3.
//   - Entry k >= 8 reuses the slot of entry k-8, so its Y is pushed down to
//     Y[k-8] + SPACING (24) if closer: the sprite above has finished its 21 lines and
//     the IRQ has time. Pushed past line 239, a sprite is dropped for the frame.
//   - If an IRQ finds its successor's line already passed, it handles it at once.
//   - Y is kept in 60..180, so nothing is ever near line 256+ and no raster wait
//     is above $FF; the whole chain finishes long before NTSC line $106.
//
// Debug counters (read with c64.py peek --mem): $02 frames, $06 late frames (top IRQ
// found no new list: a repeated frame, not a tear), $07 highest raster line (low byte)
// at which the main loop finished a list; frames start at line 16, so lower is better.
// A list finishing after line 262 (NTSC) shows up as a late frame, not as a big $07.
//
// Memory: code $0810, tables after it, sprite shapes $2000 (blocks $80, $81), screen $0400.

.label VIC_SPRITE_X  = $d000    // X of sprite n at +2n, Y at +2n+1
.label VIC_MSIGX     = $d010
.label VIC_CONTROL1  = $d011
.label VIC_RASTER    = $d012
.label VIC_SPENA     = $d015
.label VIC_IRR       = $d019
.label VIC_IMR       = $d01a
.label VIC_SPCOL     = $d027
.label BORDER        = $d020
.label BACKGROUND    = $d021
.label SPRITE_PTRS   = $07f8
.label SCREEN        = $0400
.label CIA1_PRA      = $dc00
.label CIA1_PRB      = $dc01
.label CIA1_DDRA     = $dc02
.label CIA1_DDRB     = $dc03
.label CIA1_ICR      = $dc0d
.label CIA2_ICR      = $dd0d
.label NMI_VECTOR    = $0318
.label IRQ_VECTOR    = $0314
.label KERNAL_IRQ_EXIT = $ea81  // pla tay pla tax pla rti

.const NSPR      = 16
.const TOP_LINE  = 16
.const SPACING   = 24           // min Y distance between a slot's successive users
.const IRQ_LEAD  = 3            // reload at line Y-3
.const DROP_Y    = $f0

// zero page
.label frame     = $02
.label front     = $03          // 0 or 16: base of the list the IRQs are showing
.label ready     = $04          // main loop -> IRQ: back list complete
.label swapped   = $05          // IRQ -> main loop: back list is free again
.label late      = $06
.label maxline   = $07
.label nidx      = $08          // IRQ: front + k of the next entry
.label s1        = $09          // IRQ: hardware slot 0-7
.label s2        = $0a          // IRQ: 2 * slot
.label nl        = $0b          // IRQ: line of the next IRQ
.label d10sh     = $0c          // shadow of $d010
.label kk        = $0d          // build: entry number
.label cy        = $0e
.label t_hi      = $0f
.label t_idx     = $10
.label t_y       = $11
.label t_i       = $12
.label bb        = $13          // back list base
.label phase     = $14          // animation frame 0/1
.label kcount    = $15          // IRQ: entries handled so far

BasicUpstart2(start)

* = $0810 "Code"
start:
    sei
    ldx #$ff
    txs
    cld
    lda #$7f
    sta CIA2_ICR
    lda CIA2_ICR
    lda #$7f
    sta CIA1_ICR
    lda CIA1_ICR
    lda NMI_VECTOR              // RESTORE-proof NMI: see the c64-demo-framework skill
    cmp #<nmi_ignore
    beq !+
    lda #<nmi_ignore
    sta NMI_VECTOR
!:  lda #>nmi_ignore
    sta NMI_VECTOR + 1
    lda #$ff
    sta CIA1_DDRA
    lda #$00
    sta CIA1_DDRB

    lda #$00
    sta BORDER
    sta BACKGROUND
    ldx #0
!:  lda #$20                    // clear screen
    sta SCREEN, x
    sta SCREEN + $100, x
    sta SCREEN + $200, x
    sta SCREEN + $2e8, x
    inx
    bne !-
    ldx #label_end - label_txt - 1
!:  lda label_txt, x
    sta SCREEN, x
    lda #$0e
    sta $d800, x
    dex
    bpl !-

    lda #$00                    // state
    sta frame
    sta front
    sta ready
    sta late
    sta maxline
    sta d10sh
    lda #1
    sta swapped
    ldx #NSPR-1
!:  txa
    sta ord, x                  // identity order to start
    dex
    bpl !-
    lda #$ff
    sta VIC_SPENA               // all 8 hardware sprites on, for good

    jsr update
    jsr sort
    jsr build                   // first list in the back buffer
    lda #16
    sta front                   // make it the front list
    lda #$00
    sta ready

    lda #<irq_top
    sta IRQ_VECTOR
    lda #>irq_top
    sta IRQ_VECTOR + 1
    lda #TOP_LINE
    sta VIC_RASTER
    lda VIC_CONTROL1
    and #$7f                    // raster bit 8 = 0: never changed again
    sta VIC_CONTROL1
    lda #$01
    sta VIC_IRR
    sta VIC_IMR
    cli

main_loop:
    lda swapped
    beq main_loop               // wait for the top IRQ to take the last list
    lda #0
    sta swapped
    jsr update
    jsr sort
    jsr build
    lda VIC_RASTER              // measurement: where did we finish?
    cmp maxline
    bcc !+
    sta maxline
!:  lda #1
    sta ready
    jsr check_exit
    jmp main_loop

//------------------------------------------------------------------
// irq_top: line 16. Swap lists, load sprites 0-7, arm the chain.
//------------------------------------------------------------------
irq_top:
    inc frame
    lda ready
    bne !swap+
    inc late
    jmp !go+
!swap:
    lda front
    eor #16
    sta front
    lda #0
    sta ready
    lda #1
    sta swapped
!go:
    ldx front
    .for (var n = 0; n < 8; n++) {
        lda ly + n, x
        sta VIC_SPRITE_X + 2*n + 1
        lda lx + n, x
        sta VIC_SPRITE_X + 2*n
        lda lptr + n, x
        sta SPRITE_PTRS + n
        lda lcol + n, x
        sta VIC_SPCOL + n
    }
    lda #0
    .for (var n = 0; n < 8; n++) {
        ora lmor + n, x
    }
    sta d10sh
    sta VIC_MSIGX
    lda #0
    sta s1
    sta s2
    lda #8
    sta kcount
    txa
    clc
    adc #8
    sta nidx
    tax
    lda ly, x
    sec
    sbc #IRQ_LEAD
    sta VIC_RASTER
    lda #<irq_mux
    sta IRQ_VECTOR
    lda #>irq_mux
    sta IRQ_VECTOR + 1
    lda #$01
    sta VIC_IRR                 // ack AFTER the new compare line is written (see irq_mux)
    jmp KERNAL_IRQ_EXIT

//------------------------------------------------------------------
// irq_mux: reload hardware sprite s1 with entry nidx; chain on.
//------------------------------------------------------------------
irq_mux:
mux_again:
    ldx nidx
    ldy s2
    lda ly, x
    sta VIC_SPRITE_X + 1, y
    lda lx, x
    sta VIC_SPRITE_X, y
    ldy s1
    lda lptr, x
    sta SPRITE_PTRS, y
    lda lcol, x
    sta VIC_SPCOL, y
    lda d10sh
    and lmand, x
    ora lmor, x
    sta d10sh
    sta VIC_MSIGX
    inc nidx
    inx
    inc kcount
    lda s1                      // next slot: 0-7
    clc
    adc #1
    and #7
    sta s1
    asl
    sta s2
    lda kcount
    cmp #NSPR
    beq mux_end
    lda ly, x                   // line of the next reload
    sec
    sbc #IRQ_LEAD
    sta nl
    sta VIC_RASTER
    lda #$01                    // ack AFTER writing the compare line: a match latched for
    sta VIC_IRR                 // the OLD line while we worked must not fire a second IRQ
    lda VIC_RASTER              // already (nearly) there? do it now
    clc
    adc #1
    cmp nl
    bcs mux_again
    jmp KERNAL_IRQ_EXIT
mux_end:
    lda #TOP_LINE
    sta VIC_RASTER
    lda #<irq_top
    sta IRQ_VECTOR
    lda #>irq_top
    sta IRQ_VECTOR + 1
    lda #$01
    sta VIC_IRR
    jmp KERNAL_IRQ_EXIT

//------------------------------------------------------------------
// update: move the 16 logical sprites (phases walk the sine tables).
//------------------------------------------------------------------
update:
    ldx #NSPR-1
!:  lda px, x
    clc
    adc stepx, x
    sta px, x
    tay
    lda sinx_lo, y
    sta sxlo, x
    lda sinx_hi, y
    sta sxhi, x
    lda py, x
    clc
    adc stepy, x
    sta py, x
    tay
    lda siny, y
    sta sy, x
    dex
    bpl !-
    lda frame
    lsr
    lsr
    lsr
    and #1
    sta phase
    rts

//------------------------------------------------------------------
// sort: insertion sort of ord[] by sy[], starting from last frame's order.
//------------------------------------------------------------------
sort:
    ldx #1
so_next:
    lda ord, x
    sta t_idx
    tay
    lda sy, y
    sta t_y
    stx t_i
si: cpx #0
    beq place
    ldy ord - 1, x
    lda sy, y
    cmp t_y
    bcc place
    beq place
    lda ord - 1, x
    sta ord, x
    dex
    jmp si
place:
    lda t_idx
    sta ord, x
    ldx t_i
    inx
    cpx #NSPR
    bne so_next
    rts

//------------------------------------------------------------------
// build: sorted entries -> back list (Y clamped, pointer, colour, X, MSB masks).
//------------------------------------------------------------------
build:
    lda front
    eor #16
    sta bb
    lda #0
    sta kk
bl: lda kk
    clc
    adc bb
    tax                         // X = bb + k
    ldy kk
    lda ord, y
    tay                         // Y = logical sprite
    lda sy, y
    sta cy
    lda kk
    cmp #8
    bcc nc
    lda ly - 8, x               // entry k-8 shares this hardware slot
    clc
    adc #SPACING
    bcs drop
    cmp cy
    bcc nc
    beq nc
    sta cy
nc: lda cy
    cmp #DROP_Y
    bcc ok
drop:
    lda #$ff
    sta cy
ok: lda cy
    sta ly, x
    lda sxlo, y
    sta lx, x
    lda sxhi, y
    sta t_hi
    lda col, y
    sta lcol, x
    tya
    clc
    adc phase
    and #1
    ora #$80                    // blocks $80 / $81
    sta lptr, x
    lda kk
    and #7
    tay
    lda bitmask, y
    eor #$ff
    sta lmand, x
    lda t_hi
    beq !+
    lda bitmask, y
    jmp !++
!:  lda #0
!:  sta lmor, x
    inc kk
    lda kk
    cmp #NSPR
    bne bl
    rts

check_exit:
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
    sta VIC_IMR                 // raster IRQ off
    ldx #$18
!:  sta $d400, x                // silence the SID
    dex
    bpl !-
    sta VIC_SPENA
    lda #$1b
    sta VIC_CONTROL1
    lda #$2f
    sta $00
    lda #$37
    sta $01
    lda #$ff
    sta CIA1_PRA
    jmp ($fffc)                 // no cli: see the c64-demo-framework skill

.encoding "screencode_upper"
label_txt:
    .text "16 SPRITES ON 8 HARDWARE SPRITES"
label_end:

bitmask: .byte 1, 2, 4, 8, 16, 32, 64, 128

// --- tables --------------------------------------------------------
// X: 172 +- 140 (32..312, 9 bits: lo byte + MSB). Y: 120 +- 60 (60..180).
sinx_lo: .fill 256, (round(172 + 140 * sin(toRadians(i * 360 / 256)))) & $ff
sinx_hi: .fill 256, floor(round(172 + 140 * sin(toRadians(i * 360 / 256))) / 256)
siny:    .fill 256, round(120 + 60 * sin(toRadians(i * 360 / 256)))
stepx:   .fill NSPR, 1 + mod(i * 3, 5)
stepy:   .fill NSPR, 2 + mod(i * 5, 7)
px:      .fill NSPR, i * 16
py:      .fill NSPR, (i * 37) & $ff
col:     .fill NSPR, 1 + mod(i, 15)
sxlo:    .fill NSPR, 0
sxhi:    .fill NSPR, 0
sy:      .fill NSPR, 0
ord:     .fill NSPR, i
// two lists of 16 entries each; front/back base is 0 or 16
ly:      .fill 32, 0
lx:      .fill 32, 0
lptr:    .fill 32, 0
lcol:    .fill 32, 0
lmand:   .fill 32, $ff
lmor:    .fill 32, 0

// nmi_ignore must sit at $xx47 so one store switches the vector atomically
    .fill ($47 - <*) & $ff, 0
nmi_ignore:
    .errorif (nmi_ignore & $ff) != $47, "nmi_ignore must sit at $xx47"
    rti

// --- sprite shapes: block $80 = disc, $81 = ring (generated, 21 rows x 3 bytes) ---
* = $2000 "Sprites"
.for (var shape = 0; shape < 2; shape++) {
    .for (var r = 0; r < 21; r++) {
        .for (var b = 0; b < 3; b++) {
            .var v = 0
            .for (var bit = 0; bit < 8; bit++) {
                .var d2 = pow(b * 8 + bit - 11.5, 2) + pow(r - 10, 2)
                .if (d2 <= 110 && (shape == 0 || d2 >= 45)) {
                    .eval v = v | (128 >> bit)
                }
            }
            .byte v
        }
    }
    .byte 0
}
