# Arch Linux ARM with native Wayland and PanVK on Android

This guide installs Arch Linux ARM in a chroot and connects a Wayland desktop
to the custom Android `MainActivity$NativeWayland` backend. No outer X server
is used. Hyprland is this guide's compositor; the backend itself is not
specific to Arch or Hyprland. Other distributions can use the same Android
socket with their own compositor and launch instructions.

The PanVK package targets Arch Linux ARM on AArch64 and was tested on
Mali-G610 MC4. Other Mali models and Android kernels are not guaranteed.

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
wget https://mirrors.dotsrc.org/archlinuxarm/os/ArchLinuxARM-aarch64-latest.tar.gz
wget https://github.com/Shiraishi-Arata/chroot/releases/download/panvk/panvk-chromium_arch_aarch64.tar.gz
```

The companion package and an outer X server are not required.

## 2. Extract Arch Linux ARM

The chroot path is `/data/local/tmp/chrootArch`. Back up an existing chroot
before reinstalling; do not extract over a running desktop.

```sh
su -c 'mkdir -p /data/local/tmp/chrootArch'
su -c '/system/xbin/bb tar -xpzf /data/data/com.termux/files/home/chroot-setup/ArchLinuxARM-aarch64-latest.tar.gz -C /data/local/tmp/chrootArch'
su -c 'test -x /data/local/tmp/chrootArch/usr/bin/bash'
su -c 'cat /data/local/tmp/chrootArch/etc/os-release'
su -c 'cp /data/data/com.termux/files/home/chroot-setup/panvk-chromium_arch_aarch64.tar.gz /data/local/tmp/chrootArch/root/'
```

If BusyBox cannot read the Arch archive, install `bsdtar` in Termux and use:

```sh
su -c 'LD_LIBRARY_PATH=/data/data/com.termux/files/usr/lib /data/data/com.termux/files/usr/bin/bsdtar -xpf /data/data/com.termux/files/home/chroot-setup/ArchLinuxARM-aarch64-latest.tar.gz -C /data/local/tmp/chrootArch'
```

## 3. Create the root-shell launcher

This launcher is included here in full; no repository script is needed.

```sh
su -c 'cat > /data/local/tmp/arch_shell.sh' <<'EOF'
#!/system/bin/sh
set -eu
CH=/data/local/tmp/chrootArch
TTMP=/data/data/com.termux/files/usr/tmp
BB=/system/xbin/bb
ism() { grep -q " $1 " /proc/mounts; }

ism "$CH/dev"     || "$BB" mount --bind /dev "$CH/dev"
ism "$CH/dev/pts" || "$BB" mount -t devpts devpts "$CH/dev/pts"
ism "$CH/proc"    || "$BB" mount -t proc proc "$CH/proc"
ism "$CH/sys"     || "$BB" mount --bind /sys "$CH/sys"
mkdir -p "$CH/dev/shm"
ism "$CH/dev/shm" || "$BB" mount -t tmpfs -o size=2G,mode=1777 tmpfs "$CH/dev/shm"
mkdir -p "$CH/sdcard"
ism "$CH/sdcard"  || "$BB" mount --bind /sdcard "$CH/sdcard"
mkdir -p "$CH/tmp"
# $CH/tmp is itself a mount point of the chroot image, so check for the
# Termux tmp bind specifically instead of "is anything mounted here".
grep -qF "$TTMP $CH/tmp" /proc/mounts || "$BB" mount --bind "$TTMP" "$CH/tmp"
chmod 1777 "$CH/tmp"

rm -f "$CH/etc/resolv.conf"
printf '%s\n' 'nameserver 1.1.1.1' > "$CH/etc/resolv.conf"

exec "$BB" chroot "$CH" /usr/bin/env -i HOME=/root TERM="${TERM:-xterm}" \
  PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  /bin/bash -l
