# Debian 13 + KDE Plasma X11 + PanVK on Android

A clean, reproducible chroot installation for a rooted ARM64 Android device.
It uses a Debian 13 root filesystem, Termux:Compositor, KDE Plasma's X11 session, and
Zink on the custom PanVK driver.

The graphics path was verified on Mali-G610 MC4 devices. Other Mali models and
Android kernels are not guaranteed to work. This guide intentionally covers
only the tested PanVK/Zink path, not virgl or software-only Mesa.

## Requirements

- A rooted ARM64 Android device with Magisk or KernelSU.
- At least 8 GB free in `/data`; more is recommended for applications.
- BusyBox at `/system/xbin/bb`, with `mount` and `tar` support.
- Termux from F-Droid or its GitHub releases, not the obsolete Play Store build.
- The Termux:Compositor Android app (`com.termux.compositor`) and its companion
  package, from the
  [debug build workflow](https://github.com/Shiraishi-Arata/termux-x11/actions/workflows/debug_build.yml).
- Network access to download the release archives.
- Root access granted to Termux.

A chroot uses the Android kernel directly. It avoids proot's syscall overhead,
but X11 presentation still has a readback cost; this is not zero-copy native
Android rendering.

## 1. Prepare Termux

Run as the normal Termux user:

```sh
pkg update
pkg install x11-repo
pkg install root-repo
pkg install xkeyboard-config pulseaudio wget tar tsu
```

Download `termux-compositor-universal-debug.apk` and the `termux-companion
packages` archive from a successful run of the
[debug build workflow](https://github.com/Shiraishi-Arata/termux-x11/actions/workflows/debug_build.yml),
install the APK, then install the companion package (the `termux-compositor`
command comes from it):

```sh
dpkg -i termux-compositor-*-all.deb
command -v termux-compositor
```

## 2. Download the archives

```sh
mkdir -p ~/chroot-setup
cd ~/chroot-setup

wget https://github.com/Shiraishi-Arata/chroot/releases/download/rootfs/debian-trixie-arm64-rootfs.tar.gz
wget https://github.com/Shiraishi-Arata/chroot/releases/download/panvk/panvk-chromium_debian_aarch64.tar.gz
```

## 3. Extract the Debian rootfs

Use the same chroot path throughout: `/data/local/tmp/chrootDebian`.
For a reinstall, move or back up an existing installation first; do not extract
over a running desktop.

```sh
su -c 'mkdir -p /data/local/tmp/chrootDebian'
su -c '/system/xbin/bb tar -xpzf /data/data/com.termux/files/home/chroot-setup/debian-trixie-arm64-rootfs.tar.gz -C /data/local/tmp/chrootDebian'
```

Extraction as root preserves file ownership and permissions. Check the result:

```sh
su -c 'test -x /data/local/tmp/chrootDebian/bin/bash'
su -c 'cat /data/local/tmp/chrootDebian/etc/os-release'
```

Copy the PanVK package into the new rootfs for the later driver step:

```sh
su -c 'cp /data/data/com.termux/files/home/chroot-setup/panvk-chromium_debian_aarch64.tar.gz /data/local/tmp/chrootDebian/root/'
```

## 4. Create the root-shell launcher

This script mounts the required Android filesystems, configures DNS, and opens
a Debian root shell. It is safe to run again; existing mounts are not duplicated.

```sh
su -c 'cat > /data/local/tmp/debian_shell.sh' <<'EOF'
#!/bin/sh
CH=/data/local/tmp/chrootDebian
TTMP=/data/data/com.termux/files/usr/tmp
BB=/system/xbin/bb
ism() { grep -q " $1 " /proc/mounts; }

ism "$CH/dev"     || "$BB" mount --bind /dev "$CH/dev"
ism "$CH/dev/pts" || "$BB" mount -t devpts devpts "$CH/dev/pts"
ism "$CH/proc"    || "$BB" mount -t proc proc "$CH/proc"
ism "$CH/sys"     || "$BB" mount --bind /sys "$CH/sys"
mkdir -p "$CH/dev/shm"
ism "$CH/dev/shm" || "$BB" mount -t tmpfs -o size=2G tmpfs "$CH/dev/shm"
mkdir -p "$CH/sdcard"
ism "$CH/sdcard"  || "$BB" mount --bind /sdcard "$CH/sdcard"
mkdir -p "$CH/tmp"
# $CH/tmp can itself be a mount point, so check for the Termux tmp bind
# specifically instead of "is anything mounted here".
grep -qF "$TTMP $CH/tmp" /proc/mounts || "$BB" mount --bind "$TTMP" "$CH/tmp"

chmod 1777 $CH/tmp

rm -f "$CH/etc/resolv.conf"
printf '%s\n' 'nameserver 1.1.1.1' > "$CH/etc/resolv.conf"

exec "$BB" chroot "$CH" /usr/bin/env -i HOME=/root TERM="$TERM" \
  PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  /bin/bash -l
EOF
su -c 'chmod 700 /data/local/tmp/debian_shell.sh'
```

Enter Debian:

```sh
su -c 'sh /data/local/tmp/debian_shell.sh'
```

The remaining commands in sections 5 and 6 run inside Debian as root.

## 5. Configure Debian and install Plasma

### Base packages

```sh
apt update
apt full-upgrade -y
apt install -y sudo locales dbus dbus-x11 nano wget ca-certificates \
  pulseaudio-utils libpulse0 xclip x11-xserver-utils xdg-utils
```

Run the full system upgrade before installing the custom Mesa package. A later
Mesa package upgrade can otherwise overwrite part of the custom stack.

### Android network groups

Android's network permissions are group-based. These groups let `apt` and the
desktop user access the network inside the chroot.

```sh
getent group aid_inet >/dev/null || groupadd -g 3003 aid_inet
getent group aid_net_raw >/dev/null || groupadd -g 3004 aid_net_raw
usermod -g aid_inet _apt
```

### Locale

```sh
sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen
printf '%s\n' 'LANG=en_US.UTF-8' > /etc/default/locale
```

### Time zone

```sh
sudo dpkg-reconfigure tzdata
```

### Desktop user

The launcher below uses `arata`. If you choose another name, change both this
step and `USERNAME=` in the Plasma launcher.

```sh
adduser arata
usermod -aG sudo,audio,video,aid_inet,aid_net_raw arata
```

### D-Bus machine ID

```sh
[ "$(wc -c < /etc/machine-id 2>/dev/null || echo 0)" -ge 32 ] \
  || dbus-uuidgen > /etc/machine-id
```

### KDE Plasma and verification tools

```sh
apt install -y kde-plasma-desktop kwin-x11 vulkan-tools mesa-utils glmark2
command -v startplasma-x11
```

The last command must print a path. This guide uses Plasma X11 deliberately;
Termux:Compositor is an X server, not a Wayland compositor.

## 6. Install the custom PanVK/Zink stack

Still inside Debian as root, extract the native package and refresh the dynamic
linker cache:

```sh
cd /root
tar -xzf panvk-chromium_debian_aarch64.tar.gz -C /
ldconfig
```

The package installs the complete PanVK, Zink, EGL, and GLX stack and the
PanVK ICD manifest. The session launcher below selects the ICD explicitly. No
checksum verification is performed. Keep the archive for reinstallation if a
later Debian Mesa upgrade replaces these files.

Exit the Debian root shell and return to Termux:

```sh
exit
```

## 7. Create the Plasma launchers

### Root-side session launcher

Create `/data/local/tmp/start_debian_plasma.sh` from Termux:

```sh
su -c 'cat > /data/local/tmp/start_debian_plasma.sh' <<'EOF'
#!/bin/sh
CH=/data/local/tmp/chrootDebian
TTMP=/data/data/com.termux/files/usr/tmp
BB=/system/xbin/bb
USERNAME=arata
ism() { grep -q " $1 " /proc/mounts; }

ism "$CH/dev"     || "$BB" mount --bind /dev "$CH/dev"
ism "$CH/dev/pts" || "$BB" mount -t devpts devpts "$CH/dev/pts"
ism "$CH/proc"    || "$BB" mount -t proc proc "$CH/proc"
ism "$CH/sys"     || "$BB" mount --bind /sys "$CH/sys"
mkdir -p "$CH/dev/shm"
ism "$CH/dev/shm" || "$BB" mount -t tmpfs -o size=2G tmpfs "$CH/dev/shm"
mkdir -p "$CH/sdcard"
ism "$CH/sdcard"  || "$BB" mount --bind /sdcard "$CH/sdcard"
mkdir -p "$CH/tmp"
# $CH/tmp can itself be a mount point, so check for the Termux tmp bind
# specifically instead of "is anything mounted here".
grep -qF "$TTMP $CH/tmp" /proc/mounts || "$BB" mount --bind "$TTMP" "$CH/tmp"

chmod 1777 $CH/tmp
chmod 666 $CH/dev/fuse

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

S=$CH/home/$USERNAME/.start_plasma.sh
cat > "$S" <<'PLASMA_EOF'
#!/bin/sh
XDG_RUNTIME_DIR="/tmp/runtime-$(id -u)"
export XDG_RUNTIME_DIR
rm -rf "$XDG_RUNTIME_DIR/dbus-1"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

export DISPLAY=:0
export PULSE_SERVER=tcp:127.0.0.1:4713
export XDG_SESSION_TYPE=x11
export XDG_CURRENT_DESKTOP=KDE
export KDE_FULL_SESSION=true

unset LIBGL_ALWAYS_SOFTWARE LIBGL_KOPPER_DISABLE
unset MESA_GL_VERSION_OVERRIDE MESA_GLSL_VERSION_OVERRIDE
export MESA_LOADER_DRIVER_OVERRIDE=zink
export GALLIUM_DRIVER=zink
# Avoid stale per-stage CSF descriptor tables (Minecraft/UI corruption).
# The driver enables this optimization unless it is explicitly disabled.
export PANVK_CSF_DESC_DIRTY=0
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/panfrost_icd.aarch64.json
export VK_ICD_FILENAMES="$VK_DRIVER_FILES"

# Mali-G610: 400 MiB tiler-heap ceiling per Vulkan context, 32 MiB committed
# up front; the heap grows on demand up to the same ceiling.
export PANVK_KBASE_HEAP_CHUNKS=32,400
export PANVK_KBASE_HEAP_RENEW_INTERVAL=0
export PANVK_KBASE_HEAP_RENEW_WORK=0

export QT_QUICK_BACKEND=opengl

# Start KWin's OpenGL compositor with the Plasma session.
kwriteconfig6 --file kwinrc --group Compositing --key Enabled true
kwriteconfig6 --file startkderc --group General --key systemdBoot false

exec dbus-launch --exit-with-session startplasma-x11
PLASMA_EOF

chmod 700 "$S"
"$BB" chroot "$CH" /bin/chown "$USERNAME:$USERNAME" "/home/$USERNAME/.start_plasma.sh"
exec "$BB" chroot "$CH" /bin/su - "$USERNAME" -c "/home/$USERNAME/.start_plasma.sh"
EOF
su -c 'chmod 700 /data/local/tmp/start_debian_plasma.sh'
```

`PANVK_CSF_DESC_DIRTY=0` disables the driver's per-stage descriptor-table
optimization, which leaves stale entries on this GPU stack and causes
translation faults and visual corruption. The three `PANVK_KBASE_HEAP_*`
variables disable heap renewal and cap the tiler heap at 400 chunks of 1 MiB
per Vulkan context. The first number is what
is committed when the context is created: `32,400` reserves 32 MiB and grows
on demand to the same 400 MiB ceiling. `400,400` would commit the full heap in
every Vulkan process; a Plasma session with KWin, apps, and helpers can run
many of them and reserve several gigabytes before any buffer exists. If CSG
translation faults appear under heavy tiling, raise the initial value again.

### Termux-side launcher

Create `~/debian-plasma.sh` as the normal Termux user:

```sh
cat > ~/debian-plasma.sh <<'EOF'
#!/bin/bash
export XDG_RUNTIME_DIR="$HOME/.runtime"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"
su -c "chown $(id -u):$(id -g) $PREFIX/tmp; chmod 1777 $PREFIX/tmp"

pkill -f com.termux.compositor 2>/dev/null || true
pkill pulseaudio 2>/dev/null || true
# The X socket directory is sticky and the socket may belong to another uid
# (e.g. a stale Xwayland from the chroot), so remove it as root.
su -c "rm -f $PREFIX/tmp/.X0-lock $PREFIX/tmp/.X11-unix/X0"
sleep 1

termux-compositor :0 -ac > "$HOME/x11.log" 2>&1 &
X11PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do
  [ -S "$PREFIX/tmp/.X11-unix/X0" ] && break
  sleep 0.5
done
if ! kill -0 "$X11PID" 2>/dev/null || [ ! -S "$PREFIX/tmp/.X11-unix/X0" ]; then
  printf '%s\n' 'termux-compositor failed; inspect ~/x11.log' >&2
  exit 1
fi
# Android may block the background activity launch from the server broadcast,
# so bring the display to the foreground explicitly.
am start --user 0 -f 0x10000000 \
  -n com.termux.compositor/com.termux.compositor.MainActivity >/dev/null 2>&1

# PulseAudio runs in Termux and uses Android's AAudio output. The chroot
# connects to it over TCP; a Unix socket would not be visible in the chroot.
export PULSE_SERVER=tcp:127.0.0.1:4713
export PULSE_RUNTIME_PATH="$PREFIX/tmp/pulse-runtime"
PULSE_CONFIG="$HOME/.config/pulse/android.pa"
mkdir -p "$(dirname "$PULSE_CONFIG")" "$PULSE_RUNTIME_PATH"
chmod 700 "$PULSE_RUNTIME_PATH"
cat > "$PULSE_CONFIG" <<'PULSE_EOF'
load-module module-native-protocol-tcp auth-ip-acl=127.0.0.1 auth-anonymous=1
load-module module-aaudio-sink sink_name=AAudio_sink
set-default-sink AAudio_sink
PULSE_EOF

pkill -x pulseaudio 2>/dev/null || true
rm -rf "$PULSE_RUNTIME_PATH"
mkdir -p "$PULSE_RUNTIME_PATH"
chmod 700 "$PULSE_RUNTIME_PATH"
pulseaudio --daemonize=no --exit-idle-time=-1 --file="$PULSE_CONFIG" \
  > "$HOME/pulse.log" 2>&1 &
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

chmod 1777 "$PREFIX/tmp"
exec su -c 'sh /data/local/tmp/start_debian_plasma.sh'
EOF
chmod 700 ~/debian-plasma.sh
```

## 8. Start and verify

Starting the launcher stops the existing Termux:Compositor and PulseAudio processes,
so save work in graphical applications first.

```sh
~/debian-plasma.sh
```

The Termux:Compositor app should open into Plasma. Inside a KDE terminal, logged in as
`arata`, run:

```sh
pactl info | grep -E 'Server Name|Default Sink'
pactl list short sinks
pactl get-sink-mute AAudio_sink
paplay /usr/share/sounds/freedesktop/stereo/complete.oga
DISPLAY=:0 xclip -selection clipboard -target UTF8_STRING -out
vulkaninfo --summary
eglinfo -B
glxinfo -B
glmark2 --size 1280x720 -b terrain:duration=5

# Confirm the PanVK settings in the session.
env | grep -E '^PANVK_(CSF_DESC_DIRTY|KBASE_HEAP_(CHUNKS|RENEW_INTERVAL|RENEW_WORK))='
```

The environment check must print `PANVK_CSF_DESC_DIRTY=0`,
`PANVK_KBASE_HEAP_CHUNKS=32,400` and both renewal values as `0`. Newer driver
builds have these heap behaviors by default, so the heap variables are
optional there; keep `PANVK_CSF_DESC_DIRTY=0` to avoid descriptor-table
corruption.

Expected results on the tested Mali-G610 setup:

- `pactl info` connects to `tcp:127.0.0.1:4713` and reports
  `Default Sink: AAudio_sink`; `pactl list short sinks` must list
  `AAudio_sink`. `paplay` must exit successfully and produce Android audio.
- `DISPLAY=:0 xclip -selection clipboard -target UTF8_STRING -out` prints the
  Android clipboard text. Copy a different value on Android and run it again
  to verify the live sync.
- Vulkan selects `Mali-G610 MC4`, not llvmpipe.
- EGL initializes the X11, surfaceless, and device platforms.
- GLX reports `direct rendering: Yes` and `Accelerated: yes`.
- OpenGL reports Zink with `MESA_PANVK` and the package's Mesa revision.
- No `failed to create dri2 screen`, `drisw`, QtQuick software fallback, or
  `GL_EXT_shader_texture_lod` errors appear.

KWin compositing starts with Plasma and uses OpenGL through the same Zink/PanVK
stack. Confirm that the compositor is active:

```sh
qdbus6 org.kde.KWin /Compositor org.freedesktop.DBus.Properties.Get \
  org.kde.kwin.Compositing active
```

The command must print `true`. KWin's support information should report
`Compositing Type: OpenGL` and the Zink/PanVK renderer:

```sh
qdbus6 org.kde.KWin /KWin org.kde.KWin.supportInformation
```

Compositing was verified on Mali-G610 with Mesa 27.0.0-devel (`26edc08032`),
using OpenGL 2 shaders over GLX; no additional `KWIN_*` overrides were needed.
Other Mesa builds, including the pinned archive, still require the checks above.

If enabling compositing produces a black screen on another device, press
<kbd>Shift</kbd>+<kbd>Alt</kbd>+<kbd>F12</kbd> to toggle the compositor off.
Disable it on subsequent logins with:

```sh
kwriteconfig6 --file kwinrc --group Compositing --key Enabled false
```

Then start a new desktop session and inspect the logs as described below.

## Updates and rollback

### After a Debian Mesa upgrade

If `apt` replaces Mesa files, reinstall the same verified archive from the
Debian root shell:

```sh
cd /root
tar -xzf panvk-chromium_debian_aarch64.tar.gz -C /
ldconfig
```

Start a new login session afterwards.

### Restore distribution Mesa

Reinstall the distribution's Mesa packages and remove the custom PanVK
variables from `.start_plasma.sh`:

```sh
apt install --reinstall mesa-vulkan-drivers libgl1-mesa-dri \
  libegl1 libgl1 libglx-mesa0 libgles2 libglvnd0
```

Start a new login session after rollback. The PanVK package does not include
the Gallium llvmpipe/swrast fallback; do not force `GALLIUM_DRIVER=llvmpipe` or
`LIBGL_ALWAYS_SOFTWARE=1` with this custom stack.

## Troubleshooting

### `apt` fails only for `_apt` or the desktop user

Recheck the `aid_inet` and `aid_net_raw` group steps, then start a new login
session. Android network group changes do not retrofit existing processes.

### DNS fails

Check `/etc/resolv.conf` inside Debian. Both launchers replace a dangling
symlink with a regular file containing `nameserver 1.1.1.1`.

### D-Bus reports an empty machine ID

Run this as Debian root:

```sh
dbus-uuidgen > /etc/machine-id
```

Then restart the desktop.

### EGL/GLX tries `drisw` or QtQuick falls back to software

Do not reuse an older `GPU=soft` launcher. The launcher in this guide removes
software overrides and selects Zink for the entire Plasma session. Start a new
desktop session after changing it.

In a KDE terminal, the following must not print software overrides:

```sh
env | grep -E 'LIBGL|GALLIUM_DRIVER|MESA_LOADER_DRIVER_OVERRIDE|VK_DRIVER_FILES|QT_QUICK_BACKEND'
```

Expected values include `GALLIUM_DRIVER=zink`,
`MESA_LOADER_DRIVER_OVERRIDE=zink`, the PanVK ICD path, and
`QT_QUICK_BACKEND=opengl`. No `LIBGL_ALWAYS_SOFTWARE` or
`LIBGL_KOPPER_DISABLE` value should be present.

### Vulkan lists both Mali and llvmpipe

Ensure this exact ICD selection is present in the session:

```sh
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/panfrost_icd.aarch64.json
```

Then open a new desktop session.

### Black screen or immediate exit

Inspect the logs from Termux:

```sh
cat ~/x11.log
cat ~/pulse.log
su -c 'sh /data/local/tmp/start_debian_plasma.sh'
```

The last command runs Plasma in the foreground and preserves its error output.
Also verify `command -v startplasma-x11` inside Debian and confirm that the
`arata` user exists.

### `sudo` reports a setuid error

Some Android `/data` mounts use `nosuid`. If the device and root-manager setup
permit it, this can be changed until reboot:

```sh
su -c 'mount -o remount,suid /data'
```

Only apply this if the error actually occurs. The installation steps in this
guide run as root and do not require `sudo`.

### Unrelated desktop warnings

Missing PipeWire, Bluetooth, NetworkManager, polkit, or systemd session services
are separate from EGL/GLX acceleration. They do not indicate a PanVK failure.

## Source and verified revision

- Driver source and build records:
  <https://github.com/Shiraishi-Arata/mesa-for-android-container/tree/custom/panvk-chromium>
- Native Debian package:
  <https://github.com/Shiraishi-Arata/chroot/releases/download/panvk/panvk-chromium_debian_aarch64.tar.gz>
- The Debian build and compiler tests passed in
  [workflow run 49042960494](https://github.com/Shiraishi-Arata/mesa-for-android-container/actions/runs/49042960494).
- Tested renderer: `zink Vulkan 1.4 (Mali-G610 MC4 / MESA_PANVK)`.
- Verified on two Debian 13 chroot installations with KDE Plasma X11 or
  Chromium/Electron workloads. This is not a claim that every application or
  Mali GPU is supported.
