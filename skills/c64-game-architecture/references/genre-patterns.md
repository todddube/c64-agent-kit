# Genre patterns

Same skeleton (frame loop, states, pools, input), different centre of gravity.

## Shoot-'em-up (shmup)

- **Pools**: player bullets (4-8), enemy bullets (8-16), enemies (8-16), effects. Bullets and
  particles can be chars or sprites without the 8-sprite cap if drawn into screen RAM.
- **Waves from a script**: a list of `time, x, type, path` entries consumed by a cursor
  (see object lists in `data-formats.md`) rather than spawning at random.
- **Enemy movement = path tables** indexed by a per-enemy phase (sine, loops, dives).
  Use the sine table from `entities-and-collision.md`.
- **Scrolling background** via char scroll or parallax (`c64-scrolling-and-banking`);
  keep game logic in world coordinates.
- Collision: bullets × enemies in software AABB (which one), ship × everything via `$D01E`.
  Bullets vs enemies: loop bullets (few) × enemies (few). Beyond 8×16 pairs, bucket by x band.
- **Sprite budget**: more than 8 enemies at once means a multiplexer
  (`c64-sprites`): sort by Y, reuse sprites after their last line.
- Budget: dominated by scroll + multiplexer; the game logic per frame is small.
- Tested skeleton covers: pool, fall motion, bullet, AABB, hardware collision.

## Platformer

- **Player is a small state machine** inside PLAY: `STAND, WALK, JUMP, FALL, CLIMB, HURT`.
  Each state has its own input handling and its animation row (see animation map).
- **Physics**: `vx` from input with acceleration/friction, `vy += gravity`, clamp. Use 8.8.
  Table-driven jump arcs are easy to tune (`jump_dy` in `entities-and-collision.md`).
- **Tile collision**: move X, test the leading column of cells, snap; move Y, test the foot
  or head row, snap, set `onground`. Two axes separately avoids corner glitches.
- **Camera**: scroll to keep the player in a band of the screen (dead zone), clamp at level
  ends; world coordinates in 16 bits.
- **Game feel** (cheap, high value):
  - *Coyote time*: keep `coyote = 6` frames while on the ground, decrement in the air;
    allow a jump while `coyote > 0`.
  - *Jump buffer*: on a jump press set `jbuf = 6`; each frame decrement; if `onground` or
    `coyote>0` and `jbuf>0`, jump and clear both.
  - *Variable jump height*: if the button is released while rising, cut `vy` in half.
  - *Landing*: a brief squash frame and a dust particle; *hit pause*: skip two frames of
    logic while still rendering.
  The same logic assembled in KickAssembler; unverified at runtime:
```asm
lda onground ; beq air
  lda #6 ; sta coyote ; jmp go
air: lda coyote ; beq go ; dec coyote
go:  lda jbuf ; beq nj ; dec jbuf
     lda coyote ; beq nj           // jump allowed now
     lda #0 ; sta coyote ; sta jbuf ; lda #$f8 ; sta vy
nj:
```
- Enemies: patrol with edge detection (look one cell ahead and down), simple `dir` flip.

## Maze / Pac-Man style

- **Grid-locked movement**: entities move one cell, as a sub-tile offset counting 0-7
  pixels per cell step, decide the next direction **only at cell centres**.
- Walls are the char map: `can_move(cell, dir)` = `!solid_table[map[cell+offset[dir]]]`.
- Ghosts/AI: target cell + a greedy pick among allowed directions (no reverse), different
  targets per ghost are just different functions in a table.
- Pellets are chars; eating = replace the char with blank and add score (BCD).
- Few moving things, light on cycles: spend them on smooth scrolling if the maze is large.

## Racer / scaling

- **Road as raster effect**: the road is mostly a raster IRQ/loop writing `$D016`/`$D021`
  or char data per line to fake curves and hills (the `c64-fli-graphics` and
  `c64-scrolling-and-banking` skills). Cycle-exact code owns the frame: the *game* logic
  runs in the vertical blank / few slack lines, so budget it as **a few hundred cycles**.
- Speed, position along the track and curvature are 8.8/16-bit values; the track is a
  table of segments (curve, hill, length).
- Opponents are sprites scaled by distance (pre-made size sets, `$D017/$D01D` doubling).
- Collisions: the player sprite vs opponents with `$D01E`, off-road is a position check
  against the road centre, not tiles.

## Puzzle / board games

No hot loops. Use a **grid array in RAM** (`board[y*W+x]`), redraw **dirty cells only**, and
keep the animation of falling pieces as a short-lived state. Match-finding is
flood-fill/scan loops that may exceed one frame: spread it over frames with a cursor
state. Cheapest genre to budget; spend effort on feel and UI.

## Choosing quickly

| If your game has | Pick |
|---|---|
| a scrolling world with gravity | platformer pattern + tile collision |
| lots of bullets and waves | shmup, path tables, object list |
| a grid | maze/puzzle pattern |
| a pseudo-3D road | raster-driven racer, tiny game logic |
