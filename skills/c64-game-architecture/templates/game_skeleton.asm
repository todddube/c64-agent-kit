// game_skeleton - Commodore 64 game skeleton (KickAssembler v5.x)
// Build: python3 <c64-toolchain>/scripts/c64.py build game_skeleton.asm
// Autoplay test build (scripted joystick, no hands needed):
//        ... build game_skeleton.asm --odir <scratch> -- -define TESTINPUT
//
// Starts from the c64-demo-framework template (sei, CIA/NMI masked, RESTORE-proof NMI
// vector, NTSC/PAL detect, frame wait on line 250, RUN/STOP exit) and adds the pieces
// every game needs, each small enough to replace:
//   - frame loop: ONE logic tick per frame, main-loop driven (no IRQ at all)
//   - state machine: TITLE -> PLAY -> GAMEOVER -> TITLE, dispatch by rts-pushed addresses
//   - input layer: joystick port 2 -> joy / joy_prev / joy_press (edge = "just pressed")
//   - entity pool: structure of arrays in zero page, 4 enemies, active flags, 8.8 y
//   - collision: VIC sprite-sprite register ($d01e) for ship vs enemy, software AABB
//     (unsigned range trick) for bullet vs enemy
//   - BCD score in decimal mode, drawn as screen codes
//   - random numbers: 8-bit LFSR, seeded from SID voice 3 noise ($d41b)
//   - 2-frame ship animation through a frame table
//
// Controls: joystick port 2 (left/right, fire). RUN/STOP quits.
// Playfield x is kept below 256, so the sprite X MSB ($d010) is never needed.
//
// Memory:  $02-$13 game variables, $20-$37 enemy pool (zero page)
//          $0400 screen, $0810 code, $2000 sprite shapes (blocks 128-131)

.label VIC_CONTROL1 = $d011
.label VIC_RASTER   = $d012
.label SPRITE_ON    = $d015
.label SPRITE_COLL  = $d01e     // sprite-sprite collision latch, cleared by reading
.label BORDER       = $d020
.label BACKGROUND   = $d021
.label SPRITE_COL0  = $d027
.label SID          = $d400
.label SID_V3_FREQ  = $d40e
.label SID_V3_CTRL  = $d412
.label SID_OSC3     = $d41b     // voice 3 waveform output: random with noise selected
.label CIA1_PRA     = $dc00     // joystick 2 and keyboard row select
.label CIA1_PRB     = $dc01
.label CIA1_DDRA    = $dc02
.label CIA1_DDRB    = $dc03
.label CIA1_ICR     = $dc0d
.label CIA2_ICR     = $dd0d
.label NMI_VECTOR   = $0318
.label SCREEN       = $0400
.label COLORRAM     = $d800
.label SPRITE_PTR   = $07f8

.const JOY_UP    = $01
.const JOY_DOWN  = $02
.const JOY_LEFT  = $04
.const JOY_RIGHT = $08
.const JOY_FIRE  = $10

.const STATE_TITLE = 0
.const STATE_PLAY  = 1
.const STATE_OVER  = 2

.const NUM_ENEMIES = 4
.const PLAYER_Y    = 220
.const PLAYER_MIN  = 24
.const PLAYER_MAX  = 230        // + 16 px wide shape stays under 256
.const SCORE_COL   = 6

// --- zero page: game variables ---
.label ntsc       = $02         // nonzero on an NTSC VIC
.label frame      = $03         // frame counter, wraps
.label state      = $04
.label joy        = $05         // active-high, bits as JOY_*
.label joy_prev   = $06
.label joy_press  = $07         // bits that went 0 -> 1 this frame
.label rnd        = $08         // LFSR state, never 0
.label tmp        = $09
.label timer      = $0a         // general countdown (game over lockout)
.label score_lo   = $0b         // BCD
.label score_hi   = $0c         // BCD
.label spawn_t    = $0d
.label px         = $0e         // player x
.label b_active   = $0f
.label b_x        = $10
.label b_y        = $11
.label dbg_line   = $12         // highest raster line the frame's work ended on
.label dbg_games  = $13         // number of rounds started
.label ptr        = $fb         // text source pointer
.label dst        = $fd         // text destination pointer

