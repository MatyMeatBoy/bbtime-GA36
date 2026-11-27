#!/bin/bash
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get install -y -q debootstrap curl >/dev/null
# Ubuntu 22.04's debian-archive-keyring predates trixie's keys: take the current keyring from Debian over HTTPS.
KR=/opt/debian-keyring
if [ ! -f $KR/usr/share/keyrings/debian-archive-keyring.gpg ]; then
  mkdir -p $KR && cd $KR
  P=$(curl -fsSL https://deb.debian.org/debian/pool/main/d/debian-archive-keyring/ | grep -o 'debian-archive-keyring_[0-9.]*_all.deb' | sort -V | tail -1)
  curl -fsSLO https://deb.debian.org/debian/pool/main/d/debian-archive-keyring/$P
  dpkg-deb -x $P $KR
  cd /
fi
R=/opt/trixie-ga36
if [ ! -x $R/usr/bin/apt-get ]; then
  debootstrap --variant=minbase --keyring=/opt/debian-keyring/usr/share/keyrings/debian-archive-keyring.gpg trixie $R https://deb.debian.org/debian /usr/share/debootstrap/scripts/sid
fi
mount -t proc proc $R/proc 2>/dev/null || true
cp /etc/resolv.conf $R/etc/resolv.conf
chroot $R bash -c '
set -e
export DEBIAN_FRONTEND=noninteractive
dpkg --add-architecture armhf
apt-get update -q
apt-get install -y -q --no-install-recommends g++-arm-linux-gnueabihf cmake ninja-build pkg-config python3 file ca-certificates \
  libsdl3-dev:armhf libopenal-dev:armhf libfreetype-dev:armhf libssl-dev:armhf libgles-dev:armhf libegl-dev:armhf \
  nlohmann-json3-dev libglm-dev libc6:armhf libstdc++6:armhf
arm-linux-gnueabihf-g++ --version | head -1
'
echo CHROOT_DONE
