# Fedora 45 + KDE Plasma X11 + PanVK on Android

A clean, reproducible chroot installation for a rooted ARM64 Android device.
It uses a Fedora 45 root filesystem, Termux:Compositor, KDE Plasma's X11 session, and
Zink on the custom PanVK driver.

The graphics path is the same PanVK driver family verified in the main
`debian.md`. The Fedora package used here is the PanVK build published in the
chroot release. Other Mali models and Android kernels are not guaranteed to
work. This guide intentionally covers only the PanVK/Zink path,
not virgl or software-only Mesa.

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

wget https://github.com/Shiraishi-Arata/chroot/releases/download/rootfs/fedora-45-aarch64-rootfs.tar.gz
wget https://github.com/Shiraishi-Arata/chroot/releases/download/panvk/panvk-chromium_fedora_aarch64.tar.gz
sha256sum fedora-45-aarch64-rootfs.tar.gz
```

The archive published with this guide has the SHA-256
`90ace3b6b3e7744890ecc116455694d33ea104d4084b924ad90965d963e29495`. A rebuilt or
re-uploaded asset has a different value.

## 3. Extract the Fedora rootfs

Use the same chroot path throughout: `/data/local/tmp/chrootFedora`.
For a reinstall, move or back up an existing installation first; do not extract
over a running desktop.

```sh
su -c 'mkdir -p /data/local/tmp/chrootFedora'
su -c '/system/xbin/bb tar -xpzf /data/data/com.termux/files/home/chroot-setup/fedora-45-aarch64-rootfs.tar.gz -C /data/local/tmp/chrootFedora'
```

Extraction as root preserves file ownership and permissions. Check the result:

```sh
su -c 'test -x /data/local/tmp/chrootFedora/bin/bash'
su -c 'cat /data/local/tmp/chrootFedora/etc/os-release'
```

Copy the PanVK package into the new rootfs for the later driver step:

```sh
su -c 'cp /data/data/com.termux/files/home/chroot-setup/panvk-chromium_fedora_aarch64.tar.gz /data/local/tmp/chrootFedora/root/'
```

## 4. Create the root-shell launcher

This script mounts the required Android filesystems, configures DNS, and opens
a Fedora root shell. It is safe to run again; existing mounts are not
duplicated.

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
ism "$CH/dev/shm" || "$BB" mount -t tmpfs -o size=2G tmpfs "$CH/dev/shm"
mkdir -p "$CH/sdcard"
ism "$CH/sdcard"  || "$BB" mount --bind /sdcard "$CH/sdcard"
mkdir -p "$CH/tmp"
# $CH/tmp can itself be a mount point, so check for the Termux tmp bind
# specifically instead of "is anything mounted here".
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

The remaining commands in sections 5 and 6 run inside Fedora as root.

## 5. Configure Fedora and install Plasma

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
  dbus-daemon dbus-tools dbus-x11 pulseaudio-utils pulseaudio-libs
```

### Android network groups

Android's network permissions are group-based. These groups let `dnf` and the
desktop user access the network inside the chroot.

```sh
getent group aid_inet >/dev/null || groupadd -g 3003 aid_inet
getent group aid_net_raw >/dev/null || groupadd -g 3004 aid_net_raw
```

### Locale

```sh
printf '%s\n' 'LANG=en_US.UTF-8' > /etc/locale.conf
```

`C.UTF-8` also works and needs no language pack.

### Time zone

```sh
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
```

`timedatectl` is not available because systemd is not running in the chroot.

### Desktop user

The launchers below use `arata`. If you choose another name, change both this
step and `USERNAME=` in the Plasma launcher.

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

### KDE Plasma and verification tools

```sh
dnf install -y plasma-desktop plasma-workspace-x11 kwin-x11 konsole dolphin \
  mesa-dri-drivers mesa-vulkan-drivers mesa-libGL mesa-libEGL mesa-libgbm \
  vulkan-tools glx-utils egl-utils glmark2 \
  xclip xrandr xdpyinfo xwininfo dejavu-sans-fonts dejavu-sans-mono-fonts
command -v startplasma-x11
```

The last command must print a path; `startplasma-x11` is provided by
`plasma-workspace-x11`. This guide uses Plasma X11 deliberately; Termux:Compositor is
an X server, not a Wayland compositor.

### SELinux

The chroot runs under Android's SELinux policy, not Fedora's. If a package
installs `selinux-policy`, disable Fedora's relabeling:

