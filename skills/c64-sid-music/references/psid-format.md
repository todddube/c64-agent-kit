# PSID / RSID files and importing them

Source: the HVSC `SID_file_format.txt` (HVSC `DOCUMENTS` folder). Cross-checked by fetching
it; the KickAssembler properties below were checked against KickAssembler's own manual
(table "SIDFileValue Properties") and its shipped `09.PSID Import` example.

## Header (all multi-byte fields big-endian)

| Offset | Size | Field |
|---|---|---|
| `$00` | 4 | `PSID` or `RSID` |
| `$04` | 2 | version: 1, 2 (v2NG), 3, 4 (second/third SID), RSID needs 2+ |
| `$06` | 2 | dataOffset: `$0076` (v1) or `$007C` (v2+) |
| `$08` | 2 | loadAddress; `$0000` = the first two data bytes are the (little-endian) address |
| `$0A` | 2 | initAddress: called with **A = song number - 1** |
| `$0C` | 2 | playAddress: `$0000` = the tune installs its own interrupt handler |
| `$0E` | 2 | number of songs (1-256) |
| `$10` | 2 | start song (1-based) |
| `$12` | 4 | speed bits |
| `$16` `$36` `$56` | 32 each | name, author, released (zero padded) |
| `$76` | 2 | flags (v2+) |
| `$78` `$79` | 1 each | startPage, pageLength: free RAM range the tune does not use |
| `$7A` `$7B` | 1 each | second / third SID address (v3/v4; `0` = none; the byte is address bits 4-11, e.g. `$42` = `$D420`; must be 0 in v2) |

**Flags** (v2+): bit 0 = MUS (Compute!'s Sidplayer data), bit 1 = PlaySID-specific (PSID) or
BASIC (RSID), bits 2-3 = clock (`01` PAL, `10` NTSC, `11` both, `00` unknown), bits 4-5 =
SID model (`01` 6581, `10` 8580, `11` either), bits 6-7 (v3/v4) model of SID 2, bits 8-9 (v4) model of SID 3.

**Speed bits:** one bit per song, bit n = song n+1. `0` = driven by the vertical blank
(50 Hz PAL, 60 Hz NTSC); `1` = driven by CIA 1 timer A (default 60 Hz, tunes may reprogram
it). Timer-driven ("CIA") tunes on a PAL machine are *not* 50 Hz: that is how multispeed
tunes work. The flag's clock bits say what the tune was composed for; **a tune marked PAL
and played at 60 Hz by an NTSC machine is fast** (see `player-design.md` for the fix).
Note the speed bit still sets the initial interrupt setup when playAddress = 0.

**RSID** (real C64 only): loadAddress, playAddress and speed must be 0; the tune must run
on a true C64 environment (KERNAL banking `$37`, CIA/VIC as after reset, init in
`$07E8-$9FFF` or `$C000-$CFFF`). PSID players (sidplay, VICE) call init, then play from
their own interrupt, with the bank register set per call (`$37`..`$34`).

`$02A6` is 1 on PAL, 0 on NTSC in the player's environment: many tunes read it.

## KickAssembler (v5)

```kickass
.var music = LoadSid("tune.sid")
        lda #music.startSong - 1     // A = song - 1
        jsr music.init
        // each frame (IRQ):       jsr music.play
* = music.location "Music"
.fill music.size, music.getData(i)    // the data, header stripped
.print "init=$" + toHexString(music.init) + " play=$" + toHexString(music.play)
```
Properties: `header`, `version`, `location`, `init`, `play`, `songs`, `startSong`, `name`,
`author`, `copyright`, `size`, `getData(i)`; the manual's table lists more (flags, speed...,
**unverified here**). Tested: the property names above are what KickAssembler's own PSID example
uses. This skill's template does *not* import a `.sid` (no SID files are bundled).

Layout checklist: put the tune where it loads (`$1000`-ish is typical; never in `$D000+`),
keep your code and VIC bank clear of `location .. location+size-1`, and keep `startPage`/
`pageLength` free if you want a relocatable driver. Run it with interrupts and KERNAL as
the tune expects: many assume `$01 = $37` or `$35`.

## Using a .sid on this machine

`c64.py run` plays a `.prg` that includes the tune; to just listen, use VICE
(`x64sc` loads PSID) or SIDPlay/DeepSID. Pick the SID model the header names, or hear
both: filter and combined-waveform tunes sound different on 6581 and 8580.
