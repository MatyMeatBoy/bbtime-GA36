#!/bin/bash
# Builds the desktop (PC, Linux x86_64) bbtime inside the Debian trixie chroot made for the handhelds (amd64 g++-14,
# CMake, Vulkan, Qt 6 from apt; SDL 3.4 = ReKHCoM's amd64 build, SDL_DIR overrides). Profiling / optimisation work
# for the PC version; run from WSL as root:  bash platform/pc/build.sh [/mnt/d/01Claude/bugs/src] [target]
set -euo pipefail
SRC=${1:-/mnt/d/01Claude/bugs/src}
TARGET=${2:-bbtime}
R=/opt/trixie-ga36
SDL_DIR=${SDL_DIR:-/mnt/d/01Claude/ReKHCoM/linux/amd64/sdl}
mountpoint -q $R/proc || mount -t proc proc $R/proc
[ -d $R/opt/sdl3-amd64 ] || cp -a "$SDL_DIR" $R/opt/sdl3-amd64
mkdir -p $R/src
mountpoint -q $R/src || mount --bind "$SRC" $R/src
chroot $R env TARGET="$TARGET" bash -euo pipefail -c '
B=/root/build-pc
cmake -S /src -B $B -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo -DCMAKE_C_COMPILER=gcc-14 -DCMAKE_CXX_COMPILER=g++-14 \
  -DSDL3_DIR=/opt/sdl3-amd64/lib/cmake/SDL3 > /tmp/cmake-pc.log 2>&1 || { tail -30 /tmp/cmake-pc.log; exit 1; }
ninja -C $B -j$(nproc) $TARGET
file $B/apps/bbtime/bbtime
'
