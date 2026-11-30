#!/bin/bash
# R36S (aarch64) build of bbtime with the handheld options (GLES2 renderer, extras menu). Same chroot as platform/ga36
# plus `dpkg --add-architecture arm64` and g++-aarch64-linux-gnu, lib{openal,freetype,gles2,egl,sdl3}-dev:arm64.
# Output: out/stage-r36s (PortMaster layout: ports/bbtime + the .sh entry). The runtime goes in libs.aarch64: the
# trixie loader + C/C++ runtime (the firmware's glibc is older), OpenAL / FreeType and ReKHCoM's R36S SDL3;
# EGL / GLES / GBM / DRM / ALSA come from the firmware.
set -euo pipefail
SRC=${1:-/mnt/d/01Claude/bugs/src}
R=/opt/trixie-ga36
OUT=${OUT:-/mnt/d/01Claude/bugs/out}
SDL3_ZIP=${SDL3_ZIP:-/mnt/d/01Claude/ReKHCoM/pruebas/r36s-v04/ReKHCoM-R36S-v0.4-pre-aarch64.zip}
mountpoint -q $R/proc || mount -t proc proc $R/proc
mkdir -p $R/src $R/out
mountpoint -q $R/src || mount --bind "$SRC" $R/src
mountpoint -q $R/out || { mkdir -p "$OUT"; mount --bind "$OUT" $R/out; }
rm -rf "$OUT/stage-r36s"
mkdir -p "$OUT/stage-r36s/ports/bbtime/libs.aarch64"
python3 - "$SDL3_ZIP" "$OUT/stage-r36s/ports/bbtime/libs.aarch64/libSDL3.so.0" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
open(sys.argv[2], 'wb').write(z.read('rekhcomr36s/libarm64/libSDL3.so.0'))
PY
chroot $R bash -euo pipefail -c '
B=/root/build-r36s
cmake -S /src -B $B -G Ninja -DCMAKE_TOOLCHAIN_FILE=/src/platform/r36s/toolchain-aarch64.cmake -DCMAKE_BUILD_TYPE=Release -DBBTIME_GA36=ON >/dev/null
ninja -C $B -j$(nproc) bbtime
P=/out/stage-r36s/ports/bbtime
mkdir -p $P/lit/Datas
cp $B/apps/bbtime/bbtime $P/ && aarch64-linux-gnu-strip $P/bbtime
cp /src/platform/r36s/settings-r36s.ini /src/platform/ga36/alsoft.conf $P/
cp "/src/platform/r36s/Bugs Bunny Perdido en el Tiempo.sh" /out/stage-r36s/ports/
echo "Copia aqui la carpeta del juego de PC (Bin, Bze, Track, Speeches)." > $P/lit/Datas/COPIA-AQUI-TU-JUEGO.txt
L=/usr/lib/aarch64-linux-gnu
skip="libEGL|libGLESv2|libGL\.|libgbm|libdrm|libasound|libX|libxcb|libwayland|libdecor|libpulse|libudev|libdbus|libSDL3"
todo="$(aarch64-linux-gnu-readelf -d $P/bbtime | sed -n "s/.*NEEDED.*\[\(.*\)\]/\1/p") libopenal.so.1"
seen=""
while [ -n "$todo" ]; do
  set -- $todo; lib=$1; shift; todo="$*"
  case " $seen " in *" $lib "*) continue ;; esac
  seen="$seen $lib"
  echo "$lib" | grep -qE "^($skip)" && continue
  f=$L/$lib; [ -e $f ] || f=/lib/aarch64-linux-gnu/$lib; [ -e $f ] || { echo "missing $lib"; continue; }
  cp -L $f $P/libs.aarch64/
  todo="$todo $(aarch64-linux-gnu-readelf -d $f | sed -n "s/.*NEEDED.*\[\(.*\)\]/\1/p")"
done
for s in libpthread.so.0 libdl.so.2 librt.so.1 libutil.so.1; do  # glibc stubs: firmware libs may still ask for them
  cp -L /lib/aarch64-linux-gnu/$s $P/libs.aarch64/ 2>/dev/null || cp -L $L/$s $P/libs.aarch64/ 2>/dev/null || true
done
cp -L /usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1 $P/libs.aarch64/ 2>/dev/null || cp -L /lib/ld-linux-aarch64.so.1 $P/libs.aarch64/
ls $P/libs.aarch64; file $P/bbtime; du -sh $P
'
