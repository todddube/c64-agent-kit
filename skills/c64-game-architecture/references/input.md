# Input

## Joystick

Port 2 is CIA 1 port A (`$DC00`), port 1 is CIA 1 port B (`$DC01`). Bits 0-4 are
up, down, left, right, fire, **active low** (0 = pressed). Port 2 is the usual game port:
it does not collide with the keyboard column reads on `$DC01`. Port 1 shares lines with the
keyboard matrix: pressing keys looks like joystick moves, and a held joystick direction can
ghost a keypress. Games that must support both read port 2 and accept port-1 as an option
with the keyboard scan disabled.

```asm
lda $dc00 ; eor #$ff ; and #$1f ; sta joy      // active high: 1 = pressed
lda joy_prev ; eor #$ff ; and joy ; sta joy_press  // edge: bits newly pressed
```
(The skeleton, tested through its scripted path; the real `$DC00` read is **unverified** in
VICE from `c64.py`, which has no joystick injection. Reading `$DC00` with `DDRA = $FF` works
on hardware and VICE and is what the KERNAL does; the keyboard scan writes row masks to the
same register, so read the joystick **after** setting it back to `$FF` (`check_exit` does).)

- **Edge vs level**: movement uses `joy` (held), fire/jump/start use `joy_press` (one frame).
  Autofire = `joy` plus a frame counter mask. Pause on a press, not a hold.
- **Debounce**: joystick contacts bounce a few ms; per-frame sampling and edge detection
  already hide it. For menus add a short lockout counter (game-over screen in the skeleton:
  60 frames).
- Cheap direction logic: test the bit, don't compose 8-way tables unless you need them.
  Opposing bits (left+right) cannot both be low on a real stick, but a keyboard fallback can
  produce them: let right win or cancel.
- Diagonal speed: moving diagonally at the same per-axis speed is 41% faster; most C64 games
  accept it.
- Testing without hardware: `c64.py` has no joystick injection (checked with `--help`), so
  the skeleton has a `#if TESTINPUT` branch that fabricates `joy` from the frame counter.
  Keep the real read behind the same `joy` variable so the swap is one `#if`.

## Keyboard matrix

8 rows × 8 columns. Write the row to select as **active low** to `$DC00`, read the
columns from `$DC01` (active low). The template's `check_exit`: `lda #$7F; sta $DC00; lda
$DC01; and #$80; beq pressed`, which is RUN/STOP (row 7, bit 7) and was verified. Others you
will want (see the c64-wiki page "Keyboard" or codebase64 "Reading the keyboard"; unverified
here): SPACE row 7 bit 4, `Z` row 1 bit 4, `X` row 2 bit 7, `/` row 6 bit 7... check the
matrix chart rather than trust this list.

- Scan only the rows you use (1-3 reads per frame), not all 8.
- Select no row between scans: `lda #$FF; sta $DC00`, or the joystick read sees phantom bits.
- Port 1 joystick and keyboard share `$DC01`; scanning keys while port 1 is held is unreliable.
- KERNAL `GETIN`/`SCNKEY` need the KERNAL IRQ and the keyboard buffer; a taken-over game
  with `sei` scans the matrix itself.
- Key combos (Shift/C=/CTRL) are just more matrix bits; modifiers are in rows 1 and 7.

## Paddles and others (unverified)

Paddles: analog values on SID `$D419` (X) and `$D41A` (Y), selected by CIA 1 port A bits 6-7
(`%01` = port 1, `%10` = port 2); allow about 512 cycles after switching before reading,
and the buttons share the joystick bits. Use averaging of several frames; paddles are noisy.
Mouse (1351): same SID pair but a delta counter, used in proportional mode; light pen
latches the raster position into `$D013/$D014` on a fire/pen event. None of these were run
for this skill; read the c64-wiki "Paddle" and "1351" pages before building on them.

## Input latency and feel

Read input at the **start** of the tick and apply it in the same frame (the skeleton): one
frame (16.7 ms NTSC) from read to the sprite moving on the *next* frame. Avoid pipelines that
add another frame (read in one IRQ, act next frame). See `frame-loop-and-state.md` for the
ordering and `genre-patterns.md` for coyote time and input buffering counters.
