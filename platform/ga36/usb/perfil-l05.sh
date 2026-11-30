# timeout: 200
# Full renderer profile (batch breaks, atlas, zones) of the slow L05 levels on the installed port.
H=/home/player/ports/bbtime
cd $H || exit 1
export XDG_CONFIG_HOME="$H/user/config" XDG_DATA_HOME="$H/user/data" XDG_STATE_HOME="$H/user/state"
[ -r /etc/profile.d/sdl_controller.sh ] && . /etc/profile.d/sdl_controller.sh
export SDL_VIDEODRIVER=kmsdrm SDL_AUDIODRIVER=alsa ALSOFT_CONF="$H/alsoft.conf" BBTIME_DATA="$H" BBTIME_PROFILE=1 BBTIME_SMOOTH=1
for lv in L05A1 L05A4; do
  /lib/ld-linux-armhf.so.3 --library-path "/usr/lib:/lib:$H/libarmhf:$H/libarmhf/compat" ./bbtime --game lit --width 640 --height 480 --fullscreen --level $lv > /tmp/bbs.log 2>&1 &
  p=$!; sleep 10; kill $p 2>/dev/null; sleep 1; kill -9 $p 2>/dev/null; wait $p 2>/dev/null
  echo "== $lv"; grep -v "^prof: " /tmp/bbs.log | grep -i -E "atlas|break|zone|span|gl |sort|tex" | tail -12 | cut -c1-300; grep "^prof" /tmp/bbs.log | tail -1
done
rm -f /tmp/bbs.log
