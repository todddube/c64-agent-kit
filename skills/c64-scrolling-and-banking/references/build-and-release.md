# Building and releasing

Tested here (macOS, VICE x64sc, Exomizer 3.x, c1541): the pipeline in
`templates/build_release.sh` (KickAssembler -> `exomizer sfx sys` -> `c1541` .d64 ->
autostart in VICE). Everything else on this page is **unverified** unless it says tested.
Tools: `c64.py doctor` lists what is installed (`exomizer` found on PATH or by
`c64.py doctor`; `c1541` ships with VICE).

## Formats

| Format | What | Use |
|---|---|---|
| `.prg` | 2-byte load address + bytes | single program; what VICE autostart and `c64.py` take |
| `.d64` | 35-track 1541 disk image (174848 B) | most common release; autostarts by `LOAD"*",8,1` + RUN, or by VICE/Ultimate drag-and-drop |
| `.crt` (EasyFlash, Ocean, etc.) | cartridge image | no loader needed; ROM-banked: see below |
| `.t64`, `.tap` | tape formats | legacy |
| `.sid` | PSID tune | music only (the `c64-sid-music` skill) |

Make a disk with c1541 (VICE): `c1541 -format "name,01" d64 out.d64 -write prog.prg name`
(tested; the script does this). `c1541 out.d64 -list` shows the directory. Put the
program **first** so `LOAD"*",8,1` finds it. VICE autostarts a `.d64`; the disk path is
slow (true drive emulation boots + loads): in `c64.py` use `--boot 12000000` for a
disk (tested: scrolled correctly at 2 s and 4 s after).

## Autostart

- `BasicUpstart2(start)` (KickAssembler): a BASIC stub at `$0801` with `SYS start`. VICE
  autostart and `LOAD"x",8,1` + `RUN` run it. Tested.
- A program that loads *below* `$0801` or has no stub needs `LOAD"*",8,1` and a `SYS`
  typed by the user, or a loader.
- Keep `RUN/STOP` working: `exit_demo` through `jmp ($fffc)`, no `cli`, vectors restored,
  `CBM80` signature at `$8004` cleared (`c64-demo-framework` skill).

## Crunching

| Packer | Notes |
|---|---|
| **Exomizer** (`exomizer sfx sys`, `mem`, `raw`) | best ratio for the speed on 6502, installed here. `sfx sys` finds the BASIC `SYS` and emits a self-decrunching prg (tested: 8257 -> 815 bytes, autostarts and runs). `mem` = for loaders: decrunch from memory; `raw` = no header, for your own decruncher; `-b` backwards |
| TSCrunch, Pucrunch, ZX0/Dali, LZSA, Doynax LZ, BB (ByteBoozer), Subsizer | other options; check each tool's own docs/licence |

Sfx options used: `-n` no border-flash effect (tested). Choose the target (`-t64` is the
default). The sfx decruncher temporarily uses zero page, `$0334-$03D0` (as shown in its
memory-layout print) and the stack, and runs with the KERNAL in: your program starts
with a *clean* CPU state afterwards: still `sei`/`cld` yourself.
Crunching zero-filled gaps is free (the template's 8 KB prg crunches to ~500 bytes) but
the *decrunched* size still needs that RAM, so check `-showmem` before assuming it fits.

## Loaders

| Option | When |
|---|---|
| KERNAL `LOAD` (`SETNAM`/`SETLFS`/`LOAD`, `$FFBD/$FFBA/$FFD5`) | simple but slow (a few hundred bytes a second); needs the KERNAL banked in, IRQs usable |
| fast loaders: Krill's Loader (KERNAL-compatible; read its licence), Spindle, Sparkle, Lft's loaders | multi-load games, level streaming at ~5-20x speed; they have their own build + integration instructions; **name, do not copy** |
| Ultimate II+/1541U, EasyFlash | files straight from FTP/USB (below) or cartridge ROM banks |

Design the load points: put data at the *end* of what is loaded last, load levels into
the buffer not in use, and stop the sound/IRQ for fast loaders that need exclusive CPU
(or use one that tolerates IRQs).

## Cartridge and hardware (this user's workflow)

- **Ultimate II+**: upload to `/Usb0/Dev/` by FTP (manual here: `lftp` or any FTP client);
  `.prg`, `.d64`, `.crt` run from the menu or by mounting. No code change from VICE except
  checking drive timing and NTSC/PAL (below).
- **EasyFlash/other `.crt`**: code runs from ROM at `$8000/$A000` (ROML/ROMH); needs a
  boot stub and a `CBM80` header at `$8004`; ROM banks 16 KB each: see the EasyFlash
  Programmer's Guide. Unverified here.
- Cleared `CBM80` before a reset-exit: a stale signature restarts the program instead of
  BASIC.

## NTSC and PAL

- **Test NTSC first** (`c64.py ... --ntsc`, the default), then `--pal`. Budgets 17095 vs
  19656 cycles/frame; 263 vs 312 lines; 59.83 vs 50.12 Hz. Frame-locked logic, music tempo and
  speeds scale with the frame rate; use a frame counter for game speed, not wall time.
- Detect at start-up (`c64-demo-framework` skill) and branch only where it matters
  (music tempo, scroll speed constants, border tricks).
- Never wait for raster lines above `$106`.
- The scroll template runs at 1 px/frame: 60 px/s NTSC, 50 px/s PAL: speed differs by design;
  for equal speed scale the step by `ntsc`.

## Release checklist

1. Builds from a clean clone with one command; no tool paths in scripts.
2. `-showmem` once: no overlaps, every segment inside its `max`.
3. NTSC **and** PAL screenshots at two times (state changes): `c64.py shot` / `peek`.
4. Worst-frame cycle budget measured (`c64-vice-debugging` skill: stopwatch/profiler);
   keep >= 10% slack on NTSC.
5. RUN/STOP exits cleanly; RESTORE does not warm-start BASIC; reset leaves no `CBM80`.
6. Crunch (Exomizer `sfx sys`), then **re-test the crunched file**, not just the raw build.
7. Make the `.d64`; run it by autostart (`c64.py shot game.d64 --boot 12000000 ...`).
8. Real hardware (Ultimate II+): copy to `/Usb0/Dev/`, run from the menu on both video
   standards if you can.
9. Credits/attribution in the file (and the git tag / version in the disk name).
10. Keep the uncrunched build + symbols with the release.
