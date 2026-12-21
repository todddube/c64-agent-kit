# Writing a small SID player

`templates/sid_player.asm` is the working example (builds, runs on NTSC and PAL). This page
explains its design choices and the alternatives.

## Shape: init, play, once per frame

```
music_init:  pick the freq table for the clock, clear SID + shadow, point voices at streams
music_tick:  called from a raster IRQ once per frame (NTSC: skips every 6th call)
             -> voice_tick x3 (events, instrument start, effects) -> sid_copy
```
Call it from a raster IRQ on a line that exists on both standards (the template uses 250),
never from the main loop. Keep it short and constant: a player that uses 600-1500 cycles
runs at a fixed point; budget it against the NTSC frame (17095 cycles, ~16000 usable). The
template's play call is the whole budget of a 3-voice player with PWM, vibrato, pitch drop,
filter sweep and SFX; measure yours with the `c64-vice-debugging` skill's stopwatch
(`c64.py mon`), do not guess. **The template's cycle count is not measured here: unverified.**

## RAM shadow, one copy routine

Voice code writes `shadow[0..24]`; `sid_copy` writes the SID: freq, pw, **AD, SR, then
CONTROL last** per voice. That ordering matters for the ADSR (gate sees the final AD/SR)
and it puts SFX voice-stealing in one place. Cost ~25 stores x (4+4)=~200 cycles.

## Event stream and instruments

Per voice a byte stream: note, `$80+i` instrument, `$A0+d` duration, `$FF` loop. Instruments
are parallel arrays (`i_ctrl`, `i_ad`, `i_sr`, `i_pw`, `i_fx`). Bigger players add: a
pattern/order list (patterns shared between voices and songs), a per-instrument wavetable
(waveform and pitch per tick: arpeggios, drum noise->pulse), pulse and filter tables, and
a speed table. GoatTracker and SID-Wizard do exactly this; if you need more than the
template, write the song in a tracker and play it with the tracker's player or a PSID.

## Tempo: ticks, 50 Hz, 60 Hz

Players tick once per interrupt. A tune composed at 50 Hz, called 60 times a second (NTSC),
plays 20 % fast. Options (details in the `c64-demo-framework` skill's `video-standards.md`):
1. **Skip every sixth call on NTSC** (template does). Keeps music locked to the frame.
   Do not skip `sfx_tick`, the shadow-independent part: effects are timed in frames.
2. Run the player from a CIA timer at 50.125 Hz (latch 20403 NTSC / 19655 PAL).
   Exact, but the IRQ now floats against the raster.
3. Convert the tune: rescale all durations by 6/5 in the tracker/exporter (GoatTracker and
   SID-Wizard let you pick a tempo/speed); notes keep their pitch because the frequency
   table is clock-aware (see `freq-tables.md`).
Multispeed tunes (2x, 4x calls per frame) are scheduled by the player's own divider; with a
50 Hz tune, 2x = 100 Hz: on NTSC call the play routine at a multiple of the frame rate
using a raster IRQ per slice, or a CIA timer, then apply option 1/2 at the lowest level.

## Effects and their formulas

- **Portamento**: add/sub a step per tick until the target: `freq += step`. A constant step
  is not a constant musical rate; for pitch-linear glides scale the step by the note
  (`step = freq >> k`) or step in a table of per-note increments.
- **Vibrato**: `freq = base + depth * sin(phase)`, phase += speed per tick. The template
  uses a fixed +-40 register units, which is ~+-0.1 semitone at A4 but too much at C2
  and too little at C6: for pitch-accurate depth, scale `depth` by `freq_hi` (or look up a
  per-note depth table). Delay the vibrato onset by a few ticks for a more natural start.
- **Arpeggio**: cycle the written note through base, +4, +7 (major) once per tick; on NTSC
  60 Hz arps are faster than the same tune at 50 Hz unless the tick is skipped (template).
- **Pitch drop** (kick, zap): `freq -= freq >> k`: exponential, needs no table. Over 6 ticks
  at k=3 the pitch falls to ~45 %.
- **PWM**: see `registers-and-waveforms.md`. **Filter sweep**: any slow triangle on `$D416`.

## Hard restart and note-off

Write AD=0,SR=0 and gate off on the last tick of every note (needs duration >= 2); the
template shows it in `voice_tick`. Rests = gate off with the instrument's release.

## Sound effects and channel stealing

Reserve a voice by convention (voice 3 here, usually the one the tune uses least for
lead). While the effect runs:
1. `sfx_play` writes the SID voice directly (gate off first, AD, SR, pw, freq, gate on)
   and sets `sfx_timer` last, so the music copy never sees a half-written effect.
2. `sid_copy` skips that voice's 7 registers while `sfx_timer != 0`; the music engine
   keeps running into the shadow, so the tune stays in time.
3. `sfx_tick` (every frame, not tempo-divided) updates the effect and, when the timer
   expires, gates the voice off and clears the gate bit in the shadow so the next music
   note retriggers cleanly. Music resumes at its current position.
Call `sfx_play` with interrupts off (template: `sei`/`cli` in `sfx_trigger`) when it is
called from the main loop; call it directly from the IRQ if the trigger comes from there.
A priority scheme (a new effect only steals if its priority >= the running one) is a few
more lines; the template does not have one. **Tested:** a laser effect fired from the IRQ
took over voice 3 (CONTROL `$41`, AD 0, SR `$F4`, frequency falling frame by frame) while the
shadow kept the music values, and the SID matched the shadow again after it ended.

## Playing someone else's tune instead

Import it (`psid-format.md`), call its `init` with A = song-1, call its `play` once per
frame through the same tempo divider. Keep zero page and RAM clear of its load range.
A PSID player is not relocatable in general, lay the program out around it (the
`c64-demo-framework` skill covers memory layout).

## Tools (name, don't copy)

GoatTracker 2 (cross-platform tracker, exports .sid and player source), SID-Wizard
(C64-native tracker, also on PC), CheeseCutter, DMC (Demo Music Creator), SIDDump (register
trace of a tune), DeepSID (browser player and HVSC browser: hear a tune on 6581/8580),
SIDPlay (command-line/desktop emulator-player: sidplayfp), HVSC (the High Voltage SID
Collection, the archive of .sid files and its format document), VICE (plays PSID/RSID too).
Check each tool's own manual; this skill does not duplicate them.