// --- zero page: enemy pool, structure of arrays (index X = enemy number) ---
.label e_active   = $20         // 4 bytes each
.label e_x        = $24
.label e_ylo      = $28         // y is 8.8 fixed point: ylo = fraction, yhi = pixel
.label e_yhi      = $2c
.label e_vlo      = $30         // fall speed 8.8: pixels per frame
.label e_vhi      = $34

BasicUpstart2(start)

* = $0810 "Code"
start:
    sei
    ldx #$ff
    txs
    cld

    lda #$7f                    // mask and ack CIA IRQ/NMI sources
    sta CIA2_ICR
    lda CIA2_ICR
    sta CIA1_ICR
    lda CIA1_ICR

    lda NMI_VECTOR              // RESTORE-proof: take the NMI vector (see the
    cmp #<nmi_ignore            // c64-demo-framework skill for why $xx47)
    beq !+
    lda #<nmi_ignore
    sta NMI_VECTOR
!:  lda #>nmi_ignore
    sta NMI_VECTOR + 1

    lda #$ff
    sta CIA1_DDRA
    lda #$00
    sta CIA1_DDRB

    jsr detect_video

    lda #$00
    sta BORDER
    sta BACKGROUND
    sta frame
    sta joy
    sta dbg_line
    sta dbg_games
    sta $d010                   // all sprite X MSBs clear
    sta $d01c                   // hires sprites
    sta $d017
    sta $d01d                   // no expansion

    ldx #NUM_ENEMIES            // sprite colours: ship white, enemies, bullet yellow
!:  lda enemy_colors - 1, x
    sta SPRITE_COL0, x
    dex
    bne !-
    lda #$01
    sta SPRITE_COL0
    lda #$07
    sta SPRITE_COL0 + 5
    lda #130
    sta SPRITE_PTR + 1          // enemies: block 130
    sta SPRITE_PTR + 2
    sta SPRITE_PTR + 3
    sta SPRITE_PTR + 4
    lda #131
    sta SPRITE_PTR + 5          // bullet: block 131

    lda #$ff                    // SID voice 3: noise, max frequency, free-running
    sta SID_V3_FREQ
    sta SID_V3_FREQ + 1
    lda #$80
    sta SID_V3_CTRL
    lda SID_OSC3
    eor VIC_RASTER
    ora #$01
    sta rnd

    lda #STATE_TITLE
    jsr set_state

main_loop:
    jsr wait_frame
    inc frame
    jsr check_exit
    jsr read_input
    lda state
    pha
    jsr run_state
    pla
    cmp state
    bne main_loop               // a state change clears the screen: not a typical frame
    lda VIC_RASTER              // where did this frame's work end? (debug)
    cmp #250
    bcs main_loop
    cmp dbg_line
    bcc main_loop
    sta dbg_line
    jmp main_loop

//------------------------------------------------------------------
// State machine. Tables hold (address - 1): push high then low, rts "returns" into it.
//------------------------------------------------------------------
run_state:
    ldx state
    lda tick_hi, x
    pha
    lda tick_lo, x
    pha
    rts

set_state:                      // A = new state; runs its enter routine
    sta state
    tax
    lda enter_hi, x
    pha
    lda enter_lo, x
    pha
    rts                         // the enter routine's rts returns to our caller

tick_lo:  .byte <(title_tick - 1), <(play_tick - 1), <(over_tick - 1)
tick_hi:  .byte >(title_tick - 1), >(play_tick - 1), >(over_tick - 1)
enter_lo: .byte <(title_enter - 1), <(play_enter - 1), <(over_enter - 1)
enter_hi: .byte >(title_enter - 1), >(play_enter - 1), >(over_enter - 1)

//------------------------------------------------------------------
// TITLE
//------------------------------------------------------------------
title_enter:
    jsr clear_screen
    lda #$00
    sta SPRITE_ON
    Print(msg_title, 12, 8)
    Print(msg_fire, 15, 12)
    rts

title_tick:
    lda joy_press
    and #JOY_FIRE
    beq !+
    lda rnd                     // mix the player's timing into the seed
    eor frame
    ora #$01
    sta rnd
    lda #STATE_PLAY
    jsr set_state