EOF
su -c 'chmod 700 /data/local/tmp/arch_shell.sh'
```

Enter Arch:

```sh
su -c 'sh /data/local/tmp/arch_shell.sh'
```

Sections 4–6 run inside Arch as root, except where a step explicitly
switches to the desktop user with `su - arata` (return with `exit`).

## 4. Configure Arch

### Networking and pacman

```sh
getent group aid_inet >/dev/null || groupadd -g 3003 aid_inet
getent group aid_net_raw >/dev/null || groupadd -g 3004 aid_net_raw
getent passwd alpm >/dev/null && usermod -g aid_inet alpm

grep -q '^DisableSandbox' /etc/pacman.conf \
  || sed -i '/^\[options\]/a DisableSandbox' /etc/pacman.conf
sed -i 's/^CheckSpace/#CheckSpace/' /etc/pacman.conf
pacman-key --init
pacman-key --populate archlinuxarm
pacman -Syu
```

`DisableSandbox` avoids Android incompatibilities in pacman's download
sandbox. With `CheckSpace` disabled, check free space from Termux with
`df -h /data` before large installs.

### Base packages, locale, and user

```sh
pacman -S --needed sudo nano wget dbus libpulse pulseaudio-alsa alsa-utils \
  wl-clipboard wayland-utils vulkan-icd-loader vulkan-tools mesa-utils
sed -i 's/^#\s*en_US\.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen
printf '%s\n' 'LANG=en_US.UTF-8' > /etc/locale.conf
ln -sf /usr/share/zoneinfo/UTC /etc/localtime

passwd
userdel -r alarm
useradd -m -G wheel,audio,video,aid_inet,aid_net_raw -s /bin/bash arata
passwd arata
printf '%s\n' '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
chmod 440 /etc/sudoers.d/10-wheel

systemd-sysusers
[ "$(wc -c < /etc/machine-id 2>/dev/null || echo 0)" -ge 32 ] \
  || dbus-uuidgen > /etc/machine-id
```

The inline desktop launcher below uses `arata`. Change both this user step
and `USERNAME=arata` in that launcher if you use another name.

### Wayland compositor and input-method packages

```sh
pacman -S --needed hyprland xorg-xwayland foot wmenu gcc libcap ttf-dejavu \
  fcitx5 fcitx5-mozc noto-fonts-cjk noto-fonts-emoji
command -v Hyprland foot
```

Hyprland uses Aquamarine, not wlroots; no custom wlroots build is required.
Do not install `vulkan-panfrost`; its files can collide with the custom PanVK
package. If pacman asks for a Vulkan provider, `vulkan-swrast` can remain as a
fallback because the launcher selects PanVK explicitly.

### Desktop essentials

The packages above give a bare compositor. These add the pieces most people
expect from a desktop:

```sh
pacman -S --needed kitty dolphin hyprlauncher pipewire pipewire-pulse \
  wireplumber xdg-desktop-portal xdg-desktop-portal-hyprland \
  xdg-desktop-portal-gtk waybar
