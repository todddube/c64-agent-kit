#!/usr/bin/env python3
"""Generate and verify SID frequency tables for the NTSC and PAL clocks.

    Fn = round(f * 16777216 / clock)        (16-bit, must be <= 65535)
    f  = 440 * 2**((note - 57) / 12)        (equal temperament, A4 = 440 Hz, note 0 = C0)

Usage:
    gen_freq_tables.py                 markdown note tables for both clocks (stdout)
    gen_freq_tables.py --kickass       KickAssembler .byte tables (lo, hi) for both clocks
    gen_freq_tables.py --check         verify the maths (round-trip error, range) and exit 1 on failure
    gen_freq_tables.py --compare FILE  FILE = raw bytes: NOTES lo + NOTES hi of one table, compare with --clock
    --clock ntsc|pal                   used by --compare (default ntsc)
Stdlib only.
"""
import math
import sys

CLOCKS = {"ntsc": 1022727, "pal": 985248}   # CPU clock in Hz
NOTES = 95                                  # C0..A#7 (B7 overflows 16 bits on the PAL clock)
NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def hz(note):
    return 440.0 * 2 ** ((note - 57) / 12)


def reg(note, clock):
    return round(hz(note) * 16777216 / clock)


def table(clock):
    return [reg(n, CLOCKS[clock]) for n in range(NOTES)]


def name(n):
    return f"{NAMES[n % 12]}{n // 12}"


def check():
    ok = True
    for c, clk in CLOCKS.items():
        t = table(c)
        worst = 0.0
        for n, v in enumerate(t):
            if not 0 < v <= 0xFFFF:
                print(f"FAIL {c} {name(n)}: {v} out of 16-bit range")
                ok = False
                continue
            back = v * clk / 16777216                      # frequency the SID really makes
            cents = abs(1200 * math.log2(back / hz(n)))
            worst = max(worst, cents)
            # the frequency of a register value is quantised: one step is this many cents
            if cents > 1200 * math.log2(1 + 0.5 / (v - 0.5)) + 1e-9:
                print(f"FAIL {c} {name(n)}: {cents:.3f} cents off")
                ok = False
        print(f"{c.upper()}: clock {clk} Hz, C0={t[0]} .. {name(NOTES-1)}={t[-1]}, worst error {worst:.2f} cents")
    # A4 anchors, computed independently from the formula in the SID datasheet
    for c, clk in CLOCKS.items():
        a4 = round(440 * 16777216 / clk)
        if table(c)[57] != a4:
            print(f"FAIL {c} A4"); ok = False
    print("OK" if ok else "FAILED")
    return ok


def markdown():
    print("| Note | Hz | NTSC dec | NTSC hex | PAL dec | PAL hex |\n|---|---|---|---|---|---|")
    tn, tp = table("ntsc"), table("pal")
    for n in range(NOTES):
        print(f"| {name(n)} | {hz(n):.2f} | {tn[n]} | ${tn[n]:04X} | {tp[n]} | ${tp[n]:04X} |")


def kickass():
    for c in ("ntsc", "pal"):
        t = table(c)
        for part, f in (("lo", lambda v: v & 255), ("hi", lambda v: v >> 8)):
            print(f"freq_{c}_{part}:")
            for i in range(0, NOTES, 12):
                print("    .byte " + ", ".join(f"${f(v):02x}" for v in t[i:i + 12]) + f"   // {name(i)}-{name(i + 11)}")


def compare(path, clock):
    data = open(path, "rb").read()
    t = table(clock)
    got = [data[i] | data[NOTES + i] << 8 for i in range(NOTES)]
    bad = [(name(i), got[i], t[i]) for i in range(NOTES) if got[i] != t[i]]
    print("MATCH" if not bad else f"MISMATCH {bad[:5]}")
    return not bad


if __name__ == "__main__":
    a = sys.argv[1:]
    clock = a[a.index("--clock") + 1] if "--clock" in a else "ntsc"
    if "--check" in a:
        sys.exit(0 if check() else 1)
    elif "--compare" in a:
        sys.exit(0 if compare(a[a.index("--compare") + 1], clock) else 1)
    elif "--kickass" in a:
        kickass()
    else:
        markdown()
