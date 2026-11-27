# timeout: 600
# bbtime GA36, first device test: unpack the test bundle in ports/bbtime-test (own folder, nothing of the user touched),
# run L01A and the title menu with screenshots + diagnostics overlay, report GL info, FPS and logs.
H=/home/player/ports/bbtime-test
cd /home/player/ports || exit 1
echo "carga inicio: $(cat /proc/loadavg)"
if [ -f bbtime-test.tar ]; then rm -rf bbtime-test; tar xmf bbtime-test.tar && rm -f bbtime-test.tar; fi
[ -x "$H/bbtime" ] || { echo "sin binario"; ls -la /home/player/ports | head; exit 1; }
chmod +x "$H/bbtime"
# The firmware is newer (glibc 2.43, Mesa 26): its loader and libc; our libstdc++/libgcc only as a fallback.
mkdir -p "$H/libarmhf/compat"
for f in ld-linux-armhf.so.3 libc.so.6 libm.so.6 libstdc++.so.6 libgcc_s.so.1; do
  [ -f "$H/libarmhf/$f" ] && mv "$H/libarmhf/$f" "$H/libarmhf/compat/"
done
ls /lib/libstdc++* /usr/lib/libstdc++* /usr/lib/libSDL3* /usr/lib/libopenal* /usr/lib/libfreetype* 2>/dev/null
cd "$H"
export XDG_CONFIG_HOME="$H/user/config" XDG_DATA_HOME="$H/user/data" XDG_STATE_HOME="$H/user/state"
mkdir -p "$XDG_CONFIG_HOME/bbtime"
cp settings-ga36.ini "$XDG_CONFIG_HOME/bbtime/settings.ini"
sed -i "s/^lit_language = .*/lit_language = 3/" "$XDG_CONFIG_HOME/bbtime/settings.ini"
[ -r /etc/profile.d/sdl_controller.sh ] && . /etc/profile.d/sdl_controller.sh
export SDL_VIDEODRIVER=kmsdrm SDL_AUDIODRIVER=alsa ALSOFT_CONF="$H/alsoft.conf" BBTIME_DATA="$H" BBTIME_OVERLAY=1
run() {
  name=$1; shift
  echo "=== $name: $*"
  t0=$(cut -d' ' -f1 /proc/uptime)
  /lib/ld-linux-armhf.so.3 --library-path "$H/libarmhf:/usr/lib:/lib:$H/libarmhf/compat" ./bbtime "$@" > "$H/$name.log" 2>&1 &
  pid=$!
  ( sleep 150; kill $pid 2>/dev/null; sleep 3; kill -9 $pid 2>/dev/null ) &
  w=$!
  wait $pid; rc=$?
  kill $w 2>/dev/null
  echo "rc $rc en $(awk -v a=$t0 -v b=$(cut -d' ' -f1 /proc/uptime) 'BEGIN{print b-a}') s"
  tail -n 25 "$H/$name.log"
}
run l01a --game lit --level L01A --fidelity original --width 640 --height 480 --fullscreen --frames 600 --screenshot "$H/l01a.png"
echo vivo
run menu --game lit --menu --fidelity original --width 640 --height 480 --fullscreen --frames 400 --screenshot "$H/menu.png"
echo "carga fin: $(cat /proc/loadavg)"
free -m | head -2
ls -la "$H"/*.png "$H"/*.log 2>/dev/null
