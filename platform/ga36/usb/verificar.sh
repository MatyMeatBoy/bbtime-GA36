# timeout: 120
# Loads CCINTRO (new game's first level) and LS01 for a few seconds from the installed port; prints the log lines.
H=/home/player/ports/bbtime
ls $H/lit/Datas/Bze | grep -i ccintro
cd $H || exit 1
export XDG_CONFIG_HOME="$H/user/config" XDG_DATA_HOME="$H/user/data" XDG_STATE_HOME="$H/user/state"
[ -r /etc/profile.d/sdl_controller.sh ] && . /etc/profile.d/sdl_controller.sh
export SDL_VIDEODRIVER=kmsdrm SDL_AUDIODRIVER=alsa ALSOFT_CONF="$H/alsoft.conf" BBTIME_DATA="$H" BBTIME_PROFILE=1
for lv in CCINTRO LS01; do
  /lib/ld-linux-armhf.so.3 --library-path "/usr/lib:/lib:$H/libarmhf:$H/libarmhf/compat" ./bbtime --game lit --width 640 --height 480 --fullscreen --level $lv > /tmp/bbv.log 2>&1 &
  p=$!; sleep 12; kill $p 2>/dev/null; sleep 2; kill -9 $p 2>/dev/null; wait $p 2>/dev/null
  echo "== $lv"; grep -E "scene|^prof|rror|fail|level" /tmp/bbv.log | tail -4
done
rm -f /tmp/bbv.log
