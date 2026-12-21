# SID frequency tables: NTSC and PAL

The SID's oscillator is a 24-bit phase accumulator clocked by the CPU clock (phi2); the
16-bit FREQ register is added to it every cycle, and the output frequency is

```
Fout = FREQ * clock / 16777216          (2^24)
FREQ = round(Fout * 16777216 / clock)
```

| | CPU clock | per 100 Hz of tone |
|---|---|---|
| NTSC (6567/6510) | **1022727 Hz** (14.318181 MHz / 14) | FREQ += 16.40 |
| PAL (6569) | **985248 Hz** (17.734475 MHz / 18) | FREQ += 17.03 |

The **same FREQ value plays a different pitch on the two machines** (NTSC is 3.8 % higher
for equal FREQ). A tune whose tables were built for PAL is ~65 cents sharp on NTSC; fix it by
using the NTSC table, not by transposing. A PAL tune's *tempo* is a separate problem (see
`player-design.md`).

## Generating and verifying

`scripts/gen_freq_tables.py` (stdlib Python) computes everything on this page:

```sh
python3 scripts/gen_freq_tables.py            # this markdown table
python3 scripts/gen_freq_tables.py --kickass  # .byte lo/hi tables for both clocks
python3 scripts/gen_freq_tables.py --check    # round trip: FREQ -> Hz -> cents error, range check
python3 scripts/gen_freq_tables.py --compare dump.bin --clock ntsc   # compare bytes from a program
```
`--check` result: worst error 1.58 cents (NTSC), 2.75 cents (PAL; at C0 where one FREQ
step is large), all values fit 16 bits. `templates/sid_player.asm` builds the same tables
at assembly time with a KickAssembler function, and the tables in RAM after start-up were
compared with this script in VICE on both clocks: identical.

**Range:** C0 (16.35 Hz) to A#7 (3729 Hz). B7 on the PAL clock needs 67280, which does not
fit in 16 bits, so every table here stops at A#7 (the SID can go higher only by lowering
the note: the register saturates at $FFFF = 3848 Hz PAL / 3995 Hz NTSC).

Note 0 = C0, A4 = note 57 = 440 Hz. In the player, `n(octave, semitone)` is `octave*12+semitone`.

## Table (decimal and hex FREQ)

