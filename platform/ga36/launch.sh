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
echo "bbtime GA36 launch pid $$"
cat /proc/loadavg 2>/dev/null

datas=""
for d in "$here/lit/Datas" "$here/lit/datas" "$here/lit/DATAS"; do
    [ -d "$d" ] && ls "$d"/[Bb][Zz][Ee] >/dev/null 2>&1 && datas="$d" && break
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
    lang=""
    if [ -n "$cfg" ]; then
        lang=$(od -An -tu1 -j8 -N1 "$cfg" 2>/dev/null | tr -d ' ')
        case "$lang" in [0-5]) sed -i "s/^lit_language = .*/lit_language = $lang/" "$ini" ;; esac
    fi
    echo "settings.ini creado (lit_language=${lang:-0})"
fi
# Installs from rc1-rc3: add the extras keys they lack (menu: hold SELECT 2 s).
for kv in "smooth = false" "far_draw = false" "stick_camera = false" "camera_invert = false" "jump_buffer = 0" "title_logo = 100" "push_r = 0" "fps_cap = 60" "title_panel = false"; do
    grep -q "^${kv%% *} " "$ini" || echo "$kv" >> "$ini"
done
# rc11: every BBLIT / bbtime improvement starts off (as faithful as possible); once, for settings from earlier RCs.
if ! grep -q "^extras_v = " "$ini"; then
    sed -i -e "s/^fidelity = .*/fidelity = original/" -e "s/^smooth = .*/smooth = false/" -e "s/^far_draw = .*/far_draw = false/"         -e "s/^stick_camera = .*/stick_camera = false/" -e "s/^jump_buffer = .*/jump_buffer = 0/" -e "s/^title_logo = .*/title_logo = 100/"         -e "s/^push_r = .*/push_r = 0/" -e "s/^title_panel = .*/title_panel = false/" "$ini"
    echo "extras_v = 2" >> "$ini"
fi
# rc12: 60 fps and the title panel fix are the port's (no gameplay change): on, once.
if ! grep -q "^extras_v = 3" "$ini"; then
    sed -i -e "s/^smooth = .*/smooth = true/" -e "s/^title_panel = .*/title_panel = true/" -e "s/^extras_v = .*/extras_v = 3/" "$ini"
fi

# EmulationStation (ClonDiClon) entry: description + the game's own title picture, added once to gamelist.xml.
es=/home/player/.local/clondiclon/ports
name="Bugs Bunny Perdido en el Tiempo"
if [ -f "$es/gamelist.xml" ] && ! grep -q "$name.sh" "$es/gamelist.xml"; then
    mkdir -p "$es/downloaded_images"
    pic=$(ls "$datas"/[Bb][Zz][Ee]/[Tt][Ii][Tt][Ll][Ee].[Bb][Mm][Pp] 2>/dev/null | head -n 1)
    [ -n "$pic" ] && cp "$pic" "$es/downloaded_images/$name.bmp"
    cp -p "$es/gamelist.xml" "$es/gamelist.xml.antes-bbtime.bak"
    entry="  <game>\n    <path>./$name.sh</path>\n    <name>Bugs Bunny: Perdido en el Tiempo</name>\n    <desc>Bugs Bunny: Lost in Time (PC 1999) con el motor nativo bbtime: 640x480 como el original, 60 fps suave opcional. SELECT 2 s = opciones. Requiere tu juego en ports/bbtime/lit/Datas.</desc>\n    <image>./downloaded_images/$name.bmp</image>\n  </game>\n</gameList>"
    sed -i "s#</gameList>#$entry#" "$es/gamelist.xml"
    echo "entrada de EmulationStation agregada"
fi
# Installer: only the settings and the Ports entry (ports/bbtime/launch.sh --solo-entrada), no game.
[ "${1:-}" = "--solo-entrada" ] && exit 0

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

# goodluckOS 0.1 is newer than the build sysroot (glibc 2.43, GCC 15 libstdc++, Mesa 26 Lima, SDL 3.4.12): the
# firmware's loader and libraries first; libarmhf adds OpenAL Soft; libarmhf/compat (SDL 3.4.18, libstdc++ 14, ...)
# only fills in what an older firmware lacks. Only for this process (an exported LD_LIBRARY_PATH breaks dmesg).
libs="/usr/lib:/lib:$here/libarmhf:$here/libarmhf/compat"
/lib/ld-linux-armhf.so.3 --library-path "$libs" "$here/bbtime" \
    --game lit --menu --width 640 --height 480 --fullscreen $import "$@"
rc=$?
printf '\033[?25h' >/dev/tty1 2>/dev/null || true
echo "exit $rc"
sync
exit $rc
