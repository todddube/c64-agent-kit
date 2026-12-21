#!/usr/bin/env bash
# build_release.sh - source -> crunched, self-starting .prg -> autostarting .d64
#
#   build_release.sh SRC.asm [NAME]      e.g. build_release.sh scroll_and_flip.asm scrollflip
#
# Needs: python3 and the c64-toolchain skill's c64.py (set C64PY to its path, or put
# it beside this skill), exomizer and c1541. Run `c64.py doctor` to see where they are;
# if they are not on PATH, export C64_EXOMIZER / C64_C1541 (the names c64.py reads).
# Output: dist/NAME.prg (crunched, SYS-autostart) and dist/NAME.d64
set -euo pipefail

SRC=${1:?usage: build_release.sh SRC.asm [NAME]}
NAME=${2:-$(basename "$SRC" .asm)}
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
C64PY=${C64PY:-$HERE/../../c64-toolchain/scripts/c64.py}
EXO=${C64_EXOMIZER:-$(command -v exomizer || true)}
C1541=${C64_C1541:-$(command -v c1541 || true)}
[ -f "$C64PY" ] || { echo "set C64PY to c64.py (c64-toolchain skill)"; exit 1; }
[ -x "$EXO" ]   || { echo "exomizer not found: run c64.py doctor"; exit 1; }
[ -x "$C1541" ] || { echo "c1541 not found: run c64.py doctor"; exit 1; }

OUT=dist; BIN=$OUT/build
mkdir -p "$BIN"
python3 "$C64PY" build "$SRC" --odir "$BIN"
RAW=$BIN/$(basename "$SRC" .asm).prg

# 'sys' finds the SYS line in the BASIC stub (BasicUpstart2) and generates a
# self-decrunching program with the same stub, so LOAD"*",8,1 + RUN still works.
"$EXO" sfx sys -n -o "$OUT/$NAME.prg" "$RAW"     # -n: no border-flash effect
ls -l "$RAW" "$OUT/$NAME.prg"

# Disk: title,id; the program is the FIRST file so LOAD"*",8 and autostart find it.
rm -f "$OUT/$NAME.d64"
"$C1541" -format "$NAME,01" d64 "$OUT/$NAME.d64" -write "$OUT/$NAME.prg" "$NAME" >/dev/null
"$C1541" "$OUT/$NAME.d64" -list
echo "test:  python3 $C64PY shot $OUT/$NAME.d64 --seconds 2 --out /tmp/$NAME.png"
