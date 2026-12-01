#!/bin/bash
# CPU profile of the PC build in the chroot (offscreen SDL, Mesa llvmpipe GL: GPU numbers are not meaningful, the
# CPU phases are: tick, pose, actors upload, sort, zone walk). usage: prof.sh "GAME DIR" LEVEL FIDELITY FRAMES [env..]
set -uo pipefail
GAME=$1; LEVEL=${2:-LS01}; FID=${3:-original}; FRAMES=${4:-300}; shift 4 || true
R=/opt/trixie-ga36
mkdir -p $R/data/lit/Datas $R/out
mountpoint -q $R/data/lit/Datas || mount --bind -o ro "$GAME" $R/data/lit/Datas
mountpoint -q $R/out || mount --bind /mnt/d/01Claude/bugs/out $R/out
mountpoint -q $R/proc || mount -t proc proc $R/proc
chroot $R env LEVEL="$LEVEL" FID="$FID" FRAMES="$FRAMES" "$@" bash -c '
export HOME=/tmp/pchome XDG_CONFIG_HOME=/tmp/pchome/config XDG_DATA_HOME=/tmp/pchome/data
mkdir -p $XDG_CONFIG_HOME/bbtime
printf "lit_language = 3\nfullscreen = false\nvsync = false\nmsaa = 0\n" > $XDG_CONFIG_HOME/bbtime/settings.ini
export SDL_VIDEODRIVER=offscreen SDL_AUDIODRIVER=dummy ALSOFT_DRIVERS=null LIBGL_ALWAYS_SOFTWARE=1 EGL_PLATFORM=surfaceless
export LD_LIBRARY_PATH=/opt/sdl3-amd64/lib BBTIME_PROFILE=1
/root/build-pc/apps/bbtime/bbtime --data /data --game lit --fidelity $FID --width 640 --height 480 --mute \
  --frames $FRAMES --screenshot /out/qemu/pc_${LEVEL}_${FID}.png --level $LEVEL 2>&1 | grep -E "^prof|gles|gl3|scene|rror|screenshot" | tail -6
'
