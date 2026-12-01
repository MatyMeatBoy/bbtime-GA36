#!/bin/bash
# Runs the PC build on the real GPU through WSLg (X11 window on the Windows desktop, Mesa d3d12 over /dev/dxg).
# usage: gpu.sh "GAME DIR" LEVEL FIDELITY FRAMES [env..]   (prints the BBTIME_PROFILE lines)
set -uo pipefail
GAME=$1; LEVEL=${2:-LS01}; FID=${3:-original}; FRAMES=${4:-600}; shift 4 || true
R=/opt/trixie-ga36
mkdir -p $R/data/lit/Datas $R/out $R/tmp/.X11-unix $R/mnt/wslg $R/usr/lib/wsl
mountpoint -q $R/data/lit/Datas || mount --bind -o ro "$GAME" $R/data/lit/Datas
mountpoint -q $R/out || mount --bind /mnt/d/01Claude/bugs/out $R/out
mountpoint -q $R/proc || mount -t proc proc $R/proc
mountpoint -q $R/tmp/.X11-unix || mount --bind /tmp/.X11-unix $R/tmp/.X11-unix
mountpoint -q $R/mnt/wslg || mount --bind /mnt/wslg $R/mnt/wslg
mountpoint -q $R/usr/lib/wsl || mount --bind /usr/lib/wsl $R/usr/lib/wsl
[ -e $R/dev/dxg ] || { touch $R/dev/dxg; mount --bind /dev/dxg $R/dev/dxg; }
mkdir -p $R/dev/dri; [ -e /dev/dri ] && { mountpoint -q $R/dev/dri || mount --bind /dev/dri $R/dev/dri; }
chroot $R env LEVEL="$LEVEL" FID="$FID" FRAMES="$FRAMES" "$@" bash -c '
export HOME=/tmp/pchome XDG_CONFIG_HOME=/tmp/pchome/config XDG_DATA_HOME=/tmp/pchome/data
mkdir -p $XDG_CONFIG_HOME/bbtime
printf "lit_language = 3\nfullscreen = false\nvsync = false\nmsaa = 0\n" > $XDG_CONFIG_HOME/bbtime/settings.ini
export SDL_VIDEODRIVER=${VIDEO:-x11} DISPLAY=:0 WAYLAND_DISPLAY=wayland-0 XDG_RUNTIME_DIR=/mnt/wslg/runtime-dir SDL_AUDIODRIVER=dummy GALLIUM_DRIVER=d3d12 BBTIME_PROFILE=1
export LD_LIBRARY_PATH=/opt/sdl3-amd64/lib:/usr/lib/wsl/lib
/root/build-pc/apps/bbtime/bbtime --data /data --game lit --fidelity $FID --width 1280 --height 960 --mute \
  --frames $FRAMES --screenshot /out/qemu/gpu_${LEVEL}_${FID}.png --level $LEVEL 2>&1 | grep -E "^prof|gl3|OpenGL|bbtime 0|rror|screenshot" | tail -8
'
