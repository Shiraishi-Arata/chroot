# Fedora 45 with native Wayland and PanVK on Android

This guide installs Fedora 45 in a chroot and connects a Wayland desktop to the
custom Android `MainActivity$NativeWayland` backend. No outer X server is used.
Sway is this guide's compositor; the backend itself is not specific to Fedora
or Sway. Other distributions can use the same Android socket with their own
compositor and launch instructions.

The PanVK package used here is the Fedora build published in the chroot
release. It targets Mali-G610 MC4 and the same driver family as the main
`debian.md`; other Mali models and Android kernels are not guaranteed.

## Requirements

- A rooted ARM64 Android device with Magisk or KernelSU.
- At least 8 GB free in `/data`.
- BusyBox at `/system/xbin/bb` with `mount` and `tar` support.
- Termux from F-Droid or its GitHub releases.
- Root access granted to Termux.
- The Termux:Compositor Android app with the native Wayland display
  (`MainActivity$NativeWayland`). Open the
  [build workflow](https://github.com/Shiraishi-Arata/termux-x11/actions/workflows/debug_build.yml),
  select the latest successful run, download `termux-compositor-universal-debug`,
  unzip it, and install `termux-compositor-universal-debug.apk`. If Android reports a
  signature conflict with the stock app, uninstall the stock app first; that
  removes its settings.

## 1. Prepare Termux and download the archives

Run as the normal Termux user:

```sh
pkg update
pkg install root-repo
pkg install pulseaudio wget tar tsu
mkdir -p ~/chroot-setup
cd ~/chroot-setup
wget https://github.com/Shiraishi-Arata/chroot/releases/download/rootfs/fedora-45-aarch64-rootfs.tar.gz
wget https://github.com/Shiraishi-Arata/chroot/releases/download/panvk/panvk-chromium_fedora_aarch64.tar.gz
sha256sum fedora-45-aarch64-rootfs.tar.gz
```

The archive published with this guide has the SHA-256
`90ace3b6b3e7744890ecc116455694d33ea104d4084b924ad90965d963e29495`. A rebuilt or
re-uploaded asset has a different value.

The companion package and an outer X server are not required.

## 2. Extract Fedora

The chroot path is `/data/local/tmp/chrootFedora`. Back up an existing chroot
before reinstalling; do not extract over a running desktop.

```sh
su -c 'mkdir -p /data/local/tmp/chrootFedora'
su -c '/system/xbin/bb tar -xpzf /data/data/com.termux/files/home/chroot-setup/fedora-45-aarch64-rootfs.tar.gz -C /data/local/tmp/chrootFedora'
su -c 'test -x /data/local/tmp/chrootFedora/bin/bash'
su -c 'cat /data/local/tmp/chrootFedora/etc/os-release'
su -c 'cp /data/data/com.termux/files/home/chroot-setup/panvk-chromium_fedora_aarch64.tar.gz /data/local/tmp/chrootFedora/root/'
```

Extraction as root preserves ownership and permissions.

## 3. Create the root-shell launcher

```sh
su -c 'cat > /data/local/tmp/fedora_shell.sh' <<'EOF'
#!/bin/sh
CH=/data/local/tmp/chrootFedora
TTMP=/data/data/com.termux/files/usr/tmp
BB=/system/xbin/bb
ism() { grep -q " $1 " /proc/mounts; }

ism "$CH/dev"     || "$BB" mount --bind /dev "$CH/dev"
ism "$CH/dev/pts" || "$BB" mount -t devpts devpts "$CH/dev/pts"
mkdir -p "$CH/proc" "$CH/sys"
ism "$CH/proc"    || "$BB" mount -t proc proc "$CH/proc"
ism "$CH/sys"     || "$BB" mount --bind /sys "$CH/sys"
mkdir -p "$CH/dev/shm"
ism "$CH/dev/shm" || "$BB" mount -t tmpfs -o size=2G,mode=1777 tmpfs "$CH/dev/shm"
mkdir -p "$CH/sdcard"
ism "$CH/sdcard"  || "$BB" mount --bind /sdcard "$CH/sdcard"
mkdir -p "$CH/tmp"
grep -qF "$TTMP $CH/tmp" /proc/mounts || "$BB" mount --bind "$TTMP" "$CH/tmp"
chmod 1777 "$CH/tmp"

rm -f "$CH/etc/resolv.conf"
printf '%s\n' 'nameserver 1.1.1.1' > "$CH/etc/resolv.conf"

exec "$BB" chroot "$CH" /usr/bin/env -i HOME=/root TERM="${TERM:-xterm}" \
  PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  /bin/bash -l
EOF
su -c 'chmod 700 /data/local/tmp/fedora_shell.sh'
```

Enter Fedora:

```sh
su -c 'sh /data/local/tmp/fedora_shell.sh'
```

Sections 4 and 5 run inside Fedora as root, except where a step explicitly
switches to the desktop user with `su - arata` (return with `exit`).

## 4. Configure Fedora

### Release version and base packages

The minimal rootfs has no `system-release(releasever)` provide, so dnf cannot
expand `$releasever` in the Fedora repository URLs. Set it once:

```sh
mkdir -p /etc/dnf/vars
printf '%s\n' 45 > /etc/dnf/vars/releasever
```

Then upgrade and install the base packages:

```sh
dnf upgrade -y
dnf install -y sudo passwd nano wget ca-certificates glibc-langpack-en \
  dbus-daemon dbus-tools pulseaudio-utils pulseaudio-libs
```

### Android network groups

```sh
getent group aid_inet >/dev/null || groupadd -g 3003 aid_inet
getent group aid_net_raw >/dev/null || groupadd -g 3004 aid_net_raw
```

### Locale and time zone

```sh
printf '%s\n' 'LANG=en_US.UTF-8' > /etc/locale.conf
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
```

`C.UTF-8` also works without a language pack; `timedatectl` is unavailable
because systemd is not running in the chroot.

### Desktop user

The launcher below uses `arata`. Change this step and `USERNAME=arata` in the
launcher if you use another name.

```sh
passwd
useradd -M -G wheel,audio,video,aid_inet,aid_net_raw -s /bin/bash arata
passwd arata
mkdir -p /home/arata
cp -a /etc/skel/. /home/arata/
chown -R arata:arata /home/arata
chmod 700 /home/arata
printf '%s\n' '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
chmod 440 /etc/sudoers.d/10-wheel
```

Fedora's `login.defs` sets `CREATE_HOME yes`, and `useradd -m` fails to copy
`/etc/skel` on most Android kernels with `useradd: /etc/skel/.bash_profile: Bad
file descriptor`. The kernel lacks the newer xattr syscall the copy path tries,
and the skel files end up empty. `-M` plus the explicit home directory avoids
it.

### D-Bus machine ID and service accounts

```sh
[ -s /etc/machine-id ] || od -An -N16 -tx1 /dev/urandom | tr -d " \n" > /etc/machine-id
systemd-sysusers
```

`systemd-sysusers` is a standalone helper; it creates service users without a
running systemd.

### Sway and desktop packages

```sh
dnf install -y sway foot waybar wmenu wl-clipboard wayland-utils \
  mesa-dri-drivers mesa-vulkan-drivers mesa-libGL mesa-libEGL mesa-libgbm \
  vulkan-tools egl-utils glmark2 dejavu-sans-mono-fonts
command -v sway foot
```

Hyprland is not packaged in Fedora's repositories, so this guide uses Sway, a
wlroots compositor that runs nested in another Wayland session with
`WLR_BACKENDS=wayland`. Do not install distribution Vulkan drivers that
conflict with the custom PanVK package; the launcher selects PanVK explicitly.

### Patched wlroots for GPU rendering

Stock wlroots 0.20 requires a DRM render node and matches it against the
Vulkan device. Mali through `mali_kbase` exposes no DRM node, so renderer
creation fails. Worse, Rockchip vendor kernels enable
`CONFIG_DRM_IGNORE_IOTCL_PERMIT`, which turns the `AUTH_MAGIC` probe in
`drmIsMaster()` into a kernel oops. Build the patched runtime from
[Shiraishi-Arata/wlroots](https://github.com/Shiraishi-Arata/wlroots), whose
`main` branch contains upstream 0.20.2 plus the required patch. These fixed
paths require no patch-file download:

```sh
dnf install -y dnf5-plugins meson ninja-build gcc git \
  vulkan-headers vulkan-loader-devel glslang
dnf config-manager setopt fedora-source.enabled=1 updates-source.enabled=1
dnf builddep -y wlroots
git clone --depth 1 --branch main https://github.com/Shiraishi-Arata/wlroots.git /tmp/wlroots-nested
meson setup /tmp/wlroots-nested/build /tmp/wlroots-nested --prefix=/usr --buildtype=release -Dexamples=false -Dwerror=false
ninja -C /tmp/wlroots-nested/build
ninja -C /tmp/wlroots-nested/build install
ldconfig
```

`dnf builddep` installs the same build dependencies Fedora uses for its
`wlroots` package, so the list cannot drift from the distribution's. The
explicit packages add what the Vulkan renderer needs: `vulkan-loader-devel`
and `vulkan-headers` for the loader and headers, and `glslang` for its shader
compiler. Without `glslang`, Meson silently leaves the Vulkan renderer out.
The Meson summary must list `vulkan-renderer: YES` before `ninja` runs.

The patch lets the Vulkan renderer pair PanVK with the Rockchip render node,
and guards the `drmIsMaster()` calls so render nodes never issue `AUTH_MAGIC`.

Install the small `drmAuthMagic()` shim as a safety net and remove sway's
`cap_sys_nice` file capability, which forces the dynamic loader to ignore
`LD_PRELOAD`:

```sh
wget https://raw.githubusercontent.com/Shiraishi-Arata/chroot/main/patches/drm_auth_shim.c -O /tmp/drm_auth_shim.c
gcc -shared -fPIC -O2 -o /usr/local/lib/libdrm_auth_shim.so /tmp/drm_auth_shim.c -ldl
rm /tmp/drm_auth_shim.c
setcap -r /usr/bin/sway
getcap /usr/bin/sway   # must print nothing
```

### SELinux

The chroot runs under Android's SELinux policy, not Fedora's. If a package
installs `selinux-policy`, disable Fedora's relabeling:

```sh
[ -f /etc/selinux/config ] && sed -i 's/^SELINUX=.*/SELINUX=disabled/' /etc/selinux/config
```

Do not run `restorecon` inside the chroot.

## 5. Install PanVK

Still inside Fedora as root:

```sh
cd /root
tar -xzf panvk-chromium_fedora_aarch64.tar.gz -C /
ldconfig
```

The package installs PanVK under `/usr/lib64` and its ICD manifest under
`/usr/share/vulkan/icd.d/`. Keep `/root/panvk-chromium_fedora_aarch64.tar.gz`
for reinstallation after a Mesa upgrade.

## 6. Configure Sway and the clipboard bridge

Switch to the desktop user:

```sh
su - arata
```

### Waybar

```sh
mkdir -p ~/.config/waybar
cat > ~/.config/waybar/config.jsonc <<'EOF'
{
  "layer": "top",
  "position": "top",
  "modules-left": ["sway/workspaces"],
  "modules-right": ["pulseaudio", "clock", "tray"],
  "clock": { "format": "{:%H:%M}" }
}
EOF
cat > ~/.config/waybar/style.css <<'EOF'
* { font-family: monospace; font-size: 12px; }
window#waybar { background: #1e1e2e; color: #cdd6f4; }
EOF
```

### Clipboard bridge

The Android app synchronizes its clipboard with the outer compositor. Sway has
a separate seat selection, so two event-driven watchers bridge the outer and
nested selections. The shared hash prevents feedback loops. Do not run a
polling `/tmp/android-clip` bridge alongside them.

```sh
mkdir -p ~/.local/bin
cat > ~/.local/bin/wayland-clipboard-sync <<'EOF'
#!/bin/sh
set -eu

runtime=${XDG_RUNTIME_DIR:-/tmp/runtime-1000}
outer=${OUTER_WAYLAND_DISPLAY:-/tmp/wayland-android/wayland-0}
nested=${NESTED_WAYLAND_DISPLAY:-${WAYLAND_DISPLAY:-wayland-0}}
state=/tmp/wayland-clipboard-sync.sha256

apply() {
    target=$1
    tmp=$(mktemp /tmp/wayland-clipboard.XXXXXX)
    trap 'rm -f "$tmp"' 0 1 2 15
    cat > "$tmp"
    hash=$(sha256sum "$tmp" | cut -d' ' -f1)
    (
        flock -x 8
        last=$(cat "$state" 2>/dev/null || true)
        if [ "$hash" != "$last" ]; then
            printf '%s\n' "$hash" > "$state"
            if ! XDG_RUNTIME_DIR="$runtime" WAYLAND_DISPLAY="$target" wl-copy < "$tmp" 8>&- 9>&-; then
                if [ -n "$last" ]; then
                    printf '%s\n' "$last" > "$state"
                else
                    rm -f "$state"
                fi
                exit 1
            fi
        fi
    ) 8>"$state.lock"
    rm -f "$tmp"
    trap - 0 1 2 15
}

watch() {
    direction=$1
    target=$2
    destination=$3
    lock="$runtime/wayland-clipboard-sync.$direction.lock"
    export XDG_RUNTIME_DIR="$runtime" WAYLAND_DISPLAY="$target"

    exec 9>"$lock"
    flock -n 9 || exit 0
    while true; do
        wl-paste --watch "$0" apply "$destination" || true
        sleep 1
    done
}

case "${1:-}" in
    apply)
        apply "$2"
        ;;
    outer)
        watch outer "$outer" "$nested"
        ;;
    nested)
        watch nested "$nested" "$outer"
        ;;
esac
EOF
chmod 755 ~/.local/bin/wayland-clipboard-sync
```

`nested` defaults to the `WAYLAND_DISPLAY` that Sway gives its clients
(`wayland-0` in the launcher's runtime directory).

### Sway configuration

```sh
mkdir -p ~/.config/sway
cat > ~/.config/sway/config <<'EOF'
# Alt is the modifier: Super is awkward on Android keyboards.
set $mod Mod1
set $term foot
font pango:DejaVu Sans Mono 9

# Start one terminal so the session is usable even if a modifier binding
# does not fire.
exec $term
exec waybar
exec ~/.local/bin/wayland-clipboard-sync outer
exec ~/.local/bin/wayland-clipboard-sync nested

bindsym $mod+Return exec $term
bindsym $mod+d exec wmenu-run
# Fallback for keyboards that have Super.
bindsym Mod4+Return exec $term
bindsym Mod4+d exec wmenu-run
bindsym $mod+Shift+q kill
bindsym $mod+Shift+c reload
bindsym $mod+Shift+e exit
bindsym $mod+h focus left
bindsym $mod+l focus right
bindsym $mod+k focus up
bindsym $mod+j focus down
bindsym $mod+Shift+h move left
bindsym $mod+Shift+l move right
bindsym $mod+Shift+k move up
bindsym $mod+Shift+j move down
EOF
```

## 7. Create the native Wayland launcher

This is the complete launcher. It reuses the long-lived Wayland session host
(starting it only when needed), binds its Wayland socket into the chroot, and
starts Sway with PanVK. The host is a separate process, so the session and Sway
survive display restarts and Termux:Compositor updates: rerunning the script
reattaches the display to the running session instead of restarting it. Pass
`--restart` to end the session and start a fresh desktop. There is no
repository shell-script dependency.

```sh
su -c 'cat > /data/local/tmp/start_fedora_native_wayland.sh' <<'EOF'
#!/system/bin/sh
set -eu
CH=/data/local/tmp/chrootFedora
TTMP=/data/data/com.termux/files/usr/tmp
BB=/system/xbin/bb
USERNAME=arata
PACKAGE=com.termux.compositor
ACTIVITY=com.termux.compositor.MainActivity\$NativeWayland
HOST_RUNTIME=/data/data/$PACKAGE/cache/wayland-runtime
GUEST_RUNTIME=$CH/tmp/wayland-android
HOSTLIBS=/data/local/tmp/wayland-host-libs
APK=$(pm path "$PACKAGE" | head -1 | sed 's/package://')
ism() { grep -q " $1 " /proc/mounts; }
in_chroot() { "$BB" chroot "$CH" /bin/sh -c "export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin; $1"; }
host_pid() { sed -n 's/^pid=//p' "$HOST_RUNTIME/session.status" 2>/dev/null; }
# app_process keeps comm "main", so pgrep -x wayland-host never matches; check
# the pid recorded by the host itself and its command line instead.
host_running() {
  pid=$(host_pid)
  [ -n "$pid" ] && [ -r "/proc/$pid/cmdline" ] && \
    tr '\0' ' ' < "/proc/$pid/cmdline" | grep -q wayland-host
}
sway_running() { in_chroot "pgrep -x sway" >/dev/null 2>&1; }
host_clients() { sed -n 's/^clients=//p' "$HOST_RUNTIME/session.status" 2>/dev/null; }
host_attached() {
  # Only trust the status file of the host that is running now.
  host_running || return 1
  [ -n "$(host_clients)" ] && [ "$(host_clients)" -gt 0 ] 2>/dev/null
}

restart=0
if [ "${1:-}" = "--restart" ]; then restart=1; fi

# The Wayland host is a separate long-lived process, like the X server in
# Termux. Reuse it when it runs: the session and Sway keep running across
# display restarts and Termux:Compositor updates.
if host_running && [ "$restart" = 0 ]; then
  started_host=0
else
  started_host=1
  if host_running; then kill -9 "$(host_pid)" 2>/dev/null; sleep 1; fi
  # app_process has no APK native-library path: stage the compositor library
  # from the installed APK (always, so an updated APK never leaves a stale one).
  mkdir -p "$HOSTLIBS"
  "$BB" unzip -o -j "$APK" "lib/*/libwldroid-compositor.so" -d "$HOSTLIBS" >/dev/null
  chmod -R a+rX "$HOSTLIBS"
  # A fresh host means no session is left; its sockets are stale.
  find "$HOST_RUNTIME" -maxdepth 1 -name 'wayland-*' -delete 2>/dev/null || true
  CLASSPATH="$APK" LD_LIBRARY_PATH="$HOSTLIBS" nohup setsid \
    /system/bin/app_process -Xnoimage-dex2oat / --nice-name=wayland-host \
    com.termux.compositor.CmdEntryPoint -wayland \
    >/data/local/tmp/wayland-host.log 2>&1 </dev/null &
fi

# Sway restarts only when it lost its display (fresh host, no attached
# client) or on request; a running desktop is reused and just gets its
# display back.
start_desktop=0
if [ "$started_host" = 1 ] || [ "$restart" = 1 ] || ! sway_running || ! host_attached; then
  start_desktop=1
  in_chroot "pkill -9 -x sway; pkill -9 -f '[d]bus-run-session sway'; sleep 0.5; rm -f /tmp/runtime-*/wayland-* /tmp/runtime-*/wayland-*.lock" 2>/dev/null || true
fi

am start --user 0 -f 0x10000000 -n "$PACKAGE/$ACTIVITY" >/dev/null

ism "$CH/dev"     || "$BB" mount --bind /dev "$CH/dev"
ism "$CH/dev/pts" || "$BB" mount -t devpts devpts "$CH/dev/pts"
mkdir -p "$CH/proc" "$CH/sys"
ism "$CH/proc"    || "$BB" mount -t proc proc "$CH/proc"
ism "$CH/sys"     || "$BB" mount --bind /sys "$CH/sys"
mkdir -p "$CH/dev/shm"
ism "$CH/dev/shm" || "$BB" mount -t tmpfs -o size=256M,mode=1777 tmpfs "$CH/dev/shm"
mkdir -p "$CH/sdcard"
ism "$CH/sdcard"  || "$BB" mount --bind /sdcard "$CH/sdcard"
grep -qF "$TTMP $CH/tmp" /proc/mounts || "$BB" mount --bind "$TTMP" "$CH/tmp"
chmod 1777 "$CH/tmp"

count=0
while [ ! -S "$HOST_RUNTIME/wayland-0" ]; do
  count=$((count + 1))
  if [ "$count" -gt 100 ]; then
    printf '%s\n' 'Android Wayland socket did not appear; inspect logcat.' >&2
    exit 1
  fi
  sleep 0.1
done

mkdir -p "$GUEST_RUNTIME"
grep -qF "$HOST_RUNTIME $GUEST_RUNTIME" /proc/mounts || "$BB" mount --bind "$HOST_RUNTIME" "$GUEST_RUNTIME"
chmod 711 "$HOST_RUNTIME"
chmod 666 "$HOST_RUNTIME/wayland-0"

if [ "$start_desktop" = 0 ]; then
  printf '%s\n' 'Wayland session already running: display reattached.'
  exit 0
fi

rm -f "$CH/etc/resolv.conf"
printf '%s\n' 'nameserver 1.1.1.1' > "$CH/etc/resolv.conf"

"$BB" chroot "$CH" /bin/sh -c '
  export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  [ -s /etc/machine-id ] || od -An -N16 -tx1 /dev/urandom | tr -d " \n" > /etc/machine-id
  rm -f /run/dbus/pid /var/run/dbus/pid
  mkdir -p /run/dbus
  dbus-daemon --system --fork'

S=$CH/home/$USERNAME/.start_sway.sh
cat > "$S" <<'SWAY_EOF'
#!/bin/sh
set -eu
XDG_RUNTIME_DIR="/tmp/runtime-$(id -u)"
export XDG_RUNTIME_DIR
rm -rf "$XDG_RUNTIME_DIR/dbus-1"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"
# Sway must create wayland-0, which the clipboard bridge assumes.
rm -f "$XDG_RUNTIME_DIR"/wayland-* "$XDG_RUNTIME_DIR"/wayland-*.lock

export WAYLAND_DISPLAY=/tmp/wayland-android/wayland-0
export PULSE_SERVER=tcp:127.0.0.1:4713
export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=sway
unset DISPLAY

unset LIBGL_ALWAYS_SOFTWARE LIBGL_KOPPER_DISABLE
unset MESA_GL_VERSION_OVERRIDE MESA_GLSL_VERSION_OVERRIDE
export MESA_LOADER_DRIVER_OVERRIDE=zink
export GALLIUM_DRIVER=zink
# Avoid stale per-stage CSF descriptor tables (Minecraft/UI corruption).
# The driver enables this optimization unless it is explicitly disabled.
export PANVK_CSF_DESC_DIRTY=0
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/panfrost_icd.aarch64.json
export VK_ICD_FILENAMES="$VK_DRIVER_FILES"
# Mali-G610: cap the tiler heap at 400 MiB per Vulkan context, but commit
# only 32 MiB up front; the heap grows on demand up to the same ceiling.
export PANVK_KBASE_HEAP_CHUNKS=32,400
export PANVK_KBASE_HEAP_RENEW_INTERVAL=0
export PANVK_KBASE_HEAP_RENEW_WORK=0
# Required on kbase: present through linux-dmabuf instead of wl_shm.
# Without it every present is a full-frame readback (see below).
export PANVK_KBASE_DRI3=1
# Keep Mesa error logs after the session's terminal is gone.
export MESA_LOG_FILE_AUTO=1
# Run Sway nested in the Android Wayland session instead of taking DRM.
export WLR_BACKENDS=wayland
# Use the Vulkan renderer: the EGL path cannot pick the PanVK device on
# kbase, and the patched wlroots from section 4 makes Vulkan work.
export WLR_RENDERER=vulkan

# Safety net for the Rockchip DRM kernel bug: drmAuthMagic() on a non-master
# fd oopses the kernel (CONFIG_DRM_IGNORE_IOTCL_PERMIT). The shim logs and
# short-circuits it. Requires sway to have no file capabilities.
export LD_PRELOAD=/usr/local/lib/libdrm_auth_shim.so

exec dbus-run-session sway
SWAY_EOF
chmod 700 "$S"
"$BB" chroot "$CH" /bin/chown "$USERNAME:$USERNAME" "/home/$USERNAME/.start_sway.sh"
exec "$BB" chroot "$CH" /bin/su - "$USERNAME" -c "/home/$USERNAME/.start_sway.sh"
EOF
su -c 'chmod 700 /data/local/tmp/start_fedora_native_wayland.sh'
```

`PANVK_CSF_DESC_DIRTY=0` disables the driver's per-stage descriptor-table
optimization, which leaves stale entries on this GPU stack and causes
translation faults and visual corruption. The `PANVK_KBASE_HEAP_*` variables
keep heap replacement disabled and cap the tiler heap at 400 chunks of 1 MiB
per Vulkan context, committing 32 MiB up front. See the fixed-heap note in
`debian.md` for the memory tradeoff.

`PANVK_KBASE_DRI3=1` makes PanVK's Wayland WSI present through
`zwp_linux_dmabuf_v1` instead of `wl_shm`. On kbase the WSI keeps the
CPU-visible shm path unless this switch is set, so every present costs a
full-frame readback and copy. On Mali-G610, `glmark2-wayland` at 1280x720
measured about 370 fps with `wl_shm` and about 1430 fps with dmabuf in the
`build` scene. The X11 guides use Termux:Compositor's raw-DRI3 transport
instead, which is why X11 never showed this cost. `PANVK_FPS_LOG=<file>` writes
PanVK's per-second present statistics if the frame rate needs to be checked
again.

### Restart the session after a GPU device loss

The Mali firmware can raise a GPU-wide fault (a shareability fault on an
atomic access, exception `0x88`, or a translation fault, `0xc0`-`0xc2`) that
kills every GPU context, including the closed Mali driver the Android-side
host renders with. `wayland-host` then exits by design and Sway is left
without a display. This watchdog restarts both whenever the host disappears:

```sh
su -c 'cat > /data/local/tmp/session-watchdog.sh' <<'EOF'
#!/system/bin/sh
CH=/data/local/tmp/chrootFedora
PACKAGE=com.termux.compositor
ACTIVITY=com.termux.compositor.MainActivity\$NativeWayland
HOST_RUNTIME=/data/data/$PACKAGE/cache/wayland-runtime
TTMP=/data/data/com.termux/files/usr/tmp
HOSTLIBS=/data/local/tmp/wayland-host-libs
LOG=/data/local/tmp/session-watchdog.log
log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> $LOG; }
ism() { grep -q " $1 " /proc/mounts; }
host_pid() { sed -n 's/^pid=//p' "$HOST_RUNTIME/session.status" 2>/dev/null; }
host_running() {
  p=$(host_pid)
  [ -n "$p" ] && [ -r "/proc/$p/cmdline" ] && \
    tr '\0' ' ' < "/proc/$p/cmdline" | grep -q wayland-host
}

last=0
while true; do
  if ! host_running; then
    now=$(date +%s)
    if [ $((now - last)) -ge 20 ]; then
      last=$now
      log "wayland-host is gone; restarting the session"
      pkill -9 -x sway 2>/dev/null
      pkill -9 -x swayidle 2>/dev/null
      pkill -9 -x swaylock 2>/dev/null
      sleep 1
      # Mounts the chroot needs; they are lost on reboot.
      ism "$CH/dev"     || mount --bind /dev "$CH/dev"
      ism "$CH/dev/pts" || mount -t devpts devpts "$CH/dev/pts"
      ism "$CH/proc"    || mount -t proc proc "$CH/proc"
      ism "$CH/sys"     || mount --bind /sys "$CH/sys"
      mkdir -p "$CH/dev/shm"
      ism "$CH/dev/shm" || mount -t tmpfs -o size=256M,mode=1777 tmpfs "$CH/dev/shm"
      mkdir -p "$CH/sdcard"
      ism "$CH/sdcard"  || mount --bind /sdcard "$CH/sdcard"
      mkdir -p "$CH/tmp"
      grep -qF "$TTMP $CH/tmp" /proc/mounts || mount --bind "$TTMP" "$CH/tmp"
      chmod 1777 "$CH/tmp"
      mkdir -p "$CH/tmp/wayland-android"
      grep -qF "$HOST_RUNTIME $CH/tmp/wayland-android" /proc/mounts || \
        mount --bind "$HOST_RUNTIME" "$CH/tmp/wayland-android"
      chmod 711 "$HOST_RUNTIME"
      APK=$(pm path "$PACKAGE" | head -1 | sed 's/package://')
      rm -f "$HOST_RUNTIME/wayland-0" "$HOST_RUNTIME/wayland-0.lock" \
            "$HOST_RUNTIME/session.status"
      CLASSPATH="$APK" LD_LIBRARY_PATH="$HOSTLIBS" setsid \
        /system/bin/app_process -Xnoimage-dex2oat / --nice-name=wayland-host \
        com.termux.compositor.CmdEntryPoint -wayland \
        >>/data/local/tmp/wayland-host.log 2>&1 </dev/null &
      count=0
      while [ ! -S "$HOST_RUNTIME/wayland-0" ]; do
        count=$((count + 1))
        [ $count -gt 100 ] && break
        sleep 0.1
      done
      [ -S "$HOST_RUNTIME/wayland-0" ] && chmod 666 "$HOST_RUNTIME/wayland-0"
      am start --user 0 -f 0x10000000 -n "$PACKAGE/$ACTIVITY" >/dev/null 2>&1
      sleep 2
      chroot "$CH" /usr/bin/su - arata -c /home/arata/.start_sway.sh \
        >/data/local/tmp/sway-start.log 2>&1 &
      log "session restarted"
    fi
  fi
  sleep 5
done
EOF
su -c 'chmod 700 /data/local/tmp/session-watchdog.sh'
su -c 'setsid /data/local/tmp/session-watchdog.sh >/dev/null 2>&1 </dev/null &'
```

It writes restarts to `/data/local/tmp/session-watchdog.log`. Stop it with
`su -c 'pkill -f session-watchdog.sh'`.

## 8. Create the Termux session launcher

Create `~/fedora-wayland.sh` as the normal Termux user. It starts PulseAudio,
verifies the AAudio sink, and then starts the native Wayland session:

```sh
cat > ~/fedora-wayland.sh <<'EOF'
#!/bin/bash
set -eu
export PULSE_SERVER=tcp:127.0.0.1:4713
export PULSE_RUNTIME_PATH="$PREFIX/tmp/pulse-runtime"
mkdir -p "$HOME/.config/pulse" "$PULSE_RUNTIME_PATH"
chmod 700 "$PULSE_RUNTIME_PATH"
cat > "$HOME/.config/pulse/android.pa" <<'PULSE_EOF'
load-module module-native-protocol-tcp auth-ip-acl=127.0.0.1 auth-anonymous=1
load-module module-aaudio-sink sink_name=AAudio_sink
set-default-sink AAudio_sink
PULSE_EOF

pkill -x pulseaudio 2>/dev/null || true
rm -rf "$PULSE_RUNTIME_PATH"
mkdir -p "$PULSE_RUNTIME_PATH"
chmod 700 "$PULSE_RUNTIME_PATH"
pulseaudio --daemonize=no --exit-idle-time=-1 \
  --file="$HOME/.config/pulse/android.pa" > "$HOME/pulse.log" 2>&1 &
PULSEPID=$!

audio_ready=0
for _ in $(seq 1 40); do
  if pactl info >/dev/null 2>&1 && \
     pactl list short sinks 2>/dev/null | grep -q 'AAudio_sink'; then
    audio_ready=1
    break
  fi
  kill -0 "$PULSEPID" 2>/dev/null || break
  sleep 0.25
done
if [ "$audio_ready" -ne 1 ]; then
  printf '%s\n' 'PulseAudio/AAudio failed; inspect ~/pulse.log' >&2
  exit 1
fi

pactl info
pactl list short sinks
su -c 'am force-stop com.termux.compositor'
case "${1:-}" in
  "") exec su -c 'sh /data/local/tmp/start_fedora_native_wayland.sh' ;;
  --restart) exec su -c 'sh /data/local/tmp/start_fedora_native_wayland.sh --restart' ;;
  *) printf '%s\n' 'usage: fedora-wayland.sh [--restart]' >&2; exit 2 ;;
esac
EOF
chmod 700 ~/fedora-wayland.sh
```

The sink list printed by the launcher must include `AAudio_sink`.

Start the complete session from Termux:

```sh
~/fedora-wayland.sh
```

The Android app opens the native Wayland session, and the launcher remains in
the foreground while the compositor runs. Rerunning it reattaches the display
to the running session; pass `--restart` to end Sway and start a fresh desktop:

```sh
~/fedora-wayland.sh --restart
```

## 9. Verify

Inside a `foot` terminal in Sway:

```sh
printf 'WAYLAND_DISPLAY=%s\n' "$WAYLAND_DISPLAY"
test -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
swaymsg -t get_version
wayland-info | head -n 20
vulkaninfo --summary
pactl info | grep -E 'Server Name|Default Sink'
pactl list short sinks
paplay /usr/share/sounds/freedesktop/stereo/complete.oga
glmark2-wayland

# Confirm the session environment.
env | grep -E '^(PANVK_CSF_DESC_DIRTY|PANVK_KBASE_DRI3|PANVK_KBASE_HEAP_(CHUNKS|RENEW_INTERVAL|RENEW_WORK))='

# Confirm the client presents through dmabuf rather than wl_shm.
WAYLAND_DEBUG=1 glmark2-wayland 2>&1 | grep -m5 -E 'wl_shm_pool|zwp_linux_buffer_params'
```

Expected results:

- `WAYLAND_DISPLAY` is `wayland-0`, Sway's own socket, not the Android
  backend's absolute path.
- `swaymsg` answers and `wayland-info` lists the nested compositor globals.
- `vulkaninfo --summary` lists the Mali device, not llvmpipe.
- PulseAudio connects to `tcp:127.0.0.1:4713` and lists `AAudio_sink`.
- `glmark2-wayland` reports the Zink/PanVK renderer. At 1280x720 the `build`
  scene should stay well above 1000 fps; if it sits in the low hundreds, the
  session is missing `PANVK_KBASE_DRI3=1` and every present is being read back
  through `wl_shm`.
- The environment check prints `PANVK_CSF_DESC_DIRTY=0` and
  `PANVK_KBASE_DRI3=1`; the heap settings are `32,400`, `0`, and `0`.
- The `WAYLAND_DEBUG` check shows `zwp_linux_buffer_params_v1` lines, not
  `wl_shm_pool`.

If `glmark2-wayland` reports `Could not initialize canvas`, verify the nested
socket first:

```sh
printf '%s\n' "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
test -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
```

Clipboard: copy text in an Android app and run `wl-paste` in Sway; then copy with
`printf test | wl-copy` in Sway and paste in Android.

## Updates and troubleshooting

### Reinstall PanVK after a Mesa upgrade

A `dnf upgrade` can replace files from the custom stack. Reinstall the archive
from the Fedora root shell:

```sh
cd /root
tar -xzf panvk-chromium_fedora_aarch64.tar.gz -C /
ldconfig
```

To return to distribution Mesa:

```sh
dnf reinstall -y mesa-dri-drivers mesa-vulkan-drivers mesa-libGL mesa-libEGL
```

Start a new session after either operation.

### The Android socket does not appear

From Termux, inspect the runtime directory and Android logs:

```sh
su -c 'ls -l /data/data/com.termux.compositor/cache/wayland-runtime'
su -c 'logcat -d -t 300'
```

Confirm the custom `MainActivity$NativeWayland` APK is installed. The stock
X11-only app does not create this socket. The launcher also writes the host
log to `/data/local/tmp/wayland-host.log`.

### Sway cannot connect to the Android display

Rerunning the launcher reattaches Sway when its session is still attached. To
discard the desktop and host, then remove stale sockets, use `--restart`:

```sh
su -c 'sh /data/local/tmp/start_fedora_native_wayland.sh --restart'
```

The launcher cleans the host's old sockets automatically when it starts a fresh
host. To stop the Android display as well:

```sh
su -c 'am force-stop com.termux.compositor'
```

### The session dies: "Failed to dispatch remote Wayland display"

Symptom: Sway logs `Failed to dispatch remote Wayland display` and
`wl_display_dispatch: Broken pipe`, the windows and the bar disappear, and
clients then repeat `Failed to connect to a Wayland server: Connection
refused`.

The Android-side Wayland host died, so `/tmp/wayland-android/wayland-0` is a
stale socket and the clipboard watchers retry once per second. Stop them and
restart the session from Termux:

```sh
pkill -f wayland-clipboard-sync
~/fedora-wayland.sh
```

The launcher starts a fresh host when none is running, and starts Sway again
when it lost its display. The host's own log is
`/data/local/tmp/wayland-host.log`: a Wayland protocol error from a client or
a GPU fault ends the host there. `logcat` and the tombstones show crashes.

Reloading the Sway config (`Alt+Shift+C` or `swaymsg reload`) re-reads the
config file: `exec` lines run only once at startup, `exec_always` lines run
again on every reload.

### Sway fails with a DRM or input error

Sway must run nested, not on a DRM device. Check that the session script sets
`WLR_BACKENDS=wayland`, and that `WAYLAND_DISPLAY` points at the bound Android
socket before starting it.

### Keyboard input does nothing

The session modifier is Alt (`$mod Mod1`); Super is awkward on Android
keyboards, and `Mod4+Return`/`Mod4+d` are bound as a fallback. A terminal is
started at login, so typing can be tested there directly.

First check which config Sway really loaded:

```sh
swaymsg -t get_config | head -n 2
```

If it prints `Default config for sway`, the config from section 6 was never
installed and the modifier is Super, not Alt.

The extra-keys Alt/Ctrl/Super buttons only set the modifier state of the next
key event; they do not send a modifier key press, so Sway bindings that need
Alt or Super do not fire from them. The custom control Super button does send
a real Super key press, but it is a hold button: keep one finger on it while
tapping the second key. If the control layout has no Super button, add one
from the control editor.

Applications can still be launched from the terminal that starts at login:
run `wmenu-run`, type the application name, and press Enter.

Check that Sway sees a keyboard at all:

```sh
swaymsg -t get_inputs
```

If no keyboard is listed, the outer compositor is not forwarding input: make
sure the session is attached and the Termux:Compositor window has focus. To
see raw key events, install `wev` and run it in `foot`.

### Sway fails to create a renderer

`Failed to create renderer` after `Could not match drm and vulkan device`
means the stock wlroots library is in use, or the session script lost
`WLR_RENDERER=vulkan`. Check both:

```sh
grep WLR_RENDERER ~/.start_sway.sh
strings /usr/lib64/libwlroots-*.so | grep -c 'Using non-matching physical device'
```

A count of `0` means a `wlroots` package upgrade replaced the patched build;
rebuild it as in section 4. Earlier lines such as `DRI2: failed to load
driver` and `ZINK: failed to choose pdev` come from the EGL attempt that the
Vulkan renderer avoids. To get a session running before rebuilding, set
`WLR_RENDERER=pixman` in `~/.start_sway.sh`.

### Rendering falls back to software

Check the session environment:

```sh
env | grep -E '^(WAYLAND_DISPLAY|XDG_RUNTIME_DIR|GALLIUM_DRIVER|MESA_LOADER_DRIVER_OVERRIDE|VK_DRIVER_FILES|PANVK_CSF_DESC_DIRTY|PANVK_KBASE_DRI3|LIBGL_ALWAYS_SOFTWARE)='
```

Required values include `GALLIUM_DRIVER=zink`, the PanVK ICD path,
`PANVK_CSF_DESC_DIRTY=0`, and `PANVK_KBASE_DRI3=1`. `LIBGL_ALWAYS_SOFTWARE`
must be unset. For backend diagnostics, start Sway with
`WLR_RENDERER_ALLOW_SOFTWARE=1` only temporarily to compare.

### Wayland clients present through wl_shm

A session installed from this guide already sets `PANVK_KBASE_DRI3=1` in
section 7, so this should not happen on a fresh install. It applies to sessions
created before the switch existed, or if the variable was dropped from the
launcher.

Symptom: `glmark2-wayland` at 1280x720 sits in the low hundreds of frames per
second instead of above 1000, and the client's CPU time is high.

On kbase, PanVK's Wayland WSI keeps the CPU-visible `wl_shm` path unless
`PANVK_KBASE_DRI3=1` is set: every present then reads the rendered frame back
and copies it into a shared-memory buffer, which costs several milliseconds per
frame. With the switch the WSI presents `zwp_linux_dmabuf_v1` buffers instead
and that copy disappears (measured on Mali-G610: about 370 fps on `wl_shm`
versus about 1430 fps in the `build` scene with dmabuf).

Check what a client uses:

```sh
WAYLAND_DEBUG=1 glmark2-wayland 2>&1 | grep -m5 -E 'wl_shm_pool|zwp_linux_buffer_params'
```

`wl_shm_pool` lines mean the slow path; `zwp_linux_buffer_params_v1` means
dmabuf. PanVK can also report its own present rate:

```sh
PANVK_FPS_LOG=/tmp/panvk-fps.log glmark2-wayland
cat /tmp/panvk-fps.log
```

The fix is the session environment: keep `PANVK_KBASE_DRI3=1` in
`~/.start_sway.sh` (section 7) and start a new session with `--restart`.

### Clipboard does not sync

Check both watchers inside the session:

```sh
pgrep -af wayland-clipboard-sync
ls -l /tmp/runtime-1000/wayland-*
```

The bridge expects Sway's socket at `wayland-0`; the launcher removes stale
sockets so Sway gets that name. Restart the desktop after changing the script.

### The GPU hangs, the session dies, or the device reboots

A failed PanVK submission usually shows up as `VK_ERROR_DEVICE_LOST` and the
nested compositor exits. Kernel logs are not available from inside the chroot,
so read the kbase counters from Android:

```sh
su -c 'cat /sys/kernel/debug/mali0/gpu_memory'
```

`mali0` is the total 4 KiB page count; each `kctx-*` line is one process. A
healthy desktop stays in the low hundreds of thousands. The watchdog script in
`wayland/arch.md` handles both Hyprland and Sway and can stop a runaway session
before it panics the kernel. For post-mortem logs, `MESA_LOG_FILE_AUTO=1` (set
by the launcher) keeps one Mesa log per process in `/tmp` after the terminal is
gone; inspect the newest `mesa_*.log` files there.

### DNS or D-Bus fails

The launcher writes `nameserver 1.1.1.1` and creates a machine ID when needed.
Repair the machine ID manually as Fedora root:

```sh
od -An -N16 -tx1 /dev/urandom | tr -d " \n" > /etc/machine-id
systemd-sysusers
```

### `dnf` GPG or lock errors

Import the key if a check fails:

```sh
rpm --import /usr/share/pki/rpm-gpg/RPM-GPG-KEY-fedora-45-aarch64
```

A lock error means another `dnf` is still running; check with `pgrep -a dnf5`.

### `systemctl` does not work

There is no systemd init in a chroot. The launcher starts D-Bus manually, and
`dbus-run-session` starts the session bus.

## Sources

- Native Android backend: <https://github.com/Shiraishi-Arata/termux-x11>
- Sway: <https://swaywm.org/>
- Fedora rootfs: <https://github.com/Shiraishi-Arata/chroot/releases/download/rootfs/fedora-45-aarch64-rootfs.tar.gz>
- PanVK source: <https://github.com/Shiraishi-Arata/mesa-for-android-container/tree/custom/panvk-chromium>
- Fedora CI build: <https://github.com/Shiraishi-Arata/mesa-for-android-container/actions/workflows/build-check.yml>
