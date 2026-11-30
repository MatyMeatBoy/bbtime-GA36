# timeout: 560
# fps survey of the installed port: each level ~9 s, smooth 60 fps on, profile; prints the last two 2 s averages.
H=/home/player/ports/bbtime
cd $H || exit 1
export XDG_CONFIG_HOME="$H/user/config" XDG_DATA_HOME="$H/user/data" XDG_STATE_HOME="$H/user/state"
[ -r /etc/profile.d/sdl_controller.sh ] && . /etc/profile.d/sdl_controller.sh
export SDL_VIDEODRIVER=kmsdrm SDL_AUDIODRIVER=alsa ALSOFT_CONF="$H/alsoft.conf" BBTIME_DATA="$H" BBTIME_PROFILE=1 BBTIME_SMOOTH=1
[ -f /tmp/bbtime.new ] && B=/tmp/bbtime.new && chmod +x $B || B=./bbtime
for lv in CC1A CC2A CC2B CC2C CC3A CC3B CC3C CC3D CC4A CC4B CC4C CC4D CC5A CCEND CCIntro CCMerlin L01a L01b L01d1 L01d2 L02A1 L02A2 L02A3 L02A4 L02A5 L02A6 L02B1 L02B2 L02C1 L02C2 L02C3 L02C4 L03A L03A2; do
  /lib/ld-linux-armhf.so.3 --library-path "/usr/lib:/lib:$H/libarmhf:$H/libarmhf/compat" $B --game lit --width 640 --height 480 --fullscreen --level $lv > /tmp/bbs.log 2>&1 &
  p=$!; sleep 9; kill $p 2>/dev/null; sleep 1; kill -9 $p 2>/dev/null; wait $p 2>/dev/null
  echo "== $lv"; grep -E "^prof|rror|fail" /tmp/bbs.log | tail -2 | cut -c1-150
done
rm -f /tmp/bbs.log
