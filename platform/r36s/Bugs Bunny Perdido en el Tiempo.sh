#!/bin/bash
# PortMaster / ArkOS / dArkOS entry for the R36S (RK3326, aarch64, Mali-G31). Goes in /roms/ports/ next to bbtime/.
# Your own game: copy the PC install (Bin, Bze, Track, Speeches) to ports/bbtime/lit/Datas/.
# In game: hold SELECT 2 s = options menu (60 fps, draw distance, camera, ... , back to the bbtime menu, quit).

XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}
if [ -d "/opt/system/Tools/PortMaster/" ]; then
  controlfolder="/opt/system/Tools/PortMaster"
elif [ -d "/opt/tools/PortMaster/" ]; then
  controlfolder="/opt/tools/PortMaster"
elif [ -d "$XDG_DATA_HOME/PortMaster/" ]; then
  controlfolder="$XDG_DATA_HOME/PortMaster"
else
  controlfolder="/roms/ports/PortMaster"
fi
if [ -f "$controlfolder/control.txt" ]; then
  source "$controlfolder/control.txt"
  [ -f "${controlfolder}/mod_${CFW_NAME}.txt" ] && source "${controlfolder}/mod_${CFW_NAME}.txt"
  get_controls
fi
[ -n "${directory:-}" ] || directory=roms

GAMEDIR="/$directory/ports/bbtime"
[ -d "$GAMEDIR" ] || GAMEDIR="$(cd "$(dirname "$0")" && pwd)/bbtime"
cd "$GAMEDIR" || exit 1
mkdir -p "$GAMEDIR/user"
exec > "$GAMEDIR/user/last-run.log" 2>&1
echo "bbtime R36S launch $(date)"; cat /proc/loadavg; uname -a

export XDG_CONFIG_HOME="$GAMEDIR/user/config" XDG_DATA_HOME="$GAMEDIR/user/data" XDG_STATE_HOME="$GAMEDIR/user/state"
mkdir -p "$XDG_CONFIG_HOME/bbtime" "$XDG_DATA_HOME/bbtime" "$XDG_STATE_HOME"

datas=""
for d in "$GAMEDIR/lit/Datas" "$GAMEDIR/lit/datas" "$GAMEDIR/lit/DATAS"; do
  [ -d "$d" ] && ls "$d"/[Bb][Zz][Ee] >/dev/null 2>&1 && datas="$d" && break
done
if [ -z "$datas" ]; then
  echo "Falta el juego: copia la carpeta del juego de PC (Bin, Bze, Track, Speeches) a $GAMEDIR/lit/Datas"
  exit 5
fi

# First run: the R36S settings, language from the install's config.pc (+0x08: 0 EN ... 3 ES).
ini="$XDG_CONFIG_HOME/bbtime/settings.ini"
if [ ! -f "$ini" ]; then
  cp "$GAMEDIR/settings-r36s.ini" "$ini"
  cfg=$(ls "$datas"/[Bb][Ii][Nn]/[Cc][Oo][Nn][Ff][Ii][Gg].[Pp][Cc] 2>/dev/null | head -n 1)
  if [ -n "$cfg" ]; then
    lang=$(od -An -tu1 -j8 -N1 "$cfg" 2>/dev/null | tr -d ' ')
    case "$lang" in [0-5]) sed -i "s/^lit_language = .*/lit_language = $lang/" "$ini" ;; esac
  fi
fi
import=""
if [ ! -d "$XDG_DATA_HOME/bbtime/saves/lit" ] && ls "$datas"/[Bb][Ii][Nn]/[Ss]avegame*.dat >/dev/null 2>&1; then
  import="--import-saves $datas"
fi

# EmulationStation entry (description + the game's title picture), once, if the ports gamelist exists.
es="$(dirname "$GAMEDIR")"
name="Bugs Bunny Perdido en el Tiempo"
if [ -f "$es/gamelist.xml" ] && ! grep -q "$name.sh" "$es/gamelist.xml"; then
  mkdir -p "$es/images"
  pic=$(ls "$datas"/[Bb][Zz][Ee]/[Tt][Ii][Tt][Ll][Ee].[Bb][Mm][Pp] 2>/dev/null | head -n 1)
  [ -n "$pic" ] && cp "$pic" "$es/images/$name.bmp"
  cp -p "$es/gamelist.xml" "$es/gamelist.xml.antes-bbtime.bak"
  entry="  <game>\n    <path>./$name.sh</path>\n    <name>Bugs Bunny: Perdido en el Tiempo</name>\n    <desc>Bugs Bunny: Lost in Time (PC 1999) con el motor nativo bbtime: 640x480 como el original, 60 fps, MSAA 4x. SELECT 2 s = opciones.</desc>\n    <image>./images/$name.bmp</image>\n  </game>\n</gameList>"
  sed -i "s#</gameList>#$entry#" "$es/gamelist.xml"
fi

[ -n "${sdl_controllerconfig:-}" ] && export SDL_GAMECONTROLLERCONFIG="$sdl_controllerconfig"
export SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-kmsdrm}"
export ALSOFT_CONF="$GAMEDIR/alsoft.conf" BBTIME_DATA="$GAMEDIR"
W=${DISPLAY_WIDTH:-640}; H=${DISPLAY_HEIGHT:-480}

# The build is newer than the firmware (Debian trixie: glibc 2.41, GCC 14): its own loader and C/C++ runtime from
# libs.aarch64, the firmware's EGL / GLES / GBM / DRM / ALSA after them. SDL3 = ReKHCoM's R36S build (KMSDRM).
L="$GAMEDIR/libs.aarch64"
libs="$L:/usr/lib/aarch64-linux-gnu:/usr/lib:/lib/aarch64-linux-gnu:/lib"
[ "$(type -t pm_platform_helper)" = function ] && pm_platform_helper "$GAMEDIR/bbtime"
"$L/ld-linux-aarch64.so.1" --library-path "$libs" "$GAMEDIR/bbtime" \
  --game lit --menu --width "$W" --height "$H" --fullscreen $import "$@"
echo "exit $?"
[ "$(type -t pm_finish)" = function ] && pm_finish
printf '\033c' >/dev/tty1 2>/dev/null || true
