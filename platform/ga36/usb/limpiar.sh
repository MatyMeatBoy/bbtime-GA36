# timeout: 120
# Removes bbtime's test leftovers from the GA36 (keeps the installed port ports/bbtime, its Ports entry and the
# gamelist backups). The test dir held a second copy of the game; ports/bbtime has its own.
cd /home/player || exit 1
df -h /home/player | tail -n 1
[ -d ports/bbtime/lit/Datas/Bin ] || [ -d ports/bbtime/lit/Datas/BIN ] || { echo "ports/bbtime sin juego: no limpio"; exit 1; }
du -sh ports/bbtime-test ports/bbtime-rc 2>/dev/null
rm -rf ports/bbtime-test ports/bbtime-rc
rm -f ports/usb-debug/inbox/*BBTIME* ports/usb-debug/inbox/bbtime.new* ports/usb-debug/inbox/rc.zip* 2>/dev/null
rm -rf /tmp/bbtime-cache
gl=.local/clondiclon/ports/gamelist.xml
sed -i 's#como el original: 640x480, 30 Hz\. Requiere#640x480 como el original, 60 fps suave opcional. SELECT 2 s = opciones. Requiere#' "$gl"
grep -o "bbtime[^<]*" "$gl" | head -2
ls ports | head -30
df -h /home/player | tail -n 1
echo limpio