| Note | Hz | NTSC dec | NTSC hex | PAL dec | PAL hex |
|---|---|---|---|---|---|
| C0 | 16.35 | 268 | $010C | 278 | $0116 |
| C#0 | 17.32 | 284 | $011C | 295 | $0127 |
| D0 | 18.35 | 301 | $012D | 313 | $0139 |
| D#0 | 19.45 | 319 | $013F | 331 | $014B |
| E0 | 20.60 | 338 | $0152 | 351 | $015F |
| F0 | 21.83 | 358 | $0166 | 372 | $0174 |
| F#0 | 23.12 | 379 | $017B | 394 | $018A |
| G0 | 24.50 | 402 | $0192 | 417 | $01A1 |
| G#0 | 25.96 | 426 | $01AA | 442 | $01BA |
| A0 | 27.50 | 451 | $01C3 | 468 | $01D4 |
| A#0 | 29.14 | 478 | $01DE | 496 | $01F0 |
| B0 | 30.87 | 506 | $01FA | 526 | $020E |
| C1 | 32.70 | 536 | $0218 | 557 | $022D |
| C#1 | 34.65 | 568 | $0238 | 590 | $024E |
| D1 | 36.71 | 602 | $025A | 625 | $0271 |
| D#1 | 38.89 | 638 | $027E | 662 | $0296 |
| E1 | 41.20 | 676 | $02A4 | 702 | $02BE |
| F1 | 43.65 | 716 | $02CC | 743 | $02E7 |
| F#1 | 46.25 | 759 | $02F7 | 788 | $0314 |
| G1 | 49.00 | 804 | $0324 | 834 | $0342 |
| G#1 | 51.91 | 852 | $0354 | 884 | $0374 |
| A1 | 55.00 | 902 | $0386 | 937 | $03A9 |
| A#1 | 58.27 | 956 | $03BC | 992 | $03E0 |
| B1 | 61.74 | 1013 | $03F5 | 1051 | $041B |
| C2 | 65.41 | 1073 | $0431 | 1114 | $045A |
| C#2 | 69.30 | 1137 | $0471 | 1180 | $049C |
| D2 | 73.42 | 1204 | $04B4 | 1250 | $04E2 |
| D#2 | 77.78 | 1276 | $04FC | 1325 | $052D |
| E2 | 82.41 | 1352 | $0548 | 1403 | $057B |
| F2 | 87.31 | 1432 | $0598 | 1487 | $05CF |
| F#2 | 92.50 | 1517 | $05ED | 1575 | $0627 |
| G2 | 98.00 | 1608 | $0648 | 1669 | $0685 |
| G#2 | 103.83 | 1703 | $06A7 | 1768 | $06E8 |
| A2 | 110.00 | 1804 | $070C | 1873 | $0751 |
| A#2 | 116.54 | 1912 | $0778 | 1985 | $07C1 |
| B2 | 123.47 | 2025 | $07E9 | 2103 | $0837 |
| C3 | 130.81 | 2146 | $0862 | 2228 | $08B4 |
| C#3 | 138.59 | 2274 | $08E2 | 2360 | $0938 |
| D3 | 146.83 | 2409 | $0969 | 2500 | $09C4 |
| D#3 | 155.56 | 2552 | $09F8 | 2649 | $0A59 |
| E3 | 164.81 | 2704 | $0A90 | 2807 | $0AF7 |
| F3 | 174.61 | 2864 | $0B30 | 2973 | $0B9D |
| F#3 | 185.00 | 3035 | $0BDB | 3150 | $0C4E |
| G3 | 196.00 | 3215 | $0C8F | 3338 | $0D0A |
| G#3 | 207.65 | 3406 | $0D4E | 3536 | $0DD0 |
| A3 | 220.00 | 3609 | $0E19 | 3746 | $0EA2 |
| A#3 | 233.08 | 3824 | $0EF0 | 3969 | $0F81 |
| B3 | 246.94 | 4051 | $0FD3 | 4205 | $106D |
| C4 | 261.63 | 4292 | $10C4 | 4455 | $1167 |
| C#4 | 277.18 | 4547 | $11C3 | 4720 | $1270 |
| D4 | 293.66 | 4817 | $12D1 | 5001 | $1389 |
| D#4 | 311.13 | 5104 | $13F0 | 5298 | $14B2 |
| E4 | 329.63 | 5407 | $151F | 5613 | $15ED |
| F4 | 349.23 | 5729 | $1661 | 5947 | $173B |
| F#4 | 369.99 | 6070 | $17B6 | 6300 | $189C |
| G4 | 392.00 | 6430 | $191E | 6675 | $1A13 |
| G#4 | 415.30 | 6813 | $1A9D | 7072 | $1BA0 |
| A4 | 440.00 | 7218 | $1C32 | 7493 | $1D45 |
| A#4 | 466.16 | 7647 | $1DDF | 7938 | $1F02 |
| B4 | 493.88 | 8102 | $1FA6 | 8410 | $20DA |
| C5 | 523.25 | 8584 | $2188 | 8910 | $22CE |
| C#5 | 554.37 | 9094 | $2386 | 9440 | $24E0 |
| D5 | 587.33 | 9635 | $25A3 | 10001 | $2711 |
| D#5 | 622.25 | 10208 | $27E0 | 10596 | $2964 |
| E5 | 659.26 | 10815 | $2A3F | 11226 | $2BDA |
| F5 | 698.46 | 11458 | $2CC2 | 11894 | $2E76 |
| F#5 | 739.99 | 12139 | $2F6B | 12601 | $3139 |
| G5 | 783.99 | 12861 | $323D | 13350 | $3426 |
| G#5 | 830.61 | 13626 | $353A | 14144 | $3740 |
| A5 | 880.00 | 14436 | $3864 | 14985 | $3A89 |
| A#5 | 932.33 | 15294 | $3BBE | 15876 | $3E04 |
| B5 | 987.77 | 16204 | $3F4C | 16820 | $41B4 |
| C6 | 1046.50 | 17167 | $430F | 17820 | $459C |
| C#6 | 1108.73 | 18188 | $470C | 18880 | $49C0 |
| D6 | 1174.66 | 19270 | $4B46 | 20003 | $4E23 |
| D#6 | 1244.51 | 20415 | $4FBF | 21192 | $52C8 |
| E6 | 1318.51 | 21629 | $547D | 22452 | $57B4 |
| F6 | 1396.91 | 22916 | $5984 | 23787 | $5CEB |
| F#6 | 1479.98 | 24278 | $5ED6 | 25202 | $6272 |
| G6 | 1567.98 | 25722 | $647A | 26700 | $684C |
| G#6 | 1661.22 | 27251 | $6A73 | 28288 | $6E80 |
| A6 | 1760.00 | 28872 | $70C8 | 29970 | $7512 |
| A#6 | 1864.66 | 30589 | $777D | 31752 | $7C08 |
| B6 | 1975.53 | 32407 | $7E97 | 33640 | $8368 |
| C7 | 2093.00 | 34334 | $861E | 35641 | $8B39 |
| C#7 | 2217.46 | 36376 | $8E18 | 37760 | $9380 |
| D7 | 2349.32 | 38539 | $968B | 40005 | $9C45 |
| D#7 | 2489.02 | 40831 | $9F7F | 42384 | $A590 |
| E7 | 2637.02 | 43259 | $A8FB | 44904 | $AF68 |
| F7 | 2793.83 | 45831 | $B307 | 47574 | $B9D6 |
| F#7 | 2959.96 | 48556 | $BDAC | 50403 | $C4E3 |
| G7 | 3135.96 | 51444 | $C8F4 | 53401 | $D099 |
| G#7 | 3322.44 | 54503 | $D4E7 | 56576 | $DD00 |
| A7 | 3520.00 | 57743 | $E18F | 59940 | $EA24 |
| A#7 | 3729.31 | 61177 | $EEF9 | 63504 | $F810 |

