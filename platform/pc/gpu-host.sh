#!/bin/bash
# Runs the PC build (made in the trixie chroot) on the WSL host itself, so it reaches the real GPU through WSLg's Mesa
# d3d12 driver: the trixie loader / glibc / libstdc++ first, then the host's GL stack, then the rest of trixie.
# usage: gpu-host.sh "GAME DIR" LEVEL FIDELITY FRAMES [VAR=value ...]
set -uo pipefail
GAME=$1; LEVEL=${2:-LS01}; FID=${3:-original}; FRAMES=${4:-600}; shift 4 || true
for kv in "$@"; do export "$kv"; done
R=/opt/trixie-ga36
C=/tmp/bbtime-trixie-core
mkdir -p $C
for l in libc.so.6 libm.so.6 libstdc++.so.6 libgcc_s.so.1 libmvec.so.1; do ln -sf $R/lib/x86_64-linux-gnu/$l $C/$l 2>/dev/null || ln -sf $R/usr/lib/x86_64-linux-gnu/$l $C/$l; done
export HOME=/tmp/pchome XDG_CONFIG_HOME=/tmp/pchome/config XDG_DATA_HOME=/tmp/pchome/data
mkdir -p $XDG_CONFIG_HOME/bbtime /tmp/bbdata/lit
[ -e /tmp/bbdata/lit/Datas ] || ln -s "$GAME" /tmp/bbdata/lit/Datas
printf "lit_language = 3\nfullscreen = false\nvsync = false\nmsaa = 0\n" > $XDG_CONFIG_HOME/bbtime/settings.ini
export SDL_VIDEODRIVER=${VIDEO:-x11} SDL_AUDIODRIVER=dummy BBTIME_PROFILE=1 GALLIUM_DRIVER=${GALLIUM_DRIVER:-d3d12}
libs="$C:$R/opt/sdl3-amd64/lib:/usr/lib/wsl/lib:/usr/lib/x86_64-linux-gnu:$R/usr/lib/x86_64-linux-gnu:$R/lib/x86_64-linux-gnu"
$R/lib64/ld-linux-x86-64.so.2 --library-path "$libs" $R/root/build-pc/apps/bbtime/bbtime --data /tmp/bbdata --game lit \
  --fidelity $FID --width 1280 --height 960 --mute --frames $FRAMES --screenshot /mnt/d/01Claude/bugs/out/qemu/gpu_${LEVEL}_${FID}.png \
  --level $LEVEL 2>&1 | grep -E "^prof|gl3|bbtime 0|rror|screenshot|cannot" | tail -${TAILN:-8}
