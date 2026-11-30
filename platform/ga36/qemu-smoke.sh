#!/bin/bash
# QEMU user-mode smoke test of the GA36 build (WSL root): ARMv7 binary, Mesa llvmpipe GLES2 through SDL's offscreen
# EGL driver, the player's own LiT install read-only as lit/Datas. Writes screenshots to $OUT/qemu/.
# usage: qemu-smoke.sh "/mnt/d/.../Bugs Bunny Perdido en el Tiempo" [level] [frames]
set -uo pipefail
GAME=$1; LEVEL=${2:-L01A}; FRAMES=${3:-60}
R=/opt/trixie-ga36
OUT=${OUT:-/mnt/d/01Claude/bugs/out}
mkdir -p $R/data/lit/Datas $OUT/qemu
mountpoint -q $R/data/lit/Datas || mount --bind -o ro "$GAME" $R/data/lit/Datas
mountpoint -q $R/out || mount --bind "$OUT" $R/out
mountpoint -q $R/proc || mount -t proc proc $R/proc
chroot $R env LEVEL="$LEVEL" FRAMES="$FRAMES" AUTOPLAY="${AUTOPLAY:-}" PROF="${PROF:-}" EXTRA="${EXTRA:-}" TAILN="${TAILN:-}" TAG="${TAG:-}" bash -c '
export HOME=/tmp/qhome XDG_CONFIG_HOME=/tmp/qhome/config XDG_DATA_HOME=/tmp/qhome/data
mkdir -p $XDG_CONFIG_HOME/bbtime; cp /src/platform/ga36/settings-ga36.ini $XDG_CONFIG_HOME/bbtime/settings.ini
sed -i "s/^lit_language = .*/lit_language = 3/; s/^fullscreen = .*/fullscreen = false/" $XDG_CONFIG_HOME/bbtime/settings.ini
export SDL_VIDEODRIVER=offscreen SDL_AUDIODRIVER=dummy ALSOFT_DRIVERS=null LIBGL_ALWAYS_SOFTWARE=1 EGL_PLATFORM=surfaceless
B=/root/build-ga36/apps/bbtime/bbtime
args="--data /data --game lit --fidelity original --width 640 --height 480 --mute --frames $FRAMES"
[ -n "${AUTOPLAY:-}" ] && args="$args --autoplay $AUTOPLAY"
[ "$LEVEL" = menu ] && args="$args --menu" || args="$args --level $LEVEL"
[ -n "${PROF:-}" ] && export BBTIME_PROFILE=1; [ -n "${EXTRA:-}" ] && export $EXTRA; time qemu-arm -L / -E LD_LIBRARY_PATH=/opt/sdl3/lib $B $args --screenshot /out/qemu/$LEVEL${TAG:-}.png 2>&1 | grep -v "^hitch" | tail -${TAILN:-30}
'
