#!/bin/bash
# Cross-builds bbtime for the GA36-MB (ARMv7 hard-float, Cortex-A7 + NEON) inside the Debian trixie chroot made by
# setup-chroot.sh, and stages the port folder (binary + private loader/libraries).
# Run from WSL as root:  bash platform/ga36/build.sh [/mnt/d/01Claude/bugs/src]
set -euo pipefail
SRC=${1:-/mnt/d/01Claude/bugs/src}
R=/opt/trixie-ga36
OUT=${OUT:-/mnt/d/01Claude/bugs/out}
mountpoint -q $R/proc || mount -t proc proc $R/proc
# SDL 3.4 (the engine uses 3.4 API such as SDL_SavePNG; trixie ships 3.2): ReKHCoM's armhf build with KMSDRM, ALSA and
# OpenGL ES, SDL_DIR overrides.
SDL_DIR=${SDL_DIR:-/mnt/d/01Claude/ReKHCoM/linux/armhf/sdl}
[ -d $R/opt/sdl3 ] || cp -a "$SDL_DIR" $R/opt/sdl3
mkdir -p $R/src $R/out
mountpoint -q $R/src || mount --bind "$SRC" $R/src
mountpoint -q $R/out || { mkdir -p "$OUT"; mount --bind "$OUT" $R/out; }
chroot $R bash -euo pipefail -c '
JOBS=$(nproc)
B=/root/build-ga36
cmake -S /src -B $B -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE=/src/platform/ga36/toolchain-armhf.cmake \
  -DCMAKE_BUILD_TYPE=Release -DBBTIME_GA36=ON -DSDL3_DIR=/opt/sdl3/lib/cmake/SDL3
ninja -C $B -j$JOBS bbtime
file $B/apps/bbtime/bbtime
P=/out/stage/ports/bbtime
rm -rf /out/stage && mkdir -p $P/libarmhf $P/lit/Datas $P/user /out/stage/.local/share/applications
cp $B/apps/bbtime/bbtime $P/
arm-linux-gnueabihf-strip $P/bbtime
cp /src/platform/ga36/launch.sh /src/platform/ga36/settings-ga36.ini /src/platform/ga36/alsoft.conf $P/
cp /src/platform/ga36/bbtime.puppy /out/stage/.local/share/applications/
printf "Copia aqui tu juego de PC: las carpetas Bin, Bze, Track y Speeches (Datas = carpeta del juego instalado).\n" > $P/lit/Datas/COPIA-AQUI-TU-JUEGO.txt
# Private runtime: every non-firmware library bbtime needs (EGL/GLES/GBM/DRM come from the
# firmware: Mesa Lima). SDL3 is the one from this sysroot unless platform/ga36/libSDL3.so.0 overrides it.
L=/usr/lib/arm-linux-gnueabihf
need() { arm-linux-gnueabihf-readelf -d "$1" | sed -n "s/.*NEEDED.*\[\(.*\)\]/\1/p"; }
firmware="libEGL.so.1 libGLESv2.so.2 libgbm.so.1 libdrm.so.2 libasound.so.2 ld-linux-armhf.so.3"
queue=$(need $P/bbtime); seen=""
while [ -n "$queue" ]; do
  set -- $queue; lib=$1; shift; queue="$*"
  case " $seen $firmware " in *" $lib "*) continue ;; esac
  seen="$seen $lib"
  f=$(ls /opt/sdl3/lib/$lib $L/$lib /usr/arm-linux-gnueabihf/lib/$lib 2>/dev/null | head -n 1 || true)
  [ -z "$f" ] && { echo "missing $lib"; continue; }
  cp -L "$f" $P/libarmhf/
  queue="$queue $(need "$f")"
done
# goodluckOS 0.1 already has glibc 2.43, libstdc++ (GCC 15), SDL 3.4.12, FreeType: everything but OpenAL Soft is only a
# fallback behind the firmware copy (launch.sh library order).
mkdir -p $P/libarmhf/compat
for f in $P/libarmhf/*.so*; do case $(basename $f) in libopenal.so.1) ;; libc.so.6|libm.so.6) rm -f $f ;; *) mv $f $P/libarmhf/compat/ ;; esac; done
cp -L /opt/sdl3/lib/libSDL3.so.0 $P/libarmhf/compat/
E="/out/stage/.local/clondiclon/ports/Bugs Bunny Perdido en el Tiempo.sh"
mkdir -p "$(dirname "$E")"
printf "#!/bin/sh
exec /bin/sh /home/player/ports/bbtime/launch.sh
" > "$E"
chmod +x "$E" $P/launch.sh $P/bbtime
ls -la $P/libarmhf/compat
ls -la $P/libarmhf
du -sh $P
'
