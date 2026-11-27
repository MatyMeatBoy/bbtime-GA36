# timeout: 700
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
  grep -E "prof|breaks|error|failed" "$H/$name.log" | tail -n 6
}
common="--game lit --fidelity original --width 640 --height 480 --fullscreen"
export BBTIME_SMOOTH=1
run ls01-span8k 12 $common --level LS01
BBTIME_SPAN=0 run ls01-span0 12 $common --level LS01
BBTIME_SPAN=3000 run ls01-span3k 12 $common --level LS01
BBTIME_SPAN=20000 run ls01-span20k 12 $common --level LS01
BBTIME_MIDCLEAR=1 run ls01-midclear 12 $common --level LS01
run l01a-span8k 10 $common --level L01A
echo "carga fin: $(cat /proc/loadavg)"
