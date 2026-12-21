// sid_player.asm - a small 3-voice SID player with an original tune and two sound effects
// KickAssembler v5.x. Build: python3 <c64-toolchain>/scripts/c64.py build sid_player.asm
//
// What it shows (all of it is the code below, nothing hidden):
//   - raster IRQ at line 250 (exists on NTSC and PAL) calls music_tick + sfx_tick once a frame
//   - NTSC/PAL detected once; frequency table copied for the right clock (Fn = f * 2^24 / clock)
//   - tempo: the tune is written for 50 Hz, so on NTSC every sixth music tick is skipped
//   - the music engine writes a RAM shadow of $D400-$D418; one routine copies it to the SID
//     (freq/pw/AD/SR first, the CONTROL (gate) register last), so register order is in one place
//   - instruments: wave, AD, SR, pulse width, effect (vibrato / PWM / pitch drop)
//   - hard restart: gate off + AD=SR=0 on the last tick of a note (ADSR delay bug, see the skill)
//   - sound effects steal voice 3: while one plays, the copy skips voice 3; when it ends the
//     shadow takes over again. sfx_tick runs every frame, so effects keep NTSC speed.
//   - keys: SPACE = laser, 1 = explosion, RUN/STOP = exit through the KERNAL reset vector
//
// Event stream per voice (one byte each):
//   $00-$5E note (0 = C0)   $80+i set instrument i   $A0+d set duration d+1 ticks   $FF loop
// Durations must be >= 2 ticks (the hard restart needs the last tick of the note).
//
// Memory: code/data $0810 up, shadow and voice state in ordinary RAM. $01 = $35 (I/O, no ROMs).

.label VIC_CONTROL1 = $d011
.label VIC_RASTER   = $d012
.label VIC_IRQFLAG  = $d019
.label VIC_IRQMASK  = $d01a
.label BORDER       = $d020
.label SID          = $d400
.label CIA1_PRA     = $dc00
.label CIA1_PRB     = $dc01
.label CIA1_DDRA    = $dc02
.label CIA1_DDRB    = $dc03
.label CIA1_ICR     = $dc0d
.label CIA2_ICR     = $dd0d
.label SCREEN       = $0400

.label ntsc         = $02       // nonzero on an NTSC VIC
.label frame        = $03
.label music_div    = $04       // NTSC: counts down 5..0, skip when it wraps
.label tp           = $05       // 2 bytes: temp pointer into an event stream
.label cur          = $07       // voice being processed
.label tmp          = $08
.label tmp2         = $09

//----------------------------------------------------------------------------
// Note numbers: n(octave, semitone). Note 0 = C0, A4 = 57 (440 Hz).
//----------------------------------------------------------------------------
.const NOTES = 95               // C0..A#7: B7 would overflow 16 bits on the PAL clock
.const NTSC_CLOCK = 1022727
.const PAL_CLOCK  = 985248
.function fn(note, clock) { .return round(440 * pow(2, (note - 57) / 12) * 16777216 / clock) }

.const C = 0
.const Cs = 1
.const D = 2
.const E = 4
.const F = 5
.const G = 7
.const A = 9
.const B = 11
.function n(o, s) { .return o * 12 + s }

.macro note(nt, dur) { .byte $a0 + dur - 1, nt }        // set duration, play note
.macro instr(i) { .byte $80 + i }

.const I_BASS = 0
.const I_LEAD = 1
.const I_KICK = 2
.const I_HAT  = 3

BasicUpstart2(start)

* = $0810 "Code"
start:
    sei
    ldx #$ff
    txs
    cld
    lda #$7f                    // CIA 1/2: no IRQ/NMI sources, acknowledge pending
    sta CIA1_ICR
    sta CIA2_ICR
    lda CIA1_ICR
    lda CIA2_ICR
    lda #$ff
    sta CIA1_DDRA
    lda #$00
    sta CIA1_DDRB

    jsr detect_video
    lda #$00
    sta BORDER
    sta $d021
    jsr clear_screen
    jsr show_text

    lda #$35                    // I/O on, KERNAL and BASIC off: hardware vectors are ours
    sta $01
    lda #<nmi_rti               // RESTORE must not do anything
    sta $fffa
    lda #>nmi_rti
    sta $fffb
    lda #<irq
    sta $fffe
    lda #>irq
    sta $ffff

    jsr music_init

    lda #$fa                    // raster line 250
    sta VIC_RASTER
    lda VIC_CONTROL1
    and #$7f                    // bit 8 of the line = 0
    sta VIC_CONTROL1
    lda #$01
    sta VIC_IRQMASK
    sta VIC_IRQFLAG
    cli

