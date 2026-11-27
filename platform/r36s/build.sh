#!/bin/bash
# R36S (aarch64) build of bbtime with the GA36 handheld options (GLES2 renderer, Original Fidelity). Same chroot as
# platform/ga36 plus `dpkg --add-architecture arm64` and g++-aarch64-linux-gnu, lib{openal,freetype,ssl,gles,egl,sdl3}-dev:arm64.
# Output: out/stage-r36s/ports/bbtime (PortMaster layout: libs.aarch64/). NOT TESTED ON HARDWARE YET.
set -euo pipefail
SRC=${1:-/mnt/d/01Claude/bugs/src}
R=/opt/trixie-ga36
OUT=${OUT:-/mnt/d/01Claude/bugs/out}
mountpoint -q $R/proc || mount -t proc proc $R/proc
mkdir -p $R/src $R/out
mountpoint -q $R/src || mount --bind "$SRC" $R/src
mountpoint -q $R/out || { mkdir -p "$OUT"; mount --bind "$OUT" $R/out; }
chroot $R bash -euo pipefail -c '
B=/root/build-r36s
cmake -S /src -B $B -G Ninja -DCMAKE_TOOLCHAIN_FILE=/src/platform/r36s/toolchain-aarch64.cmake -DCMAKE_BUILD_TYPE=Release -DBBTIME_GA36=ON
ninja -C $B -j$(nproc) bbtime
P=/out/stage-r36s/ports/bbtime
rm -rf /out/stage-r36s && mkdir -p $P/libs.aarch64 $P/lit/Datas
cp $B/apps/bbtime/bbtime $P/ && aarch64-linux-gnu-strip $P/bbtime
cp /src/platform/ga36/settings-ga36.ini /src/platform/ga36/alsoft.conf $P/
cp "/src/platform/r36s/Bugs Bunny Perdido en el Tiempo.sh" /out/stage-r36s/ports/
L=/usr/lib/aarch64-linux-gnu
for lib in libopenal.so.1 libSDL3.so.0 libstdc++.so.6; do cp -L $L/$lib $P/libs.aarch64/ 2>/dev/null || true; done
file $P/bbtime; du -sh $P
'
