#!/bin/bash
# PortMaster / ArkOS (dArkOS) entry for the R36S (RK3326, aarch64, 640x480). Goes in /roms/ports/ next to the
# bbtime/ folder. DRAFT: needs the aarch64 build (platform/r36s/README.md); not tested on hardware yet.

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
source $controlfolder/control.txt
[ -f "${controlfolder}/mod_${CFW_NAME}.txt" ] && source "${controlfolder}/mod_${CFW_NAME}.txt"
get_controls

GAMEDIR="/$directory/ports/bbtime"
cd "$GAMEDIR" || exit 1
mkdir -p "$GAMEDIR/user"
exec > "$GAMEDIR/user/last-run.log" 2>&1

export XDG_CONFIG_HOME="$GAMEDIR/user/config" XDG_DATA_HOME="$GAMEDIR/user/data" XDG_STATE_HOME="$GAMEDIR/user/state"
mkdir -p "$XDG_CONFIG_HOME/bbtime"
[ -f "$XDG_CONFIG_HOME/bbtime/settings.ini" ] || cp "$GAMEDIR/settings-ga36.ini" "$XDG_CONFIG_HOME/bbtime/settings.ini"
export SDL_GAMECONTROLLERCONFIG="$sdl_controllerconfig"
export LD_LIBRARY_PATH="$GAMEDIR/libs.aarch64:$LD_LIBRARY_PATH"
export BBTIME_DATA="$GAMEDIR" ALSOFT_CONF="$GAMEDIR/alsoft.conf"

# Select+Start quits (PortMaster's gptokeyb); the game itself reads the pad through SDL.
$GPTOKEYB "bbtime" &
pm_platform_helper "$GAMEDIR/bbtime"
./bbtime --game lit --menu --fidelity original --width 640 --height 480 --fullscreen
pm_finish
