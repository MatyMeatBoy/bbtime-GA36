#!/bin/sh
# Bugs Bunny: Lost in Time (bbtime) on the GA36-MB (goodluckOS / ClonDiClon). Installed in HOME/ports/bbtime.
# Your own game: copy the PC install (the folder with Bin/, Bze/, Track/, Speeches/) to ports/bbtime/lit/Datas/.
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$here" || exit 1

# Everything the game writes stays inside the port: settings, saves, logs.
export XDG_CONFIG_HOME="$here/user/config"
export XDG_DATA_HOME="$here/user/data"
export XDG_STATE_HOME="$here/user/state"
export XDG_CACHE_HOME="/tmp/bbtime-cache"
mkdir -p "$XDG_CONFIG_HOME/bbtime" "$XDG_DATA_HOME/bbtime" "$XDG_STATE_HOME"
log="$here/user/last-run.log"
if [ "${BBTIME_CONSOLE:-0}" != 1 ]; then
    exec >"$log" 2>&1
fi
echo "bbtime GA36 launch $(date 2>/dev/null) pid $$"
cat /proc/loadavg 2>/dev/null

datas=""
for d in "$here/lit/Datas" "$here/lit/datas" "$here/lit/DATAS"; do
    [ -d "$d" ] && datas="$d" && break
done
if [ -z "$datas" ]; then
    echo "Falta el juego: copia la carpeta del juego de PC (Bin, Bze, Track, Speeches) a $here/lit/Datas"
    exit 5
fi

# First run: Original Fidelity at the panel's native 640x480 (the PC game's own resolution), language from the
# install's config.pc (+0x08: 0 EN ... 3 ES).
ini="$XDG_CONFIG_HOME/bbtime/settings.ini"
if [ ! -f "$ini" ]; then
    cp "$here/settings-ga36.ini" "$ini"
    cfg=$(ls "$datas"/[Bb][Ii][Nn]/[Cc][Oo][Nn][Ff][Ii][Gg].[Pp][Cc] 2>/dev/null | head -n 1)
    if [ -n "$cfg" ]; then
        lang=$(od -An -tu1 -j8 -N1 "$cfg" 2>/dev/null | tr -d ' ')
        case "$lang" in [0-5]) sed -i "s/^lit_language = .*/lit_language = $lang/" "$ini" ;; esac
    fi
    echo "settings.ini creado (lit_language=${lang:-0})"
fi
# The original saves next to bugs.exe are imported once (bbtime keeps its own copy in user/data/bbtime/saves/lit).
import=""
if [ ! -d "$XDG_DATA_HOME/bbtime/saves/lit" ] && ls "$datas"/[Bb][Ii][Nn]/[Ss]avegame*.dat >/dev/null 2>&1; then
    import="--import-saves $datas"
fi

# Firmware gamepad mapping (appd may skip login profiles).
if [ -z "${SDL_GAMECONTROLLERCONFIG:-}" ] && [ -r /etc/profile.d/sdl_controller.sh ]; then
    . /etc/profile.d/sdl_controller.sh
fi
export SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-kmsdrm}"
export SDL_AUDIODRIVER="${SDL_AUDIODRIVER:-alsa}"
export ALSOFT_DRIVERS="${ALSOFT_DRIVERS:-alsa}"   # OpenAL Soft straight to ALSA (no PulseAudio / PipeWire probing)
export ALSOFT_CONF="$here/alsoft.conf"
export BBTIME_DATA="$here"                        # <data root>/lit = this port's lit/ (Datas/ inside)

# fbcon must not draw over the game.
printf '\033[?25l' >/dev/tty1 2>/dev/null || true

# Private loader and libraries only for this process (exporting LD_LIBRARY_PATH breaks firmware tools such as dmesg).
# libarmhf first (glibc/libstdc++ 14, OpenAL, FreeType, SDL3), then the firmware for Mesa Lima (EGL, GLES2, GBM, DRM).
libs="$here/libarmhf:/usr/lib:/lib"
"$here/libarmhf/ld-linux-armhf.so.3" --library-path "$libs" "$here/bbtime" \
    --game lit --menu --fidelity original --width 640 --height 480 --fullscreen $import "$@"
rc=$?
printf '\033[?25h' >/dev/tty1 2>/dev/null || true
echo "exit $rc"
sync
exit $rc