!:  rts

//------------------------------------------------------------------
// PLAY
//------------------------------------------------------------------
play_enter:
    jsr clear_screen
    Print(msg_score, 0, 0)
    lda #$00
    sta score_lo
    sta score_hi
    sta b_active
    ldx #NUM_ENEMIES - 1
!:  sta e_active, x
    dex
    bpl !-
    lda #$80
    sta px
    lda #30
    sta spawn_t
    inc dbg_games
    lda SPRITE_COLL             // discard stale collisions
    jsr draw_score
    rts

play_tick:
    // 1. hardware collision latched during the last frame: ship (bit 0) vs enemies
    lda SPRITE_COLL
    sta tmp
    and #$01
    beq !ok+
    lda tmp
    and #$1e                    // bits 1-4 = enemy sprites
    beq !ok+
    lda #STATE_OVER
    jmp set_state               // tail call; skip the rest of this frame
!ok:

    // 2. move the ship, 2 px a frame, clamped
    lda joy
    and #JOY_LEFT
    beq !+
    lda px
    sec
    sbc #2
    cmp #PLAYER_MIN
    bcs !s+
    lda #PLAYER_MIN
!s: sta px
!:  lda joy
    and #JOY_RIGHT
    beq !+
    lda px
    clc
    adc #2
    cmp #PLAYER_MAX + 1
    bcc !s+
    lda #PLAYER_MAX
!s: sta px
!:
    // 3. fire: edge triggered, one bullet at a time
    lda joy_press
    and #JOY_FIRE
    beq !+
    lda b_active
    bne !+
    lda #$01
    sta b_active
    lda px
    clc
    adc #6
    sta b_x
    lda #PLAYER_Y - 10
    sta b_y
!:
    // 4. bullet flight
    lda b_active
    beq !+
    lda b_y
    sec
    sbc #6
    sta b_y
    cmp #40
    bcs !+
    lda #$00
    sta b_active
!:
    // 5. enemies fall: y += v, 8.8 fixed point
    ldx #NUM_ENEMIES - 1
!l: lda e_active, x
    beq !n+
    lda e_ylo, x
    clc
    adc e_vlo, x
    sta e_ylo, x
    lda e_yhi, x
    adc e_vhi, x
    sta e_yhi, x
    cmp #250
    bcc !n+
    lda #$00
    sta e_active, x             // fell off the bottom: slot is free again
!n: dex
    bpl !l-

    // 6. bullet vs enemies, software AABB. (a - b + margin) < size is an unsigned
    //    range test: negative differences wrap to >= $80 and fail it.
    //    Bullet box 8x8, enemy box 16x16: hit when -8 <= bx-ex < 16.
    lda b_active
    beq !done+
    ldx #NUM_ENEMIES - 1
!l: lda e_active, x
    beq !n+
    lda b_x
    sec
    sbc e_x, x
    clc
    adc #8
    cmp #24
    bcs !n+
    lda b_y
    sec
    sbc e_yhi, x
    clc
    adc #8
    cmp #24
    bcs !n+
    lda #$00
    sta e_active, x
    sta b_active
    lda #$10                    // +10 points (BCD)
    jsr add_score
    jmp !done+
!n: dex
    bpl !l-
!done:

    // 7. spawn: find a free slot with a linear scan
    dec spawn_t
    bne !done+
    jsr rand
    and #$1f
    clc
    adc #20
    sta spawn_t
    ldx #NUM_ENEMIES - 1
!l: lda e_active, x
    beq !free+
    dex
    bpl !l-
    jmp !done+                  // pool full: skip this spawn
!free:
    lda #$01
    sta e_active, x
    jsr rand
    cmp #200
    bcc !+
    sbc #200                    // carry is set here
!:  clc
    adc #28                     // x in 28..227
    sta e_x, x
    lda #$00
    sta e_ylo, x
    lda #30
    sta e_yhi, x
    jsr rand
    sta e_vlo, x
    jsr rand
    and #$01
    clc
    adc #$01                    // 1.x or 2.x pixels a frame
    sta e_vhi, x
