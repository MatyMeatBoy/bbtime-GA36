#!/bin/bash
# Test bundle for USBdiag: staged port + a small slice of the player's own data (title, L01A, LS01, Spanish banks).
set -euo pipefail
GAME=$1; OUT=${OUT:-/mnt/d/01Claude/bugs/out}
T=$(mktemp -d); P=$T/bbtime-test
cp -a $OUT/stage/ports/bbtime $P
D=$P/lit/Datas; rm -f $D/*.txt; mkdir -p $D/Bin $D/Bze $D/Track $D/Speeches
cp "$GAME"/Bin/{bugs.exe,config.pc,bugs.ini} $D/Bin/
cd "$GAME/Bze"; for f in *; do case "${f,,}" in title*|loading*|l01a*|ls01*|l_*_3.bze|l_*_0.bze) cp "$f" $D/Bze/ ;; esac; done
cp "$GAME"/Track/TRACK{2,3,4,5,6}.xa $D/Track/; cp "$GAME"/Speeches/speech03.xa $D/Speeches/
cd $T && tar cf $OUT/bbtime-test.tar bbtime-test && du -sh $OUT/bbtime-test.tar && rm -rf $T
