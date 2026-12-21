---
name: c64-game-architecture
description: "Architect a Commodore 64 game in 6502 assembly (KickAssembler): the frame loop (one logic tick per frame, IRQ vs main loop), game state machines (title/play/dead/gameover), entity pools as structure-of-arrays in zero page, 8.8 fixed-point motion, sine/jump/gravity tables, joystick/keyboard/paddle input with edge detection, sprite and tile collision (VIC $D01E/$D01F vs software AABB), random numbers, BCD scores, animation tables, level/tile map formats (RLE, metatiles, CharPad/SpritePad/Tiled), NTSC (17095 cycles/frame) and PAL (19656) budgets, game feel (coyote time, input buffering, screen shake), performance idioms, and platformer/shmup/maze/racer patterns. Includes a building, running game skeleton. Use when designing or restructuring a C64 game, adding enemies/collision/score/states, or asking how a C64 game is organised, 'what to cut' when a frame is over budget."
---

# C64 game architecture

Hardware facts (registers, memory map, banks) live in the `c64-hardware` skill; the
takeover, NMI and RUN/STOP exit in `c64-demo-framework`; build/run/measure in
`c64-toolchain`. This skill is about **how the game is put together**. Sprites, SID music,
FLI/bitmap graphics and scrolling/banking have their own skills (`c64-sprites`,
`c64-sid-music`, `c64-fli-graphics`, `c64-scrolling-and-banking`); this one says where they
plug in.

## Start from the skeleton

`templates/game_skeleton.asm` builds and runs on NTSC and PAL: joystick-moved ship, four
pooled enemies falling in 8.8 fixed point, a bullet, TITLE → PLAY → GAMEOVER state machine,
VIC sprite collision plus software AABB, BCD score, LFSR random, RUN/STOP exit.

```sh
python3 <c64-toolchain>/scripts/c64.py build game_skeleton.asm --odir /tmp/g -- -define TESTINPUT
python3 <c64-toolchain>/scripts/c64.py peek /tmp/g/game_skeleton.prg --seconds 20 --mem 0002 0013
```
`-define TESTINPUT` swaps the joystick read for a scripted sweep-and-fire, so an agent can
watch a whole game without hands. Without it the code reads the real joystick.

## The ten decisions, and the default answer

| Decision | Default | Details |
|---|---|---|
| Who drives time | Main loop waits for line 250, does **one tick per frame**; an IRQ only for splits/music | `references/frame-loop-and-state.md` |
| Modes of the game | State variable + table of `rts`-pushed addresses (`enter` and `tick` per state) | same |
| Entities | Structure of arrays, index in X; `active` flag per slot; fixed pool, linear free-slot scan | `references/entities-and-collision.md` |
| Numbers | 8.8 fixed point for position and speed; pixel part is what the VIC gets | same |
| Input | Read once per frame into `joy`, derive `joy_press` (edges); keyboard rows scanned separately | `references/input.md` |
| Collision | Sprite vs sprite: `$D01E` for the cheap yes/no, AABB when you need *which* and *where*; tiles: look up the char | `references/entities-and-collision.md` |
| Animation | Frame tables + per-entity timer; state → animation map; char/colour tricks for backgrounds | `references/animation.md` |
| Levels | Tiles/metatiles + a map, RLE if it does not fit; tools: CharPad, SpritePad, Tiled | `references/data-formats.md` |
| Budget | NTSC 17095 cycles/frame first, PAL 19656 second; measure, then cut | below, and `references/frame-loop-and-state.md` |
| Genre shape | Platformer, shmup, maze, racer each have a known skeleton | `references/genre-patterns.md` |

## Budget rules of thumb (NTSC first)

- 263 lines × 65 cycles = **17095** per frame; PAL 312 × 63 = **19656**. Plan for about
  **16000** on NTSC: badlines steal ~40 cycles on each of 25 lines and every displayed sprite
  costs about 2 cycles per line (VIC article by Christian Bauer, "The MOS 6567/6569 video
  controller"). A design that only fits PAL is a bug.
- Game speed counted in frames runs 20% slower on PAL (50 vs 60 Hz). Decide once: tune
  speeds for NTSC and either accept PAL slower or scale per-frame steps with the `ntsc` flag.
- Measured in the skeleton (NTSC, play state, 4 enemies, 1 bullet): the tick finishes by
  raster line 6 of the next frame, i.e. under 1300 cycles, about 8% of the frame. Frames that
  change state (full-screen clear) cost about 10x that: never do that mid-play.
- Never wait on raster lines above `$106`: NTSC has none. Line 250 exists on both.

## What to cut first when over budget

1. Per-frame work that can run every second frame (far enemies, AI, colour cycling, score redraw).
2. Redraw only what changed (score only on change, dirty rows of the map).
3. Divides and multiplies → tables (`references/data-formats.md`, quarter squares).
4. Software sprite multiplexing → fewer sprites (the `c64-sprites` skill).
5. Loops → unrolled code or self-modifying operands, **last**, after measuring.
Measure with the end-of-tick raster line (as the skeleton's `dbg_line`) or the stopwatch in
the `c64-vice-debugging` skill.

## Verification status of this skill

Tested (built, run in VICE NTSC and PAL, memory read back): everything in
`templates/game_skeleton.asm` except the physical joystick read (VICE cannot be fed joystick
pins through `c64.py`; the scripted `TESTINPUT` path stands in). Snippets in `references/`
were assembled with KickAssembler but not run unless the text says "tested".
