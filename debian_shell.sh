#!/bin/sh
# Root shell inside the Debian chroot (for setup). Run: su -c "sh /data/local/tmp/debian_shell.sh"
CH=/data/local/tmp/chrootDebian
TTMP=/data/data/com.termux/files/usr/tmp
BB=/system/xbin/bb
ism() { grep -q " $1 " /proc/mounts; }

ism $CH/dev     || "$BB" mount --bind /dev $CH/dev
ism $CH/dev/pts || "$BB" mount -t devpts devpts $CH/dev/pts
ism $CH/proc    || "$BB" mount -t proc proc $CH/proc
ism $CH/sys     || "$BB" mount --bind /sys $CH/sys
mkdir -p $CH/dev/shm
ism $CH/dev/shm || "$BB" mount -t tmpfs -o size=2G tmpfs $CH/dev/shm
mkdir -p $CH/sdcard
ism $CH/sdcard  || "$BB" mount --bind /sdcard $CH/sdcard
ism $CH/tmp     || "$BB" mount --bind $TTMP $CH/tmp

rm -f $CH/etc/resolv.conf
echo "nameserver 1.1.1.1" > $CH/etc/resolv.conf

exec "$BB" chroot $CH /usr/bin/env -i HOME=/root TERM=$TERM \
  PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  /bin/bash -l
