# timeout: 600
# bbtime GA36: per-phase profile (BBTIME_PROFILE=1) of L01A, LS01 and the title, normal pacing (one frame per 30 Hz
# tick) and capacity (BBTIME_EVERY_FRAME=1). Uses ports/bbtime-test from prueba1; the new binary arrives as bbtime.new.
H=/home/player/ports/bbtime-test
cd "$H" || exit 1
echo "carga inicio: $(cat /proc/loadavg)"
ps -o pid,user,args 2>/dev/null | grep -v "\[" | tail -n 25
[ -f bbtime.new ] && mv bbtime.new bbtime && chmod +x bbtime
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null
export XDG_CONFIG_HOME="$H/user/config" XDG_DATA_HOME="$H/user/data" XDG_STATE_HOME="$H/user/state"
[ -r /etc/profile.d/sdl_controller.sh ] && . /etc/profile.d/sdl_controller.sh
export SDL_VIDEODRIVER=kmsdrm SDL_AUDIODRIVER=alsa ALSOFT_CONF="$H/alsoft.conf" BBTIME_DATA="$H" BBTIME_PROFILE=1
libs="/usr/lib:/lib:$H/libarmhf:$H/libarmhf/compat"
run() {
  name=$1; secs=$2; shift 2
  echo "=== $name ($secs s): $*"
  /lib/ld-linux-armhf.so.3 --library-path "$libs" ./bbtime "$@" > "$H/$name.log" 2>&1 &
  pid=$!
  sleep "$secs"; kill $pid 2>/dev/null; sleep 2; kill -9 $pid 2>/dev/null
  wait $pid 2>/dev/null
  grep -E "prof|error|failed|gles2:" "$H/$name.log" | tail -n 14
}
common="--game lit --fidelity original --width 640 --height 480 --fullscreen"

BBTIME_SMOOTH=0 run ls01-30 10 $common --level LS01
echo vivo
BBTIME_SMOOTH=1 run l01a-suave 14 $common --level L01A
BBTIME_SMOOTH=1 run ls01-suave 14 $common --level LS01
BBTIME_SMOOTH=1 run title-suave 10 $common --menu
BBTIME_SMOOTH=1 run l01b-suave 14 $common --level L01B
BBTIME_SMOOTH=1 run l02a1-suave 14 $common --level L02A1
echo "carga fin: $(cat /proc/loadavg)"