```

- `dolphin` is the file manager launched by Hyprland's generated config.
  `thunar` or `pcmanfm-qt` are lighter alternatives.
- `kitty` and `hyprlauncher` are what Hyprland's generated config launches on
  `SUPER + Q` and `SUPER + R`. Rebind those keys to `foot` and `wmenu-run`
  from the base install if you prefer the lighter apps. A bind that runs a
  missing command does nothing silently.
- `pipewire`, `pipewire-pulse` and `wireplumber` provide the PipeWire session.
  Regular audio still goes to the Termux PulseAudio server through
  `PULSE_SERVER`; PipeWire serves screen capture and the desktop portal.
- `xdg-desktop-portal` with the Hyprland and GTK backends provides file
  dialogs, screenshots and screen sharing. Portals are D-Bus activated, so
  they need the session bus that `dbus-run-session` provides in the launcher.
- `waybar` is the status bar.

The configuration files below belong to the desktop user, so switch to it
first (this shell stays `arata` until the DRM shim section says to exit):

```sh
su - arata
```

A minimal status bar configuration:

```sh
mkdir -p ~/.config/waybar
cat > ~/.config/waybar/config.jsonc <<'EOF'
{
  "layer": "top",
  "position": "top",
  "modules-left": ["hyprland/workspaces"],
  "modules-right": ["pulseaudio", "clock", "tray"],
  "clock": { "format": "{:%H:%M}" }
}
EOF
cat > ~/.config/waybar/style.css <<'EOF'
* { font-family: monospace; font-size: 12px; }
window#waybar { background: #1e1e2e; color: #cdd6f4; }
EOF
```

Start it from the Hyprland Lua config (created in the clipboard bridge section below):

```lua
hl.on("hyprland.start", function ()
  hl.exec_cmd("waybar")
end)
```

### Clipboard bridge (required)

The Android app synchronizes its clipboard with the outer compositor. Hyprland has
a separate seat selection, so install two event-driven watchers to bridge the
outer and nested selections. The shared hash prevents feedback loops. The
watchers reconnect after compositor recreation, and per-direction locks prevent
duplicate instances. Do not run the older `/tmp/android-clip`/`clipin` polling
bridge alongside these watchers.

Still as `arata`, install `wl-clipboard` and `flock`, then create the bridge
(`sudo` asks for the `arata` password):

```sh
sudo pacman -S --needed wl-clipboard util-linux
mkdir -p ~/.local/bin ~/.config/hypr
cat > ~/.local/bin/wayland-clipboard-sync <<'EOF'
#!/bin/sh
set -eu

runtime=/tmp/runtime-1000
outer=/tmp/wayland-android/wayland-0
nested=${NESTED_WAYLAND_DISPLAY:-wayland-1}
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

Current Hyprland reads `~/.config/hypr/hyprland.lua` (it generates a full
default on first launch). Append the two clipboard watchers to it:

```sh
mkdir -p ~/.config/hypr
cat >> ~/.config/hypr/hyprland.lua <<'EOF'

-- Native Android clipboard <-> outer compositor <-> nested Hyprland.
hl.on("hyprland.start", function ()
  hl.exec_cmd("~/.local/bin/wayland-clipboard-sync outer")
  hl.exec_cmd("~/.local/bin/wayland-clipboard-sync nested")
end)
EOF
```

On older Hyprland releases that still read `hyprland.conf`, append instead:

```sh
cat >> ~/.config/hypr/hyprland.conf <<'EOF'
# Native Android clipboard <-> outer compositor <-> nested Hyprland.
exec-once = ~/.local/bin/wayland-clipboard-sync outer
exec-once = ~/.local/bin/wayland-clipboard-sync nested
EOF
```

Start a new session after installing the bridge. Text copied in Android should
be visible to `wl-paste` inside Hyprland, and text copied with `wl-copy` inside
Hyprland should be pasteable in Android apps.

### Aquamarine

Hyprland uses Aquamarine, not wlroots; no custom wlroots build is required.
Current builds of the Android compositor advertise `wl_compositor` v6 and
`xdg_wm_base` v6, so the stock Aquamarine package works and no patch is
needed. Older compositor builds that only advertise v5 abort Hyprland with
`invalid version for global wl_compositor`; update the APK instead of
patching Aquamarine.

### DRM authentication shim

Back in the root shell (`exit` from `arata`), create the shim source at a fixed
path, compile it, and remove Hyprland's file capability so the dynamic loader
honors `LD_PRELOAD`:

```sh
cat > /tmp/drm_auth_shim.c <<'EOF'
#define _GNU_SOURCE
#include <execinfo.h>
#include <errno.h>
#include <stdio.h>
#include <unistd.h>

__attribute__((constructor))
static void shim_loaded(void) {
    FILE *f = fopen("/tmp/shim.log", "a");
    if (f != NULL) {
        fprintf(f, "SHIM LOADED pid=%d\n", (int)getpid());
        fflush(f);
        fsync(fileno(f));
        fclose(f);
    }
}

int drmAuthMagic(int fd, unsigned int magic);
int drmAuthMagic(int fd, unsigned int magic) {
    void *bt[32];
    int n = backtrace(bt, 32);
    FILE *f = fopen("/tmp/shim.log", "a");
    if (f != NULL) {
        fprintf(f, "SHIM drmAuthMagic(fd=%d, magic=%u)\n", fd, magic);
        fflush(f);
        backtrace_symbols_fd(bt, n, fileno(f));
        fsync(fileno(f));
        fclose(f);
    }
    if (magic == 0)
        return -EACCES;
    return 0;
}
EOF
gcc -shared -fPIC -O2 -o /usr/local/lib/libdrm_auth_shim.so /tmp/drm_auth_shim.c -ldl
rm /tmp/drm_auth_shim.c
setcap -r /usr/bin/Hyprland
getcap /usr/bin/Hyprland
```

