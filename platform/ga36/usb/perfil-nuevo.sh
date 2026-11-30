# timeout: 300
# Profiles the slow levels with a test binary uploaded as ports/bbtime-rc/bbtime-prueba (the installed port is not
# touched; the upload is deleted at the end).
H=/home/player/ports/bbtime
N=/home/player/ports/bbtime-rc/bbtime-prueba
[ -f $N ] || { echo "falta $N"; exit 1; }
cp $N /tmp/bbtime.new && chmod +x /tmp/bbtime.new && rm -f $N
cd $H || exit 1
export XDG_CONFIG_HOME="$H/user/config" XDG_DATA_HOME="$H/user/data" XDG_STATE_HOME="$H/user/state"
[ -r /etc/profile.d/sdl_controller.sh ] && . /etc/profile.d/sdl_controller.sh
export SDL_VIDEODRIVER=kmsdrm SDL_AUDIODRIVER=alsa ALSOFT_CONF="$H/alsoft.conf" BBTIME_DATA="$H" BBTIME_PROFILE=1 BBTIME_SMOOTH=1
for lv in L05A1 L05A4 L05A2 L05A3a L05b1 L05c CC5A L03A2 LS01 L01A; do
  /lib/ld-linux-armhf.so.3 --library-path "/usr/lib:/lib:$H/libarmhf:$H/libarmhf/compat" /tmp/bbtime.new --game lit --width 640 --height 480 --fullscreen --level $lv > /tmp/bbs.log 2>&1 &
  p=$!; sleep 10; kill $p 2>/dev/null; sleep 1; kill -9 $p 2>/dev/null; wait $p 2>/dev/null
  echo "== $lv"; grep -E "^gles2 prof" /tmp/bbs.log | tail -1 | cut -c1-130; grep -E "^prof|rror|fail" /tmp/bbs.log | tail -1 | cut -c1-130
done
rm -f /tmp/bbs.log /tmp/bbtime.new
