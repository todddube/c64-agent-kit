---
name: c64-sid-music
description: "Program the Commodore 64 SID sound chip and music in depth - register map, waveforms and combined waveforms (6581 vs 8580), ADSR and the ADSR delay bug with hard restart, gate/test/sync/ring mod, pulse-width modulation, filter, $D418 sample (digi) playback and its cost, vibrato/portamento/arpeggio, PAL and NTSC frequency tables (Fn = f*16777216/clock), a tested tiny 3-voice KickAssembler player with sound-effect voice stealing, PSID/RSID headers and KickAssembler LoadSid, and playing a tune at the right tempo on NTSC (60 Hz vs 50 Hz). Use when writing or fixing C64 music or sound effects, a SID player or tune import, when notes are out of tune or music plays too fast on NTSC, when a voice is silent or clicks, or when asked about GoatTracker, SID-Wizard, DeepSID or SIDPlay. Trigger on \"SID\", \"$D400\", \"ADSR\", \"6581\", \"8580\", \"PSID\", \"frequency table\", \"sound effect\"."
---

# C64 SID music and sound

NTSC first (CPU clock 1022727 Hz, 60 Hz frame), PAL second (985248 Hz, 50 Hz). Register
bit layout lives in the `c64-hardware` skill (its sid-cia.md reference); this skill is how to
use it.

## Pick the path

| Need | Do this |
|---|---|
| Play an existing `.sid` | `references/psid-format.md`: `LoadSid`, `music.init`, `music.play` per frame, tempo divider |
| Own music or SFX engine | copy `templates/sid_player.asm`, edit the tables; design notes in `references/player-design.md` |
| Notes / pitch table | `references/freq-tables.md`, generate with `scripts/gen_freq_tables.py` |
| Waveforms, ADSR, filter, sync, ring, digis | `references/registers-and-waveforms.md` |

## Start from the template

```sh
mkdir -p mysong && cp <this skill>/templates/sid_player.asm mysong/main.asm
python3 <c64-toolchain skill>/scripts/c64.py build mysong/main.asm
python3 <c64-toolchain skill>/scripts/c64.py peek mysong/bin/main.prg --ntsc --seconds 2 --mem d400 d418
```
It plays a 3-voice tune (bass with PWM, vibrato lead, kick/hat on voice 3), SPACE fires a
laser and `1` an explosion on voice 3, RUN/STOP exits. The `peek` of `$D400-$D418` shows the
live SID registers (VICE returns the last value written), so a silent SID is `00` there.

## Rules that save hours

1. **Clock decides the table.** The same FREQ is 3.8 % (65 cents) sharper on NTSC. Build both
   tables, pick at start-up with the video detect (`c64-demo-framework` skill), never
   hard-code a PAL table.
2. **Tempo is separate from pitch.** A 50 Hz tune called once per NTSC frame is 20 % fast:
   skip every 6th call on NTSC, or drive it from a CIA timer (`references/player-design.md`).
3. **Write order: freq, pw, AD, SR, then CONTROL (gate) last**, and keep a RAM shadow (the SID
   registers are write-only on hardware). Gate off before gate on to retrigger.
4. **ADSR delay bug:** use hard restart (gate off, AD=SR=0 on the note's last tick) so notes
   start on time; notes need >= 2 ticks.
5. **6581 and 8580 differ** in filter curve, combined waveforms and digis (loud on 6581,
   almost silent on 8580). Say which you tuned for; the PSID header has a model flag.
6. A filtered voice is silent unless a filter mode bit (LP/BP/HP in `$D418`) is set; volume
   0 in `$D418` mutes everything; "noise + another waveform" locks up the noise generator.
7. Digis (`$D418` writes at 4-8 kHz) eat 15-40 % of the CPU (estimate): decide that first.
8. SFX: steal one voice, keep the music running into the shadow, give it back by clearing
   the gate bit (`player-design.md`). Tick effects every frame, not at the music tempo.
9. Under `sei` with the KERNAL banked out, the player needs its own IRQ vector; the template
   does, and takes NMI too (RESTORE-proof), as the `c64-demo-framework` skill describes.

## What was tested

Template built and run in VICE (NTSC and PAL): all 25 SID registers read back match the
shadow and show the three voices playing (pulse+PWM bass, saw lead with vibrato, noise hats
with test bit clear); the SFX took over voice 3, ran its frequency slide and handed the voice
back; frequency tables in RAM match `scripts/gen_freq_tables.py --compare` on both clocks;
`--check` passes (worst error 1.58 cents NTSC, 2.75 PAL). The SFX was fired by a test-only build (`-define AUTOSFX`). **Unverified:** the keyboard triggers and RUN/STOP exit, audible quality,
the NTSC tempo divider's musical result, cycles per play call, 8580 behaviour, the digi cost
numbers, ADSR-bug delay in cycles.

Sibling skills for what comes next: `c64-sprites`, `c64-fli-graphics`,
`c64-scrolling-and-banking`, `c64-game-architecture` (where the music tick sits in a game
frame).
