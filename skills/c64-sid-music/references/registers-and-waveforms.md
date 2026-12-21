# SID registers, waveforms, envelopes, filter

Base register map and bit layout: the `c64-hardware` skill's `references/sid-cia.md`. This
page adds what you need to *program* them. Facts here come from the MOS 6581 datasheet and
the sources named at the end; "measured" means seen in VICE with this skill's player.

All SID write registers are write-only on real hardware (reads return the bus's last value).
VICE returns the last written value, which is what makes `c64.py peek --mem d400 d418` a
usable check, but **on a real machine keep a RAM shadow** (the template does).

## Registers at a glance

```
$D400/01 V1 freq    $D407/08 V2 freq    $D40E/0F V3 freq     16-bit, lo first
$D402/03 V1 pw      $D409/0A V2 pw      $D410/11 V3 pw       12-bit (hi uses bits 0-3)
$D404    V1 control $D40B    V2 control $D412    V3 control   N P S T | test ring sync gate
$D405/06 V1 AD/SR   $D40C/0D V2         $D413/14 V3          AD: A hi D lo  SR: sustain hi, release lo
$D415 FC lo (bits 0-2)  $D416 FC hi (8 bits)  -> 11-bit cutoff
$D417 res(7-4) | ext(3) v3 v2 v1 filter routing
$D418 3off(7) HP(6) BP(5) LP(4) | volume(3-0)
$D419/1A paddles   $D41B OSC3 (voice 3 waveform, 8 bit)   $D41C ENV3 (voice 3 envelope)
```
Registers repeat every $20 bytes in $D400-$D7FF. Other SIDs (2SID/3SID) live at $D420, $D500,
$DE00... by cartridge/clone convention; a PSID v3+ header says where (see `psid-format.md`).

## Waveforms

Control register bits: 7 noise, 6 pulse, 5 sawtooth, 4 triangle. Pulse duty = PW/4096
(`$800` square, `$000`/`$FFF` ~silent).

- **Combined waveforms** (two or more bits set) AND the waveforms together inside the chip.
  The result is **not the same on every chip**: the 6581 and 8580 differ strongly (the 8580's
  combined waveforms are much weaker/quieter, several are nearly silent), and individual
  6581s differ from each other. Usable on all: pulse+saw, pulse+triangle, saw+triangle give
  distinct timbres but check on both chips. If a tune depends on one, say which chip.
- **Noise combined with any other waveform locks the noise register** (it fills with zeros and
  stays silent); set the test bit for a moment, or write noise alone, to restart it. Treat
  "noise + X" as a bug unless you need the lock-up.
- **Test bit (3)**: holds the oscillator at zero and resets the noise shift register. Used
  to restart a phase, silence a voice cleanly, and for sample playback tricks.
- **Sync (bit 1)**: oscillator n restarts whenever its *source* oscillator wraps. Sources:
  voice 1 <- voice 3, voice 2 <- voice 1, voice 3 <- voice 2. Sweep the synced voice's
  frequency above the source's for the classic sync lead. Needs the source voice's FREQ
  set (it does not need to be audible).
- **Ring mod (bit 2)**: needs the **triangle** waveform selected on the modulated voice;
  its triangle is inverted while the same source (as for sync) is in the upper half of its
  cycle. Gives bells/metal when the two frequencies are not harmonic.
- **Voice 3 off ($D418 bit 7)** removes voice 3 from the output but OSC3/ENV3 (`$D41B/C`)
  still run: a free LFO or random-number source (noise waveform) with no audio.

## Envelope (ADSR) and the ADSR delay bug

Gate bit 0 on: attack to peak, decay to the sustain level, hold while the gate stays set.
Gate off: release from the current level. Nominal times at a 1 MHz clock (datasheet):

| value | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | 13 | 14 | 15 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| attack, ms | 2 | 8 | 16 | 24 | 38 | 56 | 68 | 80 | 100 | 250 | 500 | 800 | 1000 | 3000 | 5000 | 8000 |
| decay/release, ms | 6 | 24 | 48 | 72 | 114 | 168 | 204 | 240 | 300 | 750 | 1500 | 2400 | 3000 | 9000 | 15000 | 24000 |

Real times scale with the clock (NTSC is 2.2 % faster than the 1 MHz figure, PAL 1.5 % slower).

**ADSR delay bug.** The envelope is a counter stepped by a rate counter that is compared
against a fixed period for the *current* rate. When the rate changes (gate on switches
release -> attack, or you write new AD/SR) the rate counter is not reset: it must run up to
`$7FFF` and wrap before the new, shorter period applies. The note can start up to ~32,000
cycles (~30 ms, i.e. up to two frames) late, and not repeatably. It also shows when
re-triggering a voice that is still in a slow release.

**Hard restart** is the standard cure: a frame or two before a note, set gate off **and
write AD = 0, SR = 0** so the envelope drops quickly with the fastest rates and the
counter is on a short period, then write the real AD/SR and gate on at the note. Cost: the
note must be at least 2 ticks long (the template does it on the last tick of every note).
Softer variants (`SR=$F0`, "soft restart") keep more tail. Details and a table of timings:
the codebase64 "ADSR bug" article. **Unverified here:** the exact delay in cycles; the
template shows only that the hard-restart registers are written.

Gate off before gate on is needed to retrigger; writing gate=1 over gate=1 does nothing.

## Pulse width modulation

Move PW slowly (a 12-bit counter or triangle, 1-3 steps/frame x 16...64) for the phasing
"fat" sound. Avoid PW near `$000`/`$FFF` (silent) and note PW lo is only used by the pulse
waveform. `fx_pwm` in the template folds a 12-bit counter into `$400-$7FF`.

## Filter

Mode bits ($D418 4-6) add: LP+HP = notch; LP+BP+HP leaves a gap at the cutoff; with no
mode bit set the filtered voices are **silent** (a frequent "my voice vanished" bug).
Route voices with $D417 bits 0-2; unrouted voices bypass the filter.

- Cutoff is 11 bits (`FC lo` bits 0-2, `FC hi` 8 bits): sweep `$D416` for the audible part.
- Resonance 0-15 (high nibble of $D417); high settings ring and boost the cutoff region.
- **6581**: cutoff curve is non-linear and **varies a lot from chip to chip** (and drifts
  with temperature); the datasheet nominal is `Fc ~ FC * 5.8 Hz + 30 Hz` for its stated
  capacitor values, real chips deviate (some have a high-pass/low-pass leakage so that low
  cutoff values never fully close). Resonance is strong.
- **8580**: much more linear and consistent, cutoff range wider at the top, resonance
  gentler. A tune tuned on one chip will sound too dark/thin or too sharp on the other:
  choose conservatively, or ship a flag (the PSID header has one, see `psid-format.md`).
- Volume ($D418 low nibble) also scales the filter output; changing it mid-note makes a
  click (6581 especially), which is how the 4-bit digi trick works.

## Sample playback through $D418 (digis)

Writing the 4-bit volume at 4-8 kHz plays 4-bit PCM. It is loud on the 6581 (the volume
bits leak a DC step to the output) and **very quiet on the 8580**, so it is a 6581 trick.
Cost model: `samples/s x cycles per sample`. Drive it from a CIA timer NMI (latch =
clock/rate - 1, so 8 kHz = 127 on NTSC, 122 on PAL) so the rate is independent of the
raster; an NMI with a nibble fetch and store costs about 40-50 cycles of the 1,022,727 a
second, so 4 kHz is roughly 15-20 % of the CPU and 8 kHz 30-40 % (estimate, **unverified**).
Also: the sample must be fetched without page-crossing stalls, the music IRQ and badlines
jitter the timing, and the filter/volume writes of the music player share `$D418`, so
the player must `ora` the volume in. The NMI also has to be masked against RESTORE (see
the `c64-demo-framework` skill). 8-bit-style digis (voices on test bit) exist; they are
out of scope here, see the references.

## Sources (cite, do not copy)

MOS 6581 SID datasheet (envelope table, register map, filter formula); C64 Programmer's
Reference Guide ch. 4 (waveforms); codebase64.org SID pages (ADSR bug, hard restart, combined
waveforms); c64-wiki.com "SID"; Bob Yannes' interviews for the chip's design.