`getcap` must print nothing.

## 5. Install PanVK

Still inside Arch as root:

```sh
cd /root
tar -xzf panvk-chromium_arch_aarch64.tar.gz -C /
ldconfig
exit
```

The archive installs PanVK under `/usr/lib` and its ICD manifest under
`/usr/share/vulkan/icd.d/`. Keep `/root/panvk-chromium_arch_aarch64.tar.gz`
for reinstallation after a Mesa upgrade.

## 6. Install the native Wayland launcher

This is the complete launcher. It reuses the long-lived Wayland session host
(starting it only when needed), binds its Wayland socket into the chroot, and
starts Hyprland with PanVK. The host is a separate process, so the session and
Hyprland survive display restarts and Termux:Compositor updates: rerunning the
script reattaches the display to the running session instead of restarting it.
Pass `--restart` to end the session and start a fresh desktop. There is no
repository shell-script dependency.

```sh
su -c 'cat > /data/local/tmp/start_arch_native_wayland.sh' <<'EOF'
#!/system/bin/sh
set -eu
CH=/data/local/tmp/chrootArch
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
host_running() { "$BB" pgrep -x wayland-host >/dev/null 2>&1; }
hypr_running() { in_chroot "pgrep -x Hyprland" >/dev/null 2>&1; }
host_clients() { sed -n 's/^clients=//p' "$HOST_RUNTIME/session.status" 2>/dev/null; }
host_attached() {
  # Only trust the status file of the host that is running now.
  [ "$(sed -n 's/^pid=//p' "$HOST_RUNTIME/session.status" 2>/dev/null)" = "$("$BB" pgrep -x wayland-host | head -1)" ] || return 1
  [ -n "$(host_clients)" ] && [ "$(host_clients)" -gt 0 ] 2>/dev/null
}

restart=0
if [ "${1:-}" = "--restart" ]; then restart=1; fi

# The Wayland host is a separate long-lived process, like the X server in
# Termux. Reuse it when it runs: the session and Hyprland keep running across
# display restarts and Termux:Compositor updates.
if host_running && [ "$restart" = 0 ]; then
  started_host=0
else
  started_host=1
  if host_running; then "$BB" pkill -x wayland-host; sleep 1; fi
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

# Hyprland restarts only when it lost its display (fresh host, no attached
# client) or on request; a running desktop is reused and just gets its
# display back.
start_desktop=0
if [ "$started_host" = 1 ] || [ "$restart" = 1 ] || ! hypr_running || ! host_attached; then
  start_desktop=1
  in_chroot "pkill -9 -x Hyprland; pkill -9 -f '[s]tart-hyprland'; sleep 0.5; rm -f /tmp/runtime-*/wayland-* /tmp/runtime-*/wayland-*.lock" 2>/dev/null || true
fi

am start --user 0 -f 0x10000000 -n "$PACKAGE/$ACTIVITY" >/dev/null

ism "$CH/dev"     || "$BB" mount --bind /dev "$CH/dev"
ism "$CH/dev/pts" || "$BB" mount -t devpts devpts "$CH/dev/pts"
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
# The guest path already exists on the chroot image, so match the actual bind.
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
  [ "$(wc -c < /etc/machine-id 2>/dev/null || echo 0)" -ge 32 ] \
    || dbus-uuidgen > /etc/machine-id
  rm -f /run/dbus/pid /var/run/dbus/pid
  mkdir -p /run/dbus
  dbus-daemon --system --fork'

S=$CH/home/$USERNAME/.start_native_wayland.sh
cat > "$S" <<'HYPR_EOF'
#!/bin/sh
set -eu
XDG_RUNTIME_DIR="/tmp/runtime-$(id -u)"
export XDG_RUNTIME_DIR
rm -rf "$XDG_RUNTIME_DIR/dbus-1"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"
export WAYLAND_DISPLAY=/tmp/wayland-android/wayland-0
export PULSE_SERVER=tcp:127.0.0.1:4713
export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=Hyprland
unset DISPLAY

export LD_PRELOAD=/usr/local/lib/libdrm_auth_shim.so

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

exec dbus-run-session Hyprland
HYPR_EOF
chmod 700 "$S"
"$BB" chroot "$CH" /bin/chown "$USERNAME:$USERNAME" "/home/$USERNAME/.start_native_wayland.sh"
exec "$BB" chroot "$CH" /bin/su - "$USERNAME" -c "/home/$USERNAME/.start_native_wayland.sh"
EOF
su -c 'chmod 700 /data/local/tmp/start_arch_native_wayland.sh'
```

