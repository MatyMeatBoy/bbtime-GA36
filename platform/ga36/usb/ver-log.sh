# timeout: 120
H=/home/player/ports/bbtime-test
cd $H || exit 1
ls -la bbtime* ; head -c 1500 l01a-30.log; echo; echo ---; head -c 600 ls01-max.log
/lib/ld-linux-armhf.so.3 --library-path "/usr/lib:/lib:$H/libarmhf:$H/libarmhf/compat" ./bbtime --version 2>&1 | head -5
