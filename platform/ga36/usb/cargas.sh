# timeout: 300
# Level load times (BBTIME_PROFILE "load" lines) of a test binary (ports/bbtime-rc/bbtime-prueba) or the installed one.
H=/home/player/ports/bbtime
N=/home/player/ports/bbtime-rc/bbtime-prueba
[ -f $N ] && cp $N /tmp/bbtime.new && chmod +x /tmp/bbtime.new && rm -f $N
B=/tmp/bbtime.new; [ -f $B ] || B=$H/bbtime
cd $H || exit 1
export XDG_CONFIG_HOME="$H/user/config" XDG_DATA_HOME="$H/user/data" XDG_STATE_HOME="$H/user/state"
[ -r /etc/profile.d/sdl_controller.sh ] && . /etc/profile.d/sdl_controller.sh
export SDL_VIDEODRIVER=kmsdrm SDL_AUDIODRIVER=alsa ALSOFT_CONF="$H/alsoft.conf" BBTIME_DATA="$H" BBTIME_PROFILE=1 BBTIME_SMOOTH=1
sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
for lv in L01A LS01 L03A2 L05A1 CC5A L04C3 L02C2; do
  /lib/ld-linux-armhf.so.3 --library-path "/usr/lib:/lib:$H/libarmhf:$H/libarmhf/compat" $B --game lit --width 640 --height 480 --fullscreen --level $lv > /tmp/bbs.log 2>&1 &
  p=$!; sleep 7; kill $p 2>/dev/null; sleep 1; kill -9 $p 2>/dev/null; wait $p 2>/dev/null
  grep -E "^load|prebake|rror" /tmp/bbs.log | head -3
done
rm -f /tmp/bbs.log /tmp/bbtime.new