main_loop:
    // RUN/STOP exits
    lda #$7f
    sta CIA1_PRA
    lda CIA1_PRB
    tax
    and #$80
    beq exit_demo
    txa
    and #$10                    // SPACE (row 7, bit 4) = laser
    bne !+
    lda #0
    jsr sfx_trigger
!:  txa
    and #$01                    // key "1" (row 7, bit 0) = explosion
    bne !+
    lda #1
    jsr sfx_trigger
!:  lda #$ff
    sta CIA1_PRA
    jmp main_loop

sfx_trigger:                    // A = effect; the IRQ must not interleave with the register writes
    sei
    jsr sfx_play
    cli
    rts

exit_demo:
    sei
    lda #$00
    sta VIC_IRQMASK
    ldx #$18
!:  sta SID, x
    dex
    bpl !-
    lda #$2f
    sta $00
    lda #$37
    sta $01
    lda #$ff
    sta CIA1_PRA
    jmp ($fffc)                 // KERNAL reset vector; NO cli

nmi_rti:
    rti

//----------------------------------------------------------------------------
// IRQ: raster line 250, once per frame
//----------------------------------------------------------------------------
irq:
    pha
    txa
    pha
    tya
    pha
    lda #$01
    sta VIC_IRQFLAG             // acknowledge
    jsr music_tick
    jsr sfx_tick
    inc frame
#if AUTOSFX                     // test build only: java -jar KickAss.jar x.asm -define AUTOSFX
    lda frame
    cmp #200                    // frame 200: fire the laser from the IRQ (test without a keyboard)
    bne !+
    lda #0
    jsr sfx_play
!:
#endif
    pla
    tay
    pla
    tax
    pla
    rti

//----------------------------------------------------------------------------
// detect_video: ntsc = 1 on NTSC, 0 on PAL (same method as the c64-demo-framework skill)
//----------------------------------------------------------------------------
detect_video:
    lda #$00
    sta ntsc
!:  bit VIC_CONTROL1
    bmi !-
!:  bit VIC_CONTROL1
    bpl !-
!:  lda VIC_RASTER
    cmp ntsc
    bcc !+
    sta ntsc
!:  bit VIC_CONTROL1
    bmi !--
    lda ntsc
    ldx #$00
    cmp #$20
    bcs !+
    inx
!:  stx ntsc
    rts

clear_screen:
    lda #$20
    ldx #$00
!:  sta SCREEN, x
    sta SCREEN + $100, x
    sta SCREEN + $200, x
    sta SCREEN + $2e8, x
    inx
    bne !-
    rts

.encoding "screencode_upper"
show_text:
    ldx #0
    lda ntsc
    beq !pal+
!:  lda txt_ntsc, x
    sta SCREEN, x
    inx
    cpx #4
    bne !-
    jmp !lines+
!pal:
!:  lda txt_pal, x
    sta SCREEN, x
    inx
    cpx #4
    bne !-
!lines:
    ldx #0
!:  lda txt_keys, x
    sta SCREEN + 80, x
    inx
    cpx #txt_keys_end - txt_keys
    bne !-
    rts
txt_ntsc: .text "NTSC"
txt_pal:  .text "PAL "
txt_keys: .text "SPACE=LASER  1=EXPLOSION  RUN/STOP=EXIT"
txt_keys_end:

//============================================================================
// THE PLAYER
//============================================================================
.label SH = shadow              // shadow of $d400-$d418 (25 bytes)
.const SH_FILTER_CUT = 22       // $d416
.const SH_RESROUTE   = 23       // $d417
.const SH_MODEVOL    = 24       // $d418

music_init:
    // pick the frequency table for this clock
    ldx #NOTES - 1
    lda ntsc
    beq !pal+
!:  lda freq_ntsc_lo, x
    sta ftab_lo, x
    lda freq_ntsc_hi, x
    sta ftab_hi, x
    dex
    bpl !-
    jmp !done+
!pal:
!:  lda freq_pal_lo, x
    sta ftab_lo, x
    lda freq_pal_hi, x
    sta ftab_hi, x
    dex
    bpl !-
