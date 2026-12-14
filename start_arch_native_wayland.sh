#!/system/bin/sh
# Run as Android root. Starts the Android display backend and nested PanVK Sway.
set -eu
CH=/data/local/tmp/chrootArch
TTMP=/data/data/com.termux/files/usr/tmp
BB=/system/xbin/bb
USERNAME=arata
PACKAGE=com.termux.x11
ACTIVITY=com.termux.x11.MainActivity\$NativeWayland
HOST_RUNTIME=/data/data/$PACKAGE/cache/wayland-runtime
GUEST_RUNTIME=$CH/tmp/wayland-android
ism() { grep -q " $1 " /proc/mounts; }

mkdir -p "$HOST_RUNTIME"
rm -f "$HOST_RUNTIME/wayland-0" "$HOST_RUNTIME/wayland-0.lock"
am start --user 0 -n "$PACKAGE/$ACTIVITY" >/dev/null

ism "$CH/dev"     || "$BB" mount --bind /dev "$CH/dev"
ism "$CH/dev/pts" || "$BB" mount -t devpts devpts "$CH/dev/pts"
ism "$CH/proc"    || "$BB" mount -t proc proc "$CH/proc"
ism "$CH/sys"     || "$BB" mount --bind /sys "$CH/sys"
mkdir -p "$CH/dev/shm"
ism "$CH/dev/shm" || "$BB" mount -t tmpfs -o size=256M,mode=1777 tmpfs "$CH/dev/shm"
mkdir -p "$CH/sdcard"
ism "$CH/sdcard"  || "$BB" mount --bind /sdcard "$CH/sdcard"
ism "$CH/tmp"     || "$BB" mount --bind "$TTMP" "$CH/tmp"
chmod 1777 "$CH/tmp"

count=0
while [ ! -S "$HOST_RUNTIME/wayland-0" ]; do
  count=$((count + 1))
  if [ "$count" -gt 100 ]; then
    printf '%s\n' 'Android Wayland socket did not appear; inspect logcat for NativeWayland/wlroots.' >&2
    exit 1
  fi
  sleep 0.1
done

mkdir -p "$GUEST_RUNTIME"
ism "$GUEST_RUNTIME" || "$BB" mount --bind "$HOST_RUNTIME" "$GUEST_RUNTIME"
chmod 711 "$HOST_RUNTIME"
chmod 666 "$HOST_RUNTIME/wayland-0"

rm -f "$CH/etc/resolv.conf"
printf '%s\n' 'nameserver 1.1.1.1' > "$CH/etc/resolv.conf"

# These expressions must be expanded inside the chroot, not by Android's shell.
# shellcheck disable=SC2016
"$BB" chroot "$CH" /bin/sh -c '
  export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  [ "$(wc -c < /etc/machine-id 2>/dev/null || echo 0)" -ge 32 ] \
    || dbus-uuidgen > /etc/machine-id
  rm -f /run/dbus/pid /var/run/dbus/pid
  mkdir -p /run/dbus
  dbus-daemon --system --fork'

S=$CH/home/$USERNAME/.start_native_wayland.sh
cat > "$S" <<'SWAY_EOF'
#!/bin/sh
set -eu
XDG_RUNTIME_DIR="/tmp/runtime-$(id -u)"
export XDG_RUNTIME_DIR
rm -rf "$XDG_RUNTIME_DIR/dbus-1"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"
# This absolute socket belongs to the Android backend. Sway creates its own
# wayland-0 socket in the private runtime directory for session clients.
export WAYLAND_DISPLAY=/tmp/wayland-android/wayland-0
export PULSE_SERVER=tcp:127.0.0.1:4713
export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=sway
unset DISPLAY

export WLR_BACKENDS=wayland
export WLR_RENDERER=vulkan
export WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128
export WLR_NO_HARDWARE_CURSORS=1
export LD_PRELOAD=/usr/local/lib/libdrm_auth_shim.so

unset LIBGL_ALWAYS_SOFTWARE LIBGL_KOPPER_DISABLE
unset MESA_GL_VERSION_OVERRIDE MESA_GLSL_VERSION_OVERRIDE
export MESA_LOADER_DRIVER_OVERRIDE=zink
export GALLIUM_DRIVER=zink
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/panfrost_icd.aarch64.json
export VK_ICD_FILENAMES="$VK_DRIVER_FILES"
export PANVK_KBASE_HEAP_CHUNKS=400,400
export PANVK_KBASE_HEAP_RENEW_INTERVAL=0
export PANVK_KBASE_HEAP_RENEW_WORK=0

exec dbus-run-session sway
SWAY_EOF
chmod 700 "$S"
"$BB" chroot "$CH" /bin/chown "$USERNAME:$USERNAME" "/home/$USERNAME/.start_native_wayland.sh"
exec "$BB" chroot "$CH" /bin/su - "$USERNAME" -c "/home/$USERNAME/.start_native_wayland.sh"
