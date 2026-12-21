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
- The custom Termux:X11 APK with `MainActivity$NativeWayland`. Open the
  [build workflow](https://github.com/Shiraishi-Arata/termux-x11/actions/workflows/debug_build.yml),
  select the latest successful run, download `termux-x11-universal-debug`,
  unzip it, and install `termux-x11-universal-debug.apk`. If Android reports a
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

The `termux-x11-nightly` package and an outer X server are not required.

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
[ "$(wc -c < /etc/machine-id 2>/dev/null || echo 0)" -ge 32 ] \
  || tr -d - < /proc/sys/kernel/random/uuid > /etc/machine-id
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
set $mod Mod4
set $term foot
font pango:DejaVu Sans Mono 9

exec waybar
exec ~/.local/bin/wayland-clipboard-sync outer
exec ~/.local/bin/wayland-clipboard-sync nested

bindsym $mod+Return exec $term
bindsym $mod+d exec wmenu-run
bindsym $mod+Shift+q kill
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

This launcher starts the Android Wayland host, binds its socket into the
chroot, and starts Sway with PanVK. Running it again restarts the desktop, so
save work first.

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

# Restart the previous desktop and its display host.
in_chroot "pkill -9 -x sway" 2>/dev/null || true
"$BB" pkill -x wayland-host 2>/dev/null || true
sleep 1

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

rm -f "$CH/etc/resolv.conf"
printf '%s\n' 'nameserver 1.1.1.1' > "$CH/etc/resolv.conf"

"$BB" chroot "$CH" /bin/sh -c '
  export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  [ "$(wc -c < /etc/machine-id 2>/dev/null || echo 0)" -ge 32 ] \
    || tr -d - < /proc/sys/kernel/random/uuid > /etc/machine-id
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
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/panfrost_icd.aarch64.json
export VK_ICD_FILENAMES="$VK_DRIVER_FILES"
# Mali-G610: 400 MiB tiler-heap ceiling per Vulkan context, 32 MiB committed
# up front; the heap grows on demand up to the same ceiling.
export PANVK_KBASE_HEAP_CHUNKS=32,400
export PANVK_KBASE_HEAP_RENEW_INTERVAL=0
export PANVK_KBASE_HEAP_RENEW_WORK=0
# Run Sway nested in the Android Wayland session instead of taking DRM.
export WLR_BACKENDS=wayland

exec dbus-run-session sway
SWAY_EOF
chmod 700 "$S"
"$BB" chroot "$CH" /bin/chown "$USERNAME:$USERNAME" "/home/$USERNAME/.start_sway.sh"
exec "$BB" chroot "$CH" /bin/su - "$USERNAME" -c "/home/$USERNAME/.start_sway.sh"
EOF
su -c 'chmod 700 /data/local/tmp/start_fedora_native_wayland.sh'
```

The `PANVK_KBASE_HEAP_*` variables keep heap replacement disabled and cap the
tiler heap at 400 chunks of 1 MiB per Vulkan context, committing 32 MiB up
front. See the fixed-heap note in `debian.md` for the memory tradeoff.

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
exec su -c 'sh /data/local/tmp/start_fedora_native_wayland.sh'
EOF
chmod 700 ~/fedora-wayland.sh
```

The sink list printed by the launcher must include `AAudio_sink`.

Start the complete session from Termux:

```sh
~/fedora-wayland.sh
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
```

Expected results:

- `WAYLAND_DISPLAY` is `wayland-0`, Sway's own socket, not the Android
  backend's absolute path.
- `swaymsg` answers and `wayland-info` lists the nested compositor globals.
- `vulkaninfo --summary` lists the Mali device, not llvmpipe.
- PulseAudio connects to `tcp:127.0.0.1:4713` and lists `AAudio_sink`.
- `glmark2-wayland` reports the Zink/PanVK renderer.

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

Stop the app, remove stale sockets, and restart the launcher:

```sh
su -c 'am force-stop com.termux.compositor'
su -c 'find /data/data/com.termux.compositor/cache/wayland-runtime -maxdepth 1 -name "wayland-*" -delete'
su -c 'sh /data/local/tmp/start_fedora_native_wayland.sh'
```

### Sway fails with a DRM or input error

Sway must run nested, not on a DRM device. Check that the session script sets
`WLR_BACKENDS=wayland`, and that `WAYLAND_DISPLAY` points at the bound Android
socket before starting it.

### Rendering falls back to software

Check the session environment:

```sh
env | grep -E '^(WAYLAND_DISPLAY|XDG_RUNTIME_DIR|GALLIUM_DRIVER|MESA_LOADER_DRIVER_OVERRIDE|VK_DRIVER_FILES|LIBGL_ALWAYS_SOFTWARE)='
```

Required values include `GALLIUM_DRIVER=zink` and the PanVK ICD path.
`LIBGL_ALWAYS_SOFTWARE` must be unset. For backend diagnostics, start Sway with
`WLR_RENDERER_ALLOW_SOFTWARE=1` only temporarily to compare.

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
`wayland/arch.md` can stop a runaway session before it panics the kernel.

### DNS or D-Bus fails

The launcher writes `nameserver 1.1.1.1` and creates a machine ID when needed.
Repair the machine ID manually as Fedora root:

```sh
tr -d - < /proc/sys/kernel/random/uuid > /etc/machine-id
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