The `PANVK_KBASE_HEAP_*` variables keep heap replacement disabled and cap
the tiler heap at 400 chunks of 1 MiB per Vulkan context. The first number is
the amount committed when the context is created. `400,400` commits the full
400 MiB in every Vulkan process; a desktop session easily has twenty of them
(compositor, terminals, portals, dialogs), so several gigabytes of GPU memory
are reserved before any window buffer exists. `32,400` keeps the same ceiling
but grows on demand. On Mali-G610 a Hyprland session measured about 2.2
million 4 KiB pages (8.5 GiB) with `400,400` and about 0.26 million (1 GiB)
with `32,400`, and stayed stable under `glmark2-wayland` load. If CSG
translation faults appear under heavy tiling, raise the initial value again.

`PANVK_KBASE_DRI3=1` makes PanVK's Wayland WSI present through
`zwp_linux_dmabuf_v1` instead of `wl_shm`. On kbase the WSI keeps the
CPU-visible shm path unless this switch is set, so every present costs a
full-frame readback and copy. `glmark2-wayland` at 1280x720 measured about
370 fps with `wl_shm` and 1434 fps with dmabuf in the `build` scene
(0.70 ms per frame; PanVK's own present counter read 1400-1740 fps), and
the full glmark2 suite ran clean with most light scenes between 1400 and
1780 fps. The X11 guides use Termux:Compositor's raw-DRI3 transport instead, which
is why X11 never showed this cost. `PANVK_FPS_LOG=<file>` writes PanVK's
per-second present statistics if the frame rate needs to be checked again.

## 7. Create the Termux session launcher

Create `~/arch-wayland.sh` as the normal Termux user. It starts PulseAudio,
verifies the AAudio sink, and then starts the native Wayland session:

```sh
cat > ~/arch-wayland.sh <<'EOF'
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
  "") exec su -c 'sh /data/local/tmp/start_arch_native_wayland.sh' ;;
  --restart) exec su -c 'sh /data/local/tmp/start_arch_native_wayland.sh --restart' ;;
  *) printf '%s\n' 'usage: arch-wayland.sh [--restart]' >&2; exit 2 ;;
esac
EOF
chmod 700 ~/arch-wayland.sh
```

The sink list printed by the launcher must include `AAudio_sink`. If startup
fails, inspect `~/pulse.log`.

Start the complete session from Termux:

```sh
~/arch-wayland.sh
```

The Android app opens the native Wayland session. The launcher remains in the
foreground while the compositor runs. Rerunning it reattaches the display to
the running session; pass `--restart` to end Hyprland and start a fresh desktop:

```sh
~/arch-wayland.sh --restart
```

## 8. Verify

Inside a `foot` terminal in the desktop:

```sh
printf 'WAYLAND_DISPLAY=%s\n' "$WAYLAND_DISPLAY"
test -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
vulkaninfo --summary
pactl info | grep -E 'Server Name|Default Sink'
pactl list short sinks
paplay /usr/share/sounds/freedesktop/stereo/complete.oga
```

Expected results:

- `WAYLAND_DISPLAY` names Hyprland's own socket, not an X11 display.
- `vulkaninfo --summary` lists the Mali device, not llvmpipe.
- PulseAudio connects to `tcp:127.0.0.1:4713` and lists `AAudio_sink`.
- The audio command exits successfully and plays through Android.

If `glmark2` is packaged for your mirror, install it and test the Wayland
path directly:

```sh
pacman -S --needed glmark2
glmark2-wayland
```

`glmark2-wayland` must report the Zink/PanVK renderer. No `DISPLAY=:0`,
`glxinfo`, or outer-X11 test is part of this guide. Run it inside `foot` as the
desktop user, with Hyprland's nested socket in `WAYLAND_DISPLAY` (usually
`wayland-1`), not the Android backend's `/tmp/wayland-android/wayland-0`.
At 1280x720 the `build` scene should stay well above 1000 fps; if it sits
in the low hundreds, the session is missing `PANVK_KBASE_DRI3=1` (see the
session environment above) and every present is being read back through
`wl_shm`.
If it reports `Could not initialize canvas`, verify that socket first:

