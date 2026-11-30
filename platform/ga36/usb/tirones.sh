# timeout: 200
# Hitch hunt: L02A1, L02C1, L03A for 20 s each with a test binary (ports/bbtime-rc/bbtime-prueba), prints the
# BBTIME_PROFILE "hitch" lines (frames over 40 ms by phase) and the 2 s averages.
H=/home/player/ports/bbtime
N=/home/player/ports/bbtime-rc/bbtime-prueba
[ -f $N ] && cp $N /tmp/bbtime.new && chmod +x /tmp/bbtime.new && rm -f $N
[ -f /tmp/bbtime.new ] || { echo "falta binario"; exit 1; }
cd $H || exit 1
export XDG_CONFIG_HOME="$H/user/config" XDG_DATA_HOME="$H/user/data" XDG_STATE_HOME="$H/user/state"
[ -r /etc/profile.d/sdl_controller.sh ] && . /etc/profile.d/sdl_controller.sh
export SDL_VIDEODRIVER=kmsdrm SDL_AUDIODRIVER=alsa ALSOFT_CONF="$H/alsoft.conf" BBTIME_DATA="$H" BBTIME_PROFILE=1 BBTIME_SMOOTH=1
for lv in L02A1 L02C1 L03A; do
  /lib/ld-linux-armhf.so.3 --library-path "/usr/lib:/lib:$H/libarmhf:$H/libarmhf/compat" /tmp/bbtime.new --game lit --width 640 --height 480 --fullscreen --level $lv > /tmp/bbs.log 2>&1 &
  p=$!; sleep 20; kill $p 2>/dev/null; sleep 1; kill -9 $p 2>/dev/null; wait $p 2>/dev/null
  echo "== $lv"; grep -E "^hitch|rror|fail" /tmp/bbs.log | head -12; grep "^prof" /tmp/bbs.log | awk '{print $2, $16}' | tr '\n' ' '; echo
done
rm -f /tmp/bbs.log /tmp/bbtime.new