!done:
    ldx #24                     // clear SID and shadow
    lda #0
!:  sta SID, x
    sta SH, x
    dex
    bpl !-
    ldx #2
!:  lda track_lo, x             // stream pointers
    sta vptr_lo, x
    lda track_hi, x
    sta vptr_hi, x
    lda #1                      // first dec makes it 0: read the first event on tick 1
    sta vcnt, x
    lda #1
    sta vdur, x
    lda #0
    sta vins, x
    dex
    bpl !-
    lda #5                      // NTSC divider
    sta music_div
    lda #0
    sta sfx_timer
    lda #$a1                    // resonance 10, filter voice 1 (bass)
    sta SH + SH_RESROUTE
    lda #$1f                    // low-pass, volume 15
    sta SH + SH_MODEVOL
    lda #$40
    sta SH + SH_FILTER_CUT
    rts

// One tune tick per frame; on NTSC drop every sixth call so a 50 Hz tune keeps its tempo.
music_tick:
    lda ntsc
    beq play
    dec music_div
    bpl play
    lda #5
    sta music_div
    rts
play:
    ldx #2
!:  stx cur
    jsr voice_tick
    ldx cur
    dex
    bpl !-
    jsr filter_tick
    jmp sid_copy

filter_tick:                    // low-pass cutoff: triangle sweep driven by the frame counter
    lda frame
    lsr
    and #$3f
    cmp #$20
    bcc !+
    eor #$3f
!:  asl
    clc
    adc #$30
    sta SH + SH_FILTER_CUT
    rts

// X = voice. State arrays are indexed by voice; SID/shadow offset is voff,x.
voice_tick:
    dec vcnt, x
    beq next_event
    lda vcnt, x
    cmp #1
    beq !hr+
    jmp effects
!hr:
    ldy voff, x                 // last tick of the note: hard restart
    lda vctrl, x
    and #$fe                    // gate off
    sta SH + 4, y
    lda #0
    sta SH + 5, y               // AD = 0
    sta SH + 6, y               // SR = 0 (fastest release)
    rts

next_event:
    jsr fetch
    cmp #$ff
    beq loop_stream
    cmp #$a0
    bcs set_dur
    cmp #$80
    bcs set_ins
    // a note
    sta vnote, x
    tay
    lda ftab_lo, y
    sta vfl, x
    lda ftab_hi, y
    sta vfh, x
    lda vdur, x
    sta vcnt, x
    ldy vins, x                 // note start: write instrument into the shadow
    lda i_ctrl, y
    sta vctrl, x
    ora #$01                    // gate on
    sta tmp
    lda i_ad, y
    sta tmp2
    lda i_sr, y
    pha
    lda i_pw, y
    pha
    ldy voff, x
    lda tmp
    sta SH + 4, y
    lda tmp2
    sta SH + 5, y
    pla
    sta SH + 3, y               // pulse width high nibble
    sta vpwh, x
    lda #0
    sta SH + 2, y
    sta vpwl, x
    pla
    sta SH + 6, y
    lda #0
    sta vphase, x
    jmp effects

loop_stream:
    lda track_lo, x
    sta vptr_lo, x
    lda track_hi, x
    sta vptr_hi, x
    jmp next_event

set_dur:
    and #$1f
    clc
    adc #1
    sta vdur, x
    jmp next_event

set_ins:
    and #$1f
    sta vins, x
    jmp next_event

fetch:                          // A = next stream byte of voice X
    lda vptr_lo, x
    sta tp
    lda vptr_hi, x
    sta tp + 1
    ldy #0
    lda (tp), y
    inc vptr_lo, x
    bne !+
    inc vptr_hi, x
!:  rts

// Per-tick effects. Writes frequency (and pulse width) into the shadow.
effects:
    ldy vins, x
    lda i_fx, y
    beq fx_none
    cmp #1
    beq fx_vibrato
    cmp #2
    beq fx_pwm
    // 3: pitch drop, freq -= freq / 8 each tick (kick drum)
    lda vfh, x
    beq fx_none
    lsr
    sta tmp
    lda vfl, x
    ror
    lsr tmp
    ror
    lsr tmp
    ror                         // A = freq lo / 8 part, tmp = hi / 8
    sta tmp2
    lda vfl, x
    sec
    sbc tmp2
    sta vfl, x
    lda vfh, x
    sbc tmp
    sta vfh, x
