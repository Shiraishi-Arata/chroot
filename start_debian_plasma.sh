#!/bin/sh
# Debian 13 chroot: Plasma X11 session on Termux:X11. Safe to re-run.
CH=/data/local/tmp/chrootDebian
TTMP=/data/data/com.termux/files/usr/tmp
BB=/system/xbin/bb
USERNAME=sayuki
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

# system dbus as root, clean pid file
"$BB" chroot $CH /bin/sh -c '
  export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  [ "$(wc -c < /etc/machine-id 2>/dev/null || echo 0)" -ge 32 ] || dbus-uuidgen > /etc/machine-id
  rm -f /run/dbus/pid /var/run/dbus/pid
  mkdir -p /run/dbus
  dbus-daemon --system --fork'

# session script, written inside the chroot (no nested-quote problems)
S=$CH/home/$USERNAME/.start_plasma.sh
echo "#!/bin/sh" > $S
echo "GPU=${GPU:-soft}" >> $S
cat >> $S <<'EOF'
export XDG_RUNTIME_DIR=/tmp/runtime-$(id -u)
rm -rf "$XDG_RUNTIME_DIR/dbus-1"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

export DISPLAY=:0
export PULSE_SERVER=127.0.0.1
export XDG_SESSION_TYPE=x11
export XDG_CURRENT_DESKTOP=KDE
export KDE_FULL_SESSION=true

case "$GPU" in
  virgl)   # OpenGL through Termux's virgl server
    export GALLIUM_DRIVER=virpipe
    export MESA_GL_VERSION_OVERRIDE=4.0
    export MESA_GLSL_VERSION_OVERRIDE=400 ;;
  zink)    # PanVK via Vulkan; needs a Mesa that knows /dev/mali0
    ICD=$(ls /usr/share/vulkan/icd.d/panfrost_icd*.json 2>/dev/null | head -n1)
    export MESA_LOADER_DRIVER_OVERRIDE=zink
    export GALLIUM_DRIVER=zink
    [ -n "$ICD" ] && export VK_DRIVER_FILES="$ICD" VK_ICD_FILENAMES="$ICD" ;;
  *)       # software, always works
    export LIBGL_ALWAYS_SOFTWARE=1
    export GALLIUM_DRIVER=llvmpipe
    export LIBGL_KOPPER_DISABLE=true ;;
esac

# Plasma's own QtQuick UI on the software renderer: robust, never touches zink
export QT_QUICK_BACKEND=${QT_QUICK_BACKEND:-software}

# KWin: compositing off, no systemd probing
kwriteconfig6 --file kwinrc --group Compositing --key Enabled false
kwriteconfig6 --file startkderc --group General --key systemdBoot false

exec dbus-launch --exit-with-session startplasma-x11
EOF
chmod +x $S
"$BB" chroot $CH /bin/chown $USERNAME:$USERNAME /home/$USERNAME/.start_plasma.sh
"$BB" chroot $CH /bin/su - $USERNAME -c "/home/$USERNAME/.start_plasma.sh"