```sh
printf '%s\n' "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
test -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
```

## Updates and troubleshooting

### Reinstall PanVK after a Mesa upgrade

A `pacman` Mesa upgrade installs its own libraries next to the custom ones
without removing them, so the EGL driver can silently load the distribution
build. Check what is actually loaded:

```sh
ls /usr/lib/libgallium-*.so
ldd /usr/lib/libEGL_mesa.so.0.0.0 | grep gallium
```

Only the custom library from this guide's archive (currently
`libgallium-27.0.0-devel.so`) must be listed. If a distribution
`libgallium-26.*` appears, reinstall the archive from the Arch root shell:

```sh
cd /root
tar -xzf panvk-chromium_arch_aarch64.tar.gz -C /
ldconfig
```

To return to distribution Mesa:

```sh
pacman -S mesa libglvnd
pacman -Qkk mesa
```

Start a new session after either operation.

### The Android socket does not appear

From Termux, inspect the runtime directory and Android logs:

```sh
su -c 'ls -l /data/data/com.termux.compositor/cache/wayland-runtime'
su -c 'logcat -d -t 300'
```

Confirm the custom `MainActivity$NativeWayland` APK is installed. The stock
X11-only app does not create this socket.

### Hyprland cannot connect to the Android display

Stop the app and remove its stale socket before restarting the launcher:

```sh
su -c 'am force-stop com.termux.compositor'
su -c 'find /data/data/com.termux.compositor/cache/wayland-runtime -maxdepth 1 -name "wayland-*" -delete'
su -c 'sh /data/local/tmp/start_arch_native_wayland.sh'
```

The launcher already performs this socket cleanup on every normal start.

### Rendering falls back to software

Check the session environment:

```sh
env | grep -E '^(WAYLAND_DISPLAY|XDG_RUNTIME_DIR|LD_PRELOAD|GALLIUM_DRIVER|MESA_LOADER_DRIVER_OVERRIDE|VK_DRIVER_FILES|LIBGL_ALWAYS_SOFTWARE)='
```

Required values include `GALLIUM_DRIVER=zink`, the PanVK ICD path, and the DRM
authentication shim in `LD_PRELOAD`. `LIBGL_ALWAYS_SOFTWARE` must be unset.
Hyprland uses Aquamarine, not wlroots. For backend diagnostics, start it with
`AQ_TRACE=1` and preserve the resulting log.

### Wayland clients present through wl_shm

A session installed from this guide already sets `PANVK_KBASE_DRI3=1` in
section 6, so this should not happen on a fresh install. It applies to
sessions created before the switch existed, or if the variable was dropped
from the launcher.