fx_none:
    ldy voff, x
    lda vfl, x
    sta SH, y
    lda vfh, x
    sta SH + 1, y
    rts

fx_vibrato:                     // +/- ~40 register units; fixed depth (see references/player-design.md)
    lda vphase, x
    clc
    adc #3
    sta vphase, x
    lsr
    lsr
    lsr
    and #$0f
    tay
    lda vib_tab, y              // signed offset
    sta tmp
    ldy #0
    cmp #$80
    bcc !+
    ldy #$ff
!:  sty tmp2                    // sign extension
    lda vfl, x
    clc
    adc tmp
    pha
    lda vfh, x
    adc tmp2
    ldy voff, x
    sta SH + 1, y
    pla
    sta SH, y
    rts

fx_pwm:                         // 12-bit triangle, folded into $400-$7ff
    lda vpwl, x
    clc
    adc #$20
    sta vpwl, x
    lda vpwh, x
    adc #0
    and #$0f
    sta vpwh, x
    cmp #$08
    bcc !+
    eor #$0f                    // fold
!:  and #$07
    ora #$04                    // $400-$7ff range
    ldy voff, x
    sta SH + 3, y
    lda vpwl, x
    sta SH + 2, y
    jmp fx_none

// Copy the shadow to the SID. CONTROL (gate) goes last in each voice, so the envelope sees
// final AD/SR. Voice 3 is skipped while a sound effect owns it.
sid_copy:
    ldx #0
!:  lda SH, x
    sta SID, x
    inx
    cpx #4
    bne !-
    lda SH + 5
    sta SID + 5
    lda SH + 6
    sta SID + 6
    lda SH + 4
    sta SID + 4
    ldx #7
!:  lda SH, x
    sta SID, x
    inx
    cpx #11
    bne !-
    lda SH + 12
    sta SID + 12
    lda SH + 13
    sta SID + 13
    lda SH + 11
    sta SID + 11
    lda sfx_timer
    bne skip_v3
    ldx #14
!:  lda SH, x
    sta SID, x
    inx
    cpx #18
    bne !-
    lda SH + 19
    sta SID + 19
    lda SH + 20
    sta SID + 20
    lda SH + 18
    sta SID + 18
skip_v3:
    lda SH + SH_FILTER_CUT - 1  // $d415 low bits
    sta SID + 21
    lda SH + SH_FILTER_CUT
    sta SID + 22
    lda SH + SH_RESROUTE
    sta SID + 23
    lda SH + SH_MODEVOL
    sta SID + 24
    rts

//----------------------------------------------------------------------------
// Sound effects on voice 3. sfx_play: A = effect number.
//----------------------------------------------------------------------------
sfx_play:
    tax
    lda #0
    sta SID + 18                // gate off, clean start
    lda sfx_ad, x
    sta SID + 19
    lda sfx_sr, x
    sta SID + 20
    lda sfx_pw, x
    sta SID + 17
    lda #0
    sta SID + 16
    lda sfx_flo, x
    sta sfx_fl
    sta SID + 14
    lda sfx_fhi, x
    sta sfx_fh
    sta SID + 15
    lda sfx_dlo, x
    sta sfx_dl
    lda sfx_dhi, x
    sta sfx_dh
    lda sfx_wave, x
    sta sfx_w
    ora #$01
    sta SID + 18                // gate on
    lda sfx_len, x
    sta sfx_timer               // last: the music copy skips voice 3 from now on
    rts

sfx_tick:                       // every frame
    lda sfx_timer
    beq !+
    lda sfx_fl
    clc
    adc sfx_dl
    sta sfx_fl
    sta SID + 14
    lda sfx_fh
    adc sfx_dh
    sta sfx_fh
    sta SID + 15
    dec sfx_timer
    bne !+
    lda sfx_w                   // end: gate off (release), hand voice 3 back to the music
    sta SID + 18
    lda SH + 18
    and #$fe
    sta SH + 18
!:  rts

//----------------------------------------------------------------------------
// Data
//----------------------------------------------------------------------------
// Instruments: ctrl (waveform, gate off), AD, SR, pulse width hi nibble, fx (0 none, 1 vibrato, 2 PWM, 3 pitch drop)
i_ctrl: .byte $40, $20, $10, $80
i_ad:   .byte $09, $29, $08, $03
i_sr:   .byte $a6, $8a, $00, $00
i_pw:   .byte $08, $08, $08, $08
i_fx:   .byte 2,   1,   3,   0