!done:

    // 8. write the sprite registers and the enable mask for this frame
    lda #$01                    // ship always on
    sta tmp
    ldx #NUM_ENEMIES - 1
!l: lda e_active, x
    beq !n+
    txa
    asl
    tay
    lda e_x, x
    sta $d002, y
    lda e_yhi, x
    sta $d003, y
    lda tmp
    ora enemy_bit, x
    sta tmp
!n: dex
    bpl !l-
    lda b_active
    beq !+
    lda b_x
    sta $d00a
    lda b_y
    sta $d00b
    lda tmp
    ora #$20
    sta tmp
!:  lda tmp
    sta SPRITE_ON
    lda px
    sta $d000
    lda #PLAYER_Y
    sta $d001
    lda frame                   // ship animation: frame table, new frame every 8 ticks
    lsr
    lsr
    lsr
    and #$01
    tax
    lda ship_frames, x
    sta SPRITE_PTR
    jmp draw_score              // tail call

enemy_bit:   .byte $02, $04, $08, $10
enemy_colors: .byte 2, 5, 6, 10
ship_frames: .byte 128, 129

//------------------------------------------------------------------
// GAME OVER
//------------------------------------------------------------------
over_enter:
    lda #$00
    sta SPRITE_ON
    lda #60                     // ignore fire for one second so the last
    sta timer                   // mash does not skip the screen
    Print(msg_over, 15, 10)
    Print(msg_fire, 15, 13)
    rts

over_tick:
    lda timer
    beq !+
    dec timer
    rts
!:  lda joy_press
    and #JOY_FIRE
    beq !+
    lda #STATE_TITLE
    jsr set_state
!:  rts

//------------------------------------------------------------------
// Input: joystick port 2 is CIA 1 port A, active low, bits 0-4 = up down left right fire.
// joy_press = bits newly set this frame (edge detection / debounce).
// check_exit has just left $dc00 = $ff, so no keyboard row is selected.
//------------------------------------------------------------------
read_input:
    lda joy
    sta joy_prev
#if TESTINPUT
    lda frame                   // scripted play: sweep left/right, tap fire every 8th frame
    and #$40
    beq !l+
    lda #JOY_RIGHT
    jmp !g+
!l: lda #JOY_LEFT
!g: sta joy
    lda frame
    and #$07
    bne !+
    lda joy
    ora #JOY_FIRE
    sta joy
!:
#else
    lda CIA1_PRA
    eor #$ff
    and #$1f
    sta joy
#endif
    lda joy_prev
    eor #$ff
    and joy
    sta joy_press
    rts

//------------------------------------------------------------------
// rand - 8-bit Galois LFSR (taps $b8, period 255). A only. Seed must be nonzero.
//------------------------------------------------------------------
rand:
    lda rnd
    lsr
    bcc !+
    eor #$b8
!:  sta rnd
    rts

//------------------------------------------------------------------
// BCD score. A = BCD amount to add. Decimal mode is safe here: IRQs are off.
//------------------------------------------------------------------
add_score:
    sed
    clc
    adc score_lo
    sta score_lo
    lda score_hi
    adc #$00
    sta score_hi
    cld
    rts

draw_score:
    lda score_hi
    ldx #0
    jsr put_bcd
    lda score_lo
    ldx #2
put_bcd:                        // A = BCD byte, X = column offset from SCORE_COL
    pha
    lsr
    lsr
    lsr
    lsr
    ora #$30                    // screen codes $30-$39 are the digits
    sta SCREEN + SCORE_COL, x
    pla
    and #$0f
    ora #$30
    sta SCREEN + SCORE_COL + 1, x
    rts

//------------------------------------------------------------------
// Text and screen helpers
//------------------------------------------------------------------
.macro Print(msg, col, row) {
    lda #<msg
    sta ptr
    lda #>msg
    sta ptr + 1
    lda #<(SCREEN + row * 40 + col)
    sta dst
    lda #>(SCREEN + row * 40 + col)
    sta dst + 1
    jsr print
}

print:                          // zero-terminated screen-code string at (ptr) -> (dst)
    ldy #$00
