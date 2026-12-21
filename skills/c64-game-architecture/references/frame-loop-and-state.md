# Frame loop, state machine, timing budget

## One tick per frame

Everything in the game advances **once per video frame**, in a fixed order:

```
wait_frame      // return as the raster leaves line 250 (both standards)
check_exit      // RUN/STOP
read_input      // joy, joy_prev, joy_press
run_state       // update: state tick -> entities -> collisions -> spawn
render          // write VIC registers, sprite pointers, screen RAM
```
Reading, updating and rendering stay separate so that sprite registers are written together
and never from half-updated state. `templates/game_skeleton.asm` does exactly this.

### Main-loop driven vs IRQ driven

| | Main loop waits for a line (skeleton) | IRQ sets a flag / does the work |
|---|---|---|
| Code | simplest; no `pha/pla` discipline; no reentrancy | needs ack of `$D019`, register saves, vector at `$0314` or `$FFFE` |
| Jitter | game logic runs at a fixed line, right after the display | IRQ start jitters 7+ cycles; stable timing needs the double-IRQ trick |
| Overrun | a slow tick delays the next frame visibly (wait skips a frame) | a slow tick in the IRQ steals from the main loop, music stutters |
| Use when | no splits, no music tied to raster | status-bar split, sprite multiplexer, music at fixed line |

Hybrid that works well: **IRQ does only the timing-critical, small things** (play the SID
tune, switch `$D018`/`$D016` for a status bar, reposition multiplexed sprites) and sets a
`frame_ready` flag; the **main loop does the game tick** when it sees the flag, then clears
it. Music in the IRQ keeps playing through a long tick. Keep IRQ work well under one line
budget slack; the main-loop tick is allowed to be long.

Line 250 as the sync point: it exists on NTSC (0-262) and PAL (0-311) and the low byte
`$FA` occurs once per frame on both. Waiting to *leave* the line stops a short frame's work
running twice. Frame detection and the NMI/exit rules come from the `c64-demo-framework` skill.

Sprites near the bottom (y > ~230) can tear if registers change while the beam draws them;
if that shows, wait on a line past the lowest sprite, or write positions from an IRQ.

### Frames as the clock

All timers count frames: `timer: dec` and test zero. Convert seconds with 60 (NTSC) or 50
(PAL); the skeleton's "one second lockout" is `lda #60`, 1.2 s on PAL. If real time matters
(music-synced events), index by the `ntsc` flag or use a CIA timer.

## State machine with an rts jump table

Each game mode (title, play, dead, gameover, pause, level intro) is a pair of routines:
`enter` (once, builds the screen, resets variables) and `tick` (every frame). Dispatch by
pushing `address - 1` and executing `rts`, no `jmp (ind)` and no compare chain:

```asm
run_state:
    ldx state
    lda tick_hi, x
    pha
    lda tick_lo, x
    pha
    rts                         // "returns" into the tick routine
set_state:                      // A = new state
    sta state
    tax
    lda enter_hi, x
    pha
    lda enter_lo, x
    pha
    rts                         // enter's own rts returns to set_state's caller
tick_lo: .byte <(title_tick-1), <(play_tick-1), <(over_tick-1)
tick_hi: .byte >(title_tick-1), >(play_tick-1), >(over_tick-1)
```
(this is the tested form in the skeleton; `enter_lo/hi` identical in shape.)

Rules that keep it clean:
- **Transitions are calls to `set_state`**, from a tick; a tail call (`jmp set_state`) ends
  the frame's work at once. After `set_state` the old tick must not touch the old state.
- Two states that share a screen (play and game-over text on the same playfield) simply do
  not clear it in `enter`.
- A state change usually clears the screen, which costs ~10000 cycles (a full 1000-byte
  screen plus colour RAM): the skeleton measures it as ~200 raster lines. That frame is a
  *transition*, exclude it from performance numbers, and blank or hide sprites during it.
- Pause is a state whose tick only watches for the pause key; `enter` saves nothing because
  play state variables stay untouched. Sub-states of play (dying animation, level clear) are
  states too, not flags sprinkled through the play tick.
- Put debounce timers in the state that needs them (game-over fire lockout in the skeleton).

States and their typical content:

| State | enter | tick |
|---|---|---|
| TITLE | clear, draw logo, sprites off, start music | wait fire; seed RNG from timing |
| PLAY | reset score/lives/pool, draw HUD | input → move → collide → spawn → render |
| DYING | start explosion anim, stop input | run anim, then lives>0 ? PLAY-respawn : GAMEOVER |
| GAMEOVER | sprites off, "GAME OVER", lockout timer | lockout, then fire → TITLE |

## Where the time goes (NTSC)

A frame is 17095 cycles. Subtract:

| Cost | Cycles (NTSC) |
|---|---|
| Badlines (25 text rows × ~40 stolen, `$D011` Y-scroll set so the VIC fetches) | ~1000 |
| Sprites, each, when displayed (~2 per line + pointer fetch) | ~50-60 per 21 lines |
| Interrupt entry/exit (7 + ~13 per IRQ) | ~20-40 per IRQ |
| Music play routine | 500-2500, once per frame |
| Screen blanked (`DEN` off) | gives the badline cycles back |

So **~16000 minus sprites and music**; 8 sprites + a tune leaves roughly 13000. In the
skeleton's measured play tick (< 1300 cycles) there is ample room; a scrolling playfield
usually eats 4000-8000 on its own (see the `c64-scrolling-and-banking` skill).

Per-line view for raster effects: 65 cycles/line on NTSC, 63 on PAL, **minus ~40 on a
badline** (lines `$33`-`$F7`, line number low 3 bits equal to the `$D011` Y-scroll).

### Measuring (verified method)

1. At the end of the tick, store `$D012` in a debug variable and keep the max
   (`dbg_line` in the skeleton). Work starts at line 251 (NTSC: 12 lines to the frame
   wrap), so cycles used ≈ (12 + `dbg_line`) × 65 on NTSC when the max is a small number.
2. Read it with `c64.py peek <prg> --seconds N --mem 0012 0012` after a few seconds of
   play (the skeleton's value was 6 on NTSC).
3. Exclude transition frames (skeleton skips them by comparing `state` before/after).
4. Interactive alternatives (stopwatch, profiler): the `c64-vice-debugging` skill.

### PAL differences to design around
- 19656 cycles = +15% per frame, but only 50 frames/s: logic speed in pixels/second drops by
  a sixth unless scaled. Tunes written for PAL play 20% fast on NTSC (`c64-demo-framework`).
- Lines `$100`-`$137` exist only on PAL; waits above `$106` hang on NTSC. Use `ntsc` flag,
  never a raster constant above `$106` without it.