```sh
[ -f /etc/selinux/config ] && sed -i 's/^SELINUX=.*/SELINUX=disabled/' /etc/selinux/config
```

Do not run `restorecon` inside the chroot.

## 6. Install the custom PanVK/Zink stack

Still inside Fedora as root, extract the native package and refresh the dynamic
linker cache:

```sh
cd /root
tar -xzf panvk-chromium_fedora_aarch64.tar.gz -C /
ldconfig
```

The package installs the complete PanVK, Zink, EGL, and GLX stack under
`/usr/lib64` and the PanVK ICD manifest under `/usr/share/vulkan/icd.d/`. The
session launcher below selects that ICD explicitly. No checksum verification is
performed. Keep the archive for reinstallation if a later Fedora Mesa upgrade
replaces these files.

Exit the Fedora root shell and return to Termux:

```sh
exit
```

## 7. Create the Plasma launchers

### Root-side session launcher

Create `/data/local/tmp/start_fedora_plasma.sh` from Termux:

```sh
su -c 'cat > /data/local/tmp/start_fedora_plasma.sh' <<'EOF'
#!/bin/sh
CH=/data/local/tmp/chrootFedora
TTMP=/data/data/com.termux/files/usr/tmp
BB=/system/xbin/bb
USERNAME=arata
ism() { grep -q " $1 " /proc/mounts; }

ism "$CH/dev"     || "$BB" mount --bind /dev "$CH/dev"
ism "$CH/dev/pts" || "$BB" mount -t devpts devpts "$CH/dev/pts"
mkdir -p "$CH/proc" "$CH/sys"
ism "$CH/proc"    || "$BB" mount -t proc proc "$CH/proc"
ism "$CH/sys"     || "$BB" mount --bind /sys "$CH/sys"
mkdir -p "$CH/dev/shm"
ism "$CH/dev/shm" || "$BB" mount -t tmpfs -o size=2G tmpfs "$CH/dev/shm"
mkdir -p "$CH/sdcard"
ism "$CH/sdcard"  || "$BB" mount --bind /sdcard "$CH/sdcard"
grep -qF "$TTMP $CH/tmp" /proc/mounts || "$BB" mount --bind "$TTMP" "$CH/tmp"

chmod 1777 "$CH/tmp"
chmod 666 "$CH/dev/fuse" 2>/dev/null || true

rm -f "$CH/etc/resolv.conf"
printf '%s\n' 'nameserver 1.1.1.1' > "$CH/etc/resolv.conf"

# These expressions must be expanded inside the chroot, not by Android's shell.
# shellcheck disable=SC2016
"$BB" chroot "$CH" /bin/sh -c '
  export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  [ -s /etc/machine-id ] || od -An -N16 -tx1 /dev/urandom | tr -d " \n" > /etc/machine-id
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
su -c 'chmod 700 /data/local/tmp/start_fedora_plasma.sh'
```

`PANVK_CSF_DESC_DIRTY=0` disables the driver's per-stage descriptor-table
optimization, which leaves stale entries on this GPU stack and causes
translation faults and visual corruption. The `PANVK_KBASE_HEAP_*` variables
disable heap renewal and cap the tiler heap at 400 chunks of 1 MiB per Vulkan
context, with only 32 MiB committed up front. See the fixed-heap note in
`debian.md` for the memory tradeoff. If CSG translation faults appear under
heavy tiling, raise the initial value.

### Termux-side launcher

Create `~/fedora-plasma.sh` as the normal Termux user:

```sh
cat > ~/fedora-plasma.sh <<'EOF'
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
exec su -c 'sh /data/local/tmp/start_fedora_plasma.sh'
EOF
chmod 700 ~/fedora-plasma.sh
```

## 8. Start and verify

Starting the launcher stops the existing Termux:Compositor and PulseAudio processes,
so save work in graphical applications first.

```sh
~/fedora-plasma.sh
```

The Termux:Compositor app should open into Plasma. Inside a Konsole terminal, logged
in as `arata`, run:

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

Expected results:

- `pactl info` connects to `tcp:127.0.0.1:4713` and reports
  `Default Sink: AAudio_sink`; `paplay` must play through Android audio.
- `xclip` prints the Android clipboard text.
- The environment check prints `PANVK_CSF_DESC_DIRTY=0`,
  `PANVK_KBASE_HEAP_CHUNKS=32,400` and both renewal values as `0`.