vib_tab: .byte 0, 15, 28, 37, 40, 37, 28, 15, 0, -15, -28, -37, -40, -37, -28, -15

voff:   .byte 0, 7, 14

// SFX: 0 = laser (pulse, falling pitch), 1 = explosion (noise, falling pitch)
sfx_wave: .byte $40, $80
sfx_ad:   .byte $00, $08
sfx_sr:   .byte $f4, $c9
sfx_pw:   .byte $08, $08
sfx_flo:  .byte <$5000, <$1800
sfx_fhi:  .byte >$5000, >$1800
sfx_dlo:  .byte <(-$0300), <(-$0050)
sfx_dhi:  .byte >(-$0300), >(-$0050)
sfx_len:  .byte 24, 40

// Frequency tables, both clocks, generated at assembly time (verified against
// scripts/gen_freq_tables.py).
freq_ntsc_lo: .fill NOTES, <fn(i, NTSC_CLOCK)
freq_ntsc_hi: .fill NOTES, >fn(i, NTSC_CLOCK)
freq_pal_lo:  .fill NOTES, <fn(i, PAL_CLOCK)
freq_pal_hi:  .fill NOTES, >fn(i, PAL_CLOCK)

track_lo: .byte <track_bass, <track_lead, <track_drums
track_hi: .byte >track_bass, >track_lead, >track_drums

// Tune: "Dub Ember", A minor, 96 ticks per loop (16 steps of 6), original for this kit.
track_bass:
    :instr(I_BASS)
    // Am (8 sixteenths), F (4), G (4)
    :note(n(1,A), 6)
    :note(n(1,A), 6)
    :note(n(2,A), 6)
    :note(n(1,A), 6)
    :note(n(1,A), 6)
    :note(n(1,A), 6)
    :note(n(2,A), 6)
    :note(n(1,A), 6)
    :note(n(1,F), 6)
    :note(n(1,F), 6)
    :note(n(2,F), 6)
    :note(n(1,F), 6)
    :note(n(1,G), 6)
    :note(n(1,G), 6)
    :note(n(2,G), 6)
    :note(n(1,G), 6)
    .byte $ff
track_lead:
    :instr(I_LEAD)
    :note(n(4,A), 12)
    :note(n(5,C), 12)
    :note(n(5,E), 12)
    :note(n(5,C), 12)
    :note(n(4,A), 12)
    :note(n(5,C), 12)
    :note(n(4,B), 12)
    :note(n(5,D), 12)
    .byte $ff
track_drums:
    :instr(I_KICK)
    :note(n(3,C), 6)
    :instr(I_HAT)
    :note(n(7,C), 6)
    :note(n(7,C), 6)
    :note(n(7,C), 6)
    :instr(I_KICK)
    :note(n(3,C), 6)
    :instr(I_HAT)
    :note(n(7,C), 6)
    :note(n(7,C), 6)
    :note(n(7,C), 6)
    :instr(I_KICK)
    :note(n(3,C), 6)
    :instr(I_HAT)
    :note(n(7,C), 6)
    :note(n(7,C), 6)
    :instr(I_KICK)
    :note(n(3,C), 6)
    :note(n(3,C), 6)
    :instr(I_HAT)
    :note(n(7,C), 6)
    :note(n(7,C), 6)
    :note(n(7,C), 6)
    .byte $ff

// RAM state (after the code; not part of the PRG image, KickAssembler .align'd labels only)
.pc = * "State" virtual
shadow:    .fill 25, 0
vptr_lo:   .fill 3, 0
vptr_hi:   .fill 3, 0
vcnt:      .fill 3, 0
vdur:      .fill 3, 0
vins:      .fill 3, 0
vnote:     .fill 3, 0
vctrl:     .fill 3, 0
vfl:       .fill 3, 0
vfh:       .fill 3, 0
vpwl:      .fill 3, 0
vpwh:      .fill 3, 0
vphase:    .fill 3, 0
ftab_lo:   .fill NOTES, 0
ftab_hi:   .fill NOTES, 0
sfx_timer: .byte 0
sfx_fl:    .byte 0
sfx_fh:    .byte 0
sfx_dl:    .byte 0
sfx_dh:    .byte 0
sfx_w:     .byte 0
