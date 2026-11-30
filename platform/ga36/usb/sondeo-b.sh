# timeout: 560
# fps survey of the installed port: each level ~9 s, smooth 60 fps on, profile; prints the last two 2 s averages.
H=/home/player/ports/bbtime
cd $H || exit 1
export XDG_CONFIG_HOME="$H/user/config" XDG_DATA_HOME="$H/user/data" XDG_STATE_HOME="$H/user/state"
[ -r /etc/profile.d/sdl_controller.sh ] && . /etc/profile.d/sdl_controller.sh
export SDL_VIDEODRIVER=kmsdrm SDL_AUDIODRIVER=alsa ALSOFT_CONF="$H/alsoft.conf" BBTIME_DATA="$H" BBTIME_PROFILE=1 BBTIME_SMOOTH=1
[ -f /tmp/bbtime.new ] && B=/tmp/bbtime.new && chmod +x $B || B=./bbtime
for lv in L03ACOM L03B L03C L03C1 L03C2 L03D1 L04A1 L04A2 L04A3 L04B1 L04B2 L04B3 L04C1 L04C2 L04C3 L04D1 L04D2 L04E2 L05A1 L05A2 L05A3a L05A3b L05A3c L05A4 L05A5 L05b1 L05c LB01 LB02 LB04 LS01 l01c l04e; do
  /lib/ld-linux-armhf.so.3 --library-path "/usr/lib:/lib:$H/libarmhf:$H/libarmhf/compat" $B --game lit --width 640 --height 480 --fullscreen --level $lv > /tmp/bbs.log 2>&1 &
  p=$!; sleep 9; kill $p 2>/dev/null; sleep 1; kill -9 $p 2>/dev/null; wait $p 2>/dev/null
  echo "== $lv"; grep -E "^prof|rror|fail" /tmp/bbs.log | tail -2 | cut -c1-150
done
rm -f /tmp/bbs.log