- Vulkan selects the Mali device, not llvmpipe.
- GLX reports `direct rendering: Yes` and Zink as the renderer.
- No `failed to create dri2 screen`, `drisw`, or QtQuick software fallback
  errors appear.

KWin compositing starts with Plasma. Confirm that it is active:

```sh
dbus-send --session --print-reply --dest=org.kde.KWin /Compositor \
  org.freedesktop.DBus.Properties.Get \
  string:org.kde.kwin.Compositing string:active
```

The reply must contain `boolean true`. If compositing produces a black screen,
press <kbd>Shift</kbd>+<kbd>Alt</kbd>+<kbd>F12</kbd> to toggle it off and
disable it for later logins:

```sh
kwriteconfig6 --file kwinrc --group Compositing --key Enabled false
```

## Updates and rollback

### After a Fedora Mesa upgrade

`dnf upgrade` can replace files from the custom stack. Reinstall the same
archive from the Fedora root shell:

```sh
cd /root
tar -xzf panvk-chromium_fedora_aarch64.tar.gz -C /
ldconfig
```

Start a new login session afterwards.

### Restore distribution Mesa

Reinstall the Fedora Mesa packages and remove the custom PanVK variables from
`.start_plasma.sh`:

```sh
dnf reinstall -y mesa-dri-drivers mesa-vulkan-drivers mesa-libGL mesa-libEGL
```

Start a new login session after rollback. The custom stack does not include
the Gallium llvmpipe/swrast fallback; do not force `GALLIUM_DRIVER=llvmpipe` or
`LIBGL_ALWAYS_SOFTWARE=1` with it.

## Troubleshooting

### DNS fails

Check `/etc/resolv.conf` inside Fedora. The launchers replace it with a regular
file containing `nameserver 1.1.1.1`. If names still fail while
`ping 1.1.1.1` works, verify `/etc/nsswitch.conf` contains `hosts: files dns`.

### `dnf` fails with a GPG check error

Import the Fedora 45 AArch64 key:

```sh
rpm --import /usr/share/pki/rpm-gpg/RPM-GPG-KEY-fedora-45-aarch64
```

### `dnf` reports a lock

Another `dnf` process is still running. Wait for it, or check with
`pgrep -a dnf5`, terminate the stale process, and retry. Do not delete the
rpmdb lock while a transaction is writing.

### `sudo` reports a setuid error

Some Android `/data` mounts use `nosuid`. If the device and root-manager setup
permit it, remount until reboot:

```sh
su -c 'mount -o remount,suid /data'
```

Only apply this if the error actually occurs. The installation steps run as
root and do not require `sudo`.

### `systemctl` does not work

There is no systemd init in a chroot. The launchers start D-Bus manually with
`dbus-daemon --system --fork`.

### EGL/GLX tries `drisw` or QtQuick falls back to software

Confirm the session environment inside Plasma:

```sh
env | grep -E 'LIBGL|GALLIUM_DRIVER|MESA_LOADER_DRIVER_OVERRIDE|VK_DRIVER_FILES|QT_QUICK_BACKEND'
```

Expected values include `GALLIUM_DRIVER=zink`,
`MESA_LOADER_DRIVER_OVERRIDE=zink`, the PanVK ICD path,
`PANVK_CSF_DESC_DIRTY=0`, and `QT_QUICK_BACKEND=opengl`. No
`LIBGL_ALWAYS_SOFTWARE` value should be present.

### Vulkan lists both Mali and llvmpipe

Ensure this exact ICD selection is present in the session:

```sh
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/panfrost_icd.aarch64.json
```

Then start a new desktop session.

### Black screen or immediate exit

Inspect the logs from Termux:

```sh
cat ~/x11.log
cat ~/pulse.log
su -c 'sh /data/local/tmp/start_fedora_plasma.sh'
```

The last command runs Plasma in the foreground and preserves its error output.
Also verify `command -v startplasma-x11` inside Fedora and that the `arata`
user exists.

### Locale warnings

Install the language pack (`dnf install glibc-langpack-en`) or use `C.UTF-8`.

## Sources

- Termux:Compositor: <https://github.com/Shiraishi-Arata/termux-x11>
- Fedora rootfs: <https://github.com/Shiraishi-Arata/chroot/releases/download/rootfs/fedora-45-aarch64-rootfs.tar.gz>
- Mesa PanVK fork and Fedora CI build:
  <https://github.com/Shiraishi-Arata/mesa-for-android-container>
- Fedora: <https://fedoraproject.org/>
