# timeout: 300
# Unpacks the game data parts uploaded to ports/bbtime-datos/ into ports/bbtime/lit/Datas, one at a time (each part
# is deleted once unpacked: the card has little free space).
cd /home/player || exit 1
D=ports/bbtime/lit/Datas
mkdir -p "$D"
for t in ports/bbtime-datos/bbdatos*.tar; do
    [ -f "$t" ] || continue
    tar xmf "$t" -C "$D" && rm -f "$t" && echo "ok $t"
done
rmdir ports/bbtime-datos 2>/dev/null
ls "$D/Bze" | wc -l
du -sh "$D"
df -h /home/player | tail -n 1
