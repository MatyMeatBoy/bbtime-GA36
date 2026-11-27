# timeout: 300
# Installs an RC zip (uploaded to ports/bbtime-rc/rc.zip) into HOME: ports/bbtime + ClonDiClon / Puppy entries.
# The game data (the player's own LiT install) is copied once from ports/bbtime-test/lit/Datas. User settings and
# saves in ports/bbtime/user are kept (only new keys are added by launch.sh).
cd /home/player || exit 1
Z=ports/bbtime-rc/rc.zip
[ -f "$Z" ] || { echo "falta $Z"; exit 1; }
df -h /home/player | tail -n 1
if command -v unzip >/dev/null 2>&1; then unzip -o -q "$Z" || exit 1
else busybox unzip -o -q "$Z" || exit 1; fi
chmod +x ports/bbtime/launch.sh ports/bbtime/bbtime ".local/clondiclon/ports/Bugs Bunny Perdido en el Tiempo.sh" 2>/dev/null
if [ ! -d ports/bbtime/lit/Datas/Bin ] && [ ! -d ports/bbtime/lit/Datas/BIN ]; then
    cp -a ports/bbtime-test/lit/Datas/. ports/bbtime/lit/Datas/ && echo "juego copiado desde bbtime-test"
fi
rm -f ports/bbtime/lit/Datas/COPIA-AQUI-TU-JUEGO.txt
sh ports/bbtime/launch.sh --solo-entrada
grep -n -A2 "Bugs Bunny Perdido" .local/clondiclon/ports/gamelist.xml | head -5
ls -la ".local/clondiclon/ports/downloaded_images/" | grep -i bugs
mv "$Z" "ports/bbtime-rc/rc-instalada-$(date +%Y%m%d%H%M).zip"
ls -la ports/bbtime ".local/clondiclon/ports/" | head -30
du -sh ports/bbtime
echo instalado