Symptom: `glmark2-wayland` at 1280x720 sits in the low hundreds of frames
per second instead of above 1000, and the client's CPU time is high.

On kbase, PanVK's Wayland WSI keeps the CPU-visible `wl_shm` path unless
`PANVK_KBASE_DRI3=1` is set: every present then reads the rendered frame back
and copies it into a shared-memory buffer, which costs several milliseconds
per frame. With the switch the WSI presents `zwp_linux_dmabuf_v1` buffers
instead and that copy disappears (measured on Mali-G610: about 370 fps on
`wl_shm` versus 1434 fps in the `build` scene with dmabuf).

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
`~/.start_native_wayland.sh` (section 6) and start a new session.

### The GPU hangs, the session dies, or the device reboots

A failed PanVK submission usually shows up as `VK_ERROR_DEVICE_LOST` and the
nested compositor exits; sometimes the kernel panics and the whole device
reboots. Kernel logs are not available from inside the chroot (`/dev/kmsg` is
not exposed, `dmesg` is blocked, and `pstore` is usually empty), so read the
kbase counters instead:

```sh
su -c 'cat /sys/kernel/debug/mali0/gpu_memory'
```

The `mali0` line is the total page count (4 KiB pages); each `kctx-*` line is
one process with its page count. A healthy desktop stays in the low hundreds
of thousands. The outer compositor's context can grow by roughly 70,000 pages
(about 270 MiB) per second while a client presents frames, so it reaches the
panic range (millions of pages) in under a minute. Closing the offending
client releases the memory within about 30 seconds.

To stop a runaway before it panics the kernel, run this watchdog as root in
Android (not inside the chroot):

```sh
su -c 'cat > /data/local/tmp/gpuwatch.sh' <<'EOF'
#!/system/bin/sh
# Kill the nested session before the outer compositor's GPU memory
# reaches the kernel-panic range.
SOFT=1000000     # 4 GiB held by the outer compositor
HARD=1800000     # 7 GiB: stop the compositor too
while :; do
  d=$(cat /sys/kernel/debug/mali0/gpu_memory)
  outer=$(printf '%s\n' "$d" | grep -E 'wayland-host|compositor' | awk '{print $NF}' | sort -n | tail -1)
  total=$(printf '%s\n' "$d" | awk '/^mali0/{print $2}')
  [ -z "$outer" ] && outer=0
  if [ "$outer" -ge "$HARD" ] || [ "$total" -ge 2600000 ]; then
    pkill -9 -x wayland-host
    am force-stop com.termux.compositor
    break
  fi
  if [ "$outer" -ge "$SOFT" ]; then
    pkill -9 -x Hyprland
    pkill -9 -x sway
    break
  fi
  sleep 2
done
EOF
su -c 'chmod 700 /data/local/tmp/gpuwatch.sh'
su -c 'nohup /system/bin/sh /data/local/tmp/gpuwatch.sh >/dev/null 2>&1 &'
```

The limits are conservative for a 16 GB device; lower them on smaller ones.
For post-mortem logs, `MESA_LOG_FILE_AUTO=1` (set by the launcher) keeps one
Mesa log per process in `/tmp` after the terminal is gone; inspect the newest
`mesa_*.log` files there.

### DNS or D-Bus fails

The launcher writes `nameserver 1.1.1.1` to `/etc/resolv.conf` and creates a
machine ID when needed. To repair the machine ID manually as Arch root:

```sh
dbus-uuidgen > /etc/machine-id
systemd-sysusers
```

## Sources

- Native Android backend: <https://github.com/Shiraishi-Arata/termux-x11>
- Hyprland: <https://github.com/hyprwm/Hyprland>
- Aquamarine: <https://github.com/hyprwm/aquamarine>
- PanVK source: <https://github.com/Shiraishi-Arata/mesa-for-android-container/tree/custom/panvk-chromium>
- PanVK archive: <https://github.com/Shiraishi-Arata/chroot/releases/download/panvk/panvk-chromium_arch_aarch64.tar.gz>