!:  lda (ptr), y
    beq !+
    sta (dst), y
    iny
    bne !-
!:  rts

clear_screen:                   // spaces, white colour RAM, then the video standard
    lda #$20
    ldx #$00
!:  sta SCREEN, x
    sta SCREEN + $100, x
    sta SCREEN + $200, x
    sta SCREEN + $2e8, x
    inx
    bne !-
    lda #$01
!:  sta COLORRAM, x
    sta COLORRAM + $100, x
    sta COLORRAM + $200, x
    sta COLORRAM + $2e8, x
    inx
    bne !-
    ldy #$00
    lda ntsc
    beq !+
    ldy #4
!:  ldx #$00
!:  lda std_text, y
    sta SCREEN + 36, x
    iny
    inx
    cpx #4
    bne !-
    rts

.encoding "screencode_upper"
std_text:  .text "PAL NTSC"
msg_title: .text "C64 GAME SKELETON"
           .byte 0
msg_fire:  .text "PRESS FIRE"
           .byte 0
msg_over:  .text "GAME OVER"
           .byte 0
msg_score: .text "SCORE 0000"
           .byte 0

//------------------------------------------------------------------
// Frame sync, video detect, exit: as in the c64-demo-framework template.
//------------------------------------------------------------------
wait_frame:
    lda #$fa
!:  cmp VIC_RASTER
    bne !-
!:  cmp VIC_RASTER
    beq !-
    rts

detect_video:
    lda #$00
    sta ntsc
!:  bit VIC_CONTROL1
    bmi !-
!wait:
    bit VIC_CONTROL1
    bpl !wait-
!track:
    lda VIC_RASTER
    cmp ntsc
    bcc !+
    sta ntsc
!:  bit VIC_CONTROL1
    bmi !track-
    lda ntsc
    ldx #$00
    cmp #$20
    bcs !+
    inx
!:  stx ntsc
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
    ldx #$18
!:  sta SID, x
    dex
    bpl !-
    sta SPRITE_ON
    lda #$1b
    sta VIC_CONTROL1
    lda #$2f
    sta $00
    lda #$37
    sta $01
    lda #$ff
    sta CIA1_PRA
    jmp ($fffc)                 // no cli, see the c64-demo-framework skill

    .fill ($47 - <*) & $ff, 0
nmi_ignore:
    .errorif (nmi_ignore & $ff) != $47, "nmi_ignore must sit at $xx47"
    rti

//------------------------------------------------------------------
// Sprite shapes, drawn as art strings ('#' = pixel), 16 columns wide here; the macro pads to 24 x 21
//------------------------------------------------------------------
.macro SpriteArt(rows) {
    .for (var r = 0; r < 21; r++) {
        .var s = ""
        .if (r < rows.size()) .eval s = rows.get(r)
        .for (var b = 0; b < 3; b++) {
            .var v = 0
            .for (var i = 0; i < 8; i++) {
                .var c = b * 8 + i
                .var on = 0
                .if (c < s.size()) .eval on = (s.charAt(c) == '#') ? 1 : 0
                .eval v = v * 2 + on
            }
            .byte v
        }
    }
    .byte 0
}

.var shipA = List().add(
    ".......##.......",
    "......####......",
    "......####......",
    ".....######.....",
    "....########....",
    "...##########...",
    "..############..",
    ".##############.",
    "################",
    "###..######..###",
    "##....####....##",
    "#......##......#")
.var shipB = List().add(
    ".......##.......",
    "......####......",
    "......####......",
    ".....######.....",
    "....########....",
    "...##########...",
    "..############..",
    ".##############.",
    "################",
    "###..######..###",
    "#.....####.....#",
    "........##......")
.var saucer = List().add(
    "....########....",
    "..############..",
    ".##############.",
    "################",
    "##.##.####.##.##",
    "################",
    ".##..######..##.",
    "..#....##....#..")
.var bullet = List().add("####", "####", "####", "####", "####", "####", "####", "####")

* = $2000 "Sprites"
    SpriteArt(shipA)            // block 128
    SpriteArt(shipB)            // 129
    SpriteArt(saucer)           // 130
    SpriteArt(bullet)           // 131
