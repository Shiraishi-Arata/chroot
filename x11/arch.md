# Arch Linux ARM + sway (Wayland/XWayland) + PanVK on Android

A clean, reproducible chroot installation for a rooted ARM64 Android device.
It uses an Arch Linux ARM root filesystem, Termux:Compositor, the sway window manager,
XWayland for X11 applications, and Zink on the custom PanVK driver.

The PanVK package in this guide was built for Arch Linux ARM and passed the
build and compiler-test workflow on Mali-compatible AArch64. The graphics path
was verified on Mali-G610 MC4 devices. Other Mali models and Android kernels
are not guaranteed to work.

**Known limitations:**

- **Termux:Compositor is an X server, not a Wayland compositor.** sway runs nested
  inside it using wlroots' X11 backend. Stock wlroots 0.20 refuses to create
  a GPU renderer without a DRM render node that matches the Vulkan device,
  and Mali through `mali_kbase` exposes none - so this guide builds a patched
  wlroots (section 5.1) and uses the Vulkan renderer on PanVK. The compositor
  and Wayland clients are then GPU accelerated. XWayland clients inside sway
  still use llvmpipe because wlroots exposes no DRM fd to Xwayland; an X11
  client can also fail with `glXChooseFBConfig() failed`. The reliable
  accelerated X11 target is the outer Termux:Compositor display (`:0`), not sway's
  nested XWayland display (`:1`). If you need accelerated X11 applications
  inside the desktop, use the X11 window manager fallback at the end of
  section 8.
- The PanVK heap settings below were verified on Mali-G610 MC4 only.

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

wget https://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz
wget https://github.com/Shiraishi-Arata/chroot/releases/download/panvk/panvk-chromium_arch_aarch64.tar.gz
```

## 3. Extract the Arch rootfs

Use the same chroot path throughout: `/data/local/tmp/chrootArch`.
For a reinstall, move or back up an existing installation first; do not extract
over a running desktop.

```sh
su -c 'mkdir -p /data/local/tmp/chrootArch'
su -c '/system/xbin/bb tar -xpzf /data/data/com.termux/files/home/chroot-setup/ArchLinuxARM-aarch64-latest.tar.gz -C /data/local/tmp/chrootArch'
```

Extraction as root preserves file ownership and permissions. Check the result:

```sh
su -c 'test -x /data/local/tmp/chrootArch/usr/bin/bash'
su -c 'cat /data/local/tmp/chrootArch/etc/os-release'
```

If BusyBox `tar` errors on the archive (it is created with bsdtar), install
`bsdtar` in Termux and extract with
`su -c 'LD_LIBRARY_PATH=/data/data/com.termux/files/usr/lib /data/data/com.termux/files/usr/bin/bsdtar -xpf <archive> -C /data/local/tmp/chrootArch'`.

Copy the PanVK package into the new rootfs for the later driver step:

```sh
su -c 'cp /data/data/com.termux/files/home/chroot-setup/panvk-chromium_arch_aarch64.tar.gz /data/local/tmp/chrootArch/root/'
```

## 4. Create the root-shell launcher

This script mounts the required Android filesystems, configures DNS, and opens
an Arch root shell. It is safe to run again; existing mounts are not duplicated.

```sh
su -c 'cat > /data/local/tmp/arch_shell.sh' <<'EOF'
#!/bin/sh
CH=/data/local/tmp/chrootArch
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
# $CH/tmp is itself a mount point of the chroot image, so check for the
# Termux tmp bind specifically instead of "is anything mounted here".
grep -qF "$TTMP $CH/tmp" /proc/mounts || "$BB" mount --bind "$TTMP" "$CH/tmp"

chmod 1777 $CH/tmp

rm -f "$CH/etc/resolv.conf"
printf '%s\n' 'nameserver 1.1.1.1' > "$CH/etc/resolv.conf"

exec "$BB" chroot "$CH" /usr/bin/env -i HOME=/root TERM="$TERM" \
  PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  /bin/bash -l
EOF
su -c 'chmod 700 /data/local/tmp/arch_shell.sh'
```

Enter Arch:

```sh
su -c 'sh /data/local/tmp/arch_shell.sh'
```

The remaining commands in sections 5 and 6 run inside Arch as root.

## 5. Configure Arch and install sway

### Android network groups

Android's network permissions are group-based. These groups let the desktop
user (and pacman's download user, if you keep its sandbox) access the network
inside the chroot.

```sh
getent group aid_inet >/dev/null || groupadd -g 3003 aid_inet
getent group aid_net_raw >/dev/null || groupadd -g 3004 aid_net_raw
getent passwd alpm >/dev/null && usermod -g aid_inet alpm
```

### pacman setup and system upgrade

Pacman's download sandbox commonly fails on Android kernels, so disable it.
`CheckSpace` also fails in a chroot, because the chroot is a plain folder on
`/data` rather than its own mount point (`could not determine cachedir mount
point`), so disable that too. Then initialize the keyring and upgrade:

```sh
grep -q '^DisableSandbox' /etc/pacman.conf \
  || sed -i '/^\[options\]/a DisableSandbox' /etc/pacman.conf
sed -i 's/^CheckSpace/#CheckSpace/' /etc/pacman.conf

pacman-key --init
pacman-key --populate archlinuxarm
pacman -Syu
```

With `CheckSpace` off, pacman will not warn you about a full disk, so check
free space from Termux before large installs with `df -h /data`.

If your pacman is too old to know `DisableSandbox`, it prints an unrecognized
directive warning, which you can ignore or remove the line. Run the full system
upgrade before installing the custom PanVK package. A later `mesa` upgrade can
otherwise overwrite part of the custom stack.

### Base packages

```sh
pacman -S --needed sudo nano wget dbus libpulse pulseaudio-alsa alsa-utils xclip xdg-utils
```

The Termux PulseAudio server owns audio playback. Arch needs only the client
libraries; `pulseaudio-alsa` also routes ALSA-only applications through that
server. The session launcher exports `PULSE_SERVER=tcp:127.0.0.1:4713`, so do
not start another PulseAudio daemon inside Arch.

### Locale

```sh
sed -i 's/^#\s*en_US\.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen
printf '%s\n' 'LANG=en_US.UTF-8' > /etc/locale.conf
```

### Time zone

```sh
ln -sf /usr/share/zoneinfo/Region/City /etc/localtime
```

Replace `Region/City` with your zone (browse `/usr/share/zoneinfo`).

### Users

The Arch Linux ARM image ships with a default `alarm` user and a default root
password. Change the root password, remove `alarm`, and create your desktop
user. The launcher below uses `arata`. If you choose another name, change both
this step and `USERNAME=` in the sway launcher.

```sh
passwd
userdel -r alarm
useradd -m -G wheel,audio,video,aid_inet,aid_net_raw -s /bin/bash arata
passwd arata
printf '%s\n' '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
chmod 440 /etc/sudoers.d/10-wheel
```

### D-Bus machine ID

```sh
systemd-sysusers
[ "$(wc -c < /etc/machine-id 2>/dev/null || echo 0)" -ge 32 ] \
  || dbus-uuidgen > /etc/machine-id
```

`systemd-sysusers` makes sure the `messagebus` user exists, which the system
D-Bus daemon needs.

### sway, XWayland and verification tools

```sh
pacman -S --needed sway swaybg xorg-xwayland foot wmenu ttf-dejavu \
  vulkan-icd-loader vulkan-tools mesa-utils wayland-utils xterm xorg-xset \
  fcitx5 fcitx5-mozc noto-fonts-cjk noto-fonts-emoji
command -v sway Xwayland foot
```

The last command must print three paths. This guide runs sway nested inside
Termux:Compositor deliberately; Termux:Compositor is an X server, not a Wayland compositor.
`xterm` is only there to test XWayland. Swap `sway` for `labwc`, `river` or
`wayfire` if you prefer, as long as the compositor has an X11 backend.

If pacman asks which package should provide `vulkan-driver`, choose
`vulkan-swrast`. Do not install `vulkan-panfrost`, whose files could collide
with the custom ICD. The session variables below pin the PanVK ICD regardless.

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
pacman -S --needed meson ninja vulkan-headers git
git clone --depth 1 --branch main https://github.com/Shiraishi-Arata/wlroots.git /tmp/wlroots-nested
meson setup /tmp/wlroots-nested/build /tmp/wlroots-nested --prefix=/usr --buildtype=release -Dexamples=false
ninja -C /tmp/wlroots-nested/build
ninja -C /tmp/wlroots-nested/build install
ldconfig
```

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

### Set up clipboard inside sway

Install `xclip` and `wl-clipboard`, then switch to the desktop user so the
bridge and its directories have the correct ownership. `xclip` is installed
with the base packages above, so only `wl-clipboard` is needed here:

```sh
pacman -S --needed wl-clipboard
su - arata

mkdir -p ~/.local/bin
cat > ~/.local/bin/clipbridge <<'EOF'
#!/bin/sh
# Two-way bridge between Android (via Termux:Compositor's outer X11 server) and sway.
tmp=$(mktemp -d)
last_x="$tmp/last-x"; last_w="$tmp/last-w"
: > "$last_x"; : > "$last_w"
cleanup() { rm -rf "$tmp"; }
trap cleanup INT TERM
while true; do
  if DISPLAY=:0 xclip -selection clipboard -target UTF8_STRING -out > "$tmp/x" 2>/dev/null; then
    if ! cmp -s "$tmp/x" "$last_x" && ! cmp -s "$tmp/x" "$last_w"; then
      cp "$tmp/x" "$last_x"; cp "$tmp/x" "$last_w"
      wl-copy < "$tmp/x"
    fi
  fi
  if wl-paste --no-newline > "$tmp/w" 2>/dev/null; then
    if ! cmp -s "$tmp/w" "$last_w" && ! cmp -s "$tmp/w" "$last_x"; then
      cp "$tmp/w" "$last_w"; cp "$tmp/w" "$last_x"
      DISPLAY=:0 xclip -selection clipboard -i < "$tmp/w"
    fi
  fi
  sleep 0.5
done
EOF
chmod +x ~/.local/bin/clipbridge

exit
```

Termux:Compositor already syncs the Android clipboard with the outer X11 server on
`DISPLAY=:0`; this script only bridges that X11 selection to the Wayland
clipboard inside sway. The launcher in section 7 starts the bridge from sway's
config, so it runs inside the session with both `DISPLAY` and
`WAYLAND_DISPLAY` available. `xclip` must request `UTF8_STRING` explicitly:
the Android clipboard may not offer the legacy `STRING` target.

## 6. Install the custom PanVK/Zink stack

Still inside Arch as root, extract the native package and refresh the dynamic
linker cache:

```sh
cd /root
tar -xzf panvk-chromium_arch_aarch64.tar.gz -C /
ldconfig
```

The package installs PanVK under `/usr/lib` and the ICD manifest under
`/usr/share/vulkan/icd.d/`. The session launcher below selects that ICD
explicitly. No checksum verification is performed. Keep the archive for
reinstallation if a later `pacman` Mesa upgrade replaces these files.

Exit the Arch root shell and return to Termux:

```sh
exit
```

## 7. Create the sway launchers

### Root-side session launcher

Create `/data/local/tmp/start_arch_sway.sh` from Termux:

```sh
su -c 'cat > /data/local/tmp/start_arch_sway.sh' <<'EOF'
#!/bin/sh
CH=/data/local/tmp/chrootArch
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
# $CH/tmp is itself a mount point of the chroot image, so check for the
# Termux tmp bind specifically instead of "is anything mounted here".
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

S=$CH/home/$USERNAME/.start_sway.sh
cat > "$S" <<'SWAY_EOF'
#!/bin/sh
XDG_RUNTIME_DIR="/tmp/runtime-$(id -u)"
export XDG_RUNTIME_DIR
rm -rf "$XDG_RUNTIME_DIR/dbus-1"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

# DISPLAY=:0 is the Termux:Compositor server that sway's X11 backend draws into.
# Once sway starts, it exports its own XWayland display to its children.
export DISPLAY=:0
export PULSE_SERVER=tcp:127.0.0.1:4713
export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=sway

# Japanese input: Fcitx5 with Mozc handles conversion inside the container.
export GTK_IM_MODULE=fcitx
export QT_IM_MODULE=fcitx
export XMODIFIERS=@im=fcitx
export SDL_IM_MODULE=fcitx

# sway runs nested in Termux:Compositor with the Vulkan renderer on PanVK.
export WLR_BACKENDS=x11
export WLR_RENDERER=vulkan
export WLR_NO_HARDWARE_CURSORS=1

# Safety net for the Rockchip DRM kernel bug: drmAuthMagic() on a non-master
# fd oopses the kernel (CONFIG_DRM_IGNORE_IOTCL_PERMIT). The shim logs and
# short-circuits it. Requires sway to have no file capabilities.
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

# Mali-G610: 400 MiB tiler-heap ceiling per Vulkan context, 32 MiB committed
# up front; the heap grows on demand up to the same ceiling.
export PANVK_KBASE_HEAP_CHUNKS=32,400
export PANVK_KBASE_HEAP_RENEW_INTERVAL=0
export PANVK_KBASE_HEAP_RENEW_WORK=0

# First run (or a config that lost its bindings): start from the stock config
# with Alt as the modifier (Super is awkward on Android keyboards).
CFG="$HOME/.config/sway/config"
mkdir -p "$(dirname "$CFG")"
if [ ! -f "$CFG" ] || ! grep -q '^bindsym' "$CFG"; then
  [ -f "$CFG" ] && cp "$CFG" "$CFG.bak"
  cp /etc/sway/config "$CFG"
  sed -i 's/^set \$mod Mod4/set $mod Mod1/' "$CFG"
fi
# Size the output to the Termux:Compositor screen (check its real size first, e.g.
# with a tiny Xlib client: the app preferences are not always honoured).
grep -q '^output X11-1 mode' "$CFG" || \
  printf '%s\n' 'output X11-1 mode 1280x720' >> "$CFG"

# Start the clipboard bridge between outer X11 and Wayland.
grep -qxF 'exec --no-startup-id ~/.local/bin/clipbridge' "$CFG" || \
  printf '%s\n' 'exec --no-startup-id ~/.local/bin/clipbridge' >> "$CFG"

# Start Fcitx5 so Mozc handles Japanese input.
grep -qxF 'exec --no-startup-id fcitx5 -d' "$CFG" || \
  printf '%s\n' 'exec --no-startup-id fcitx5 -d' >> "$CFG"

# Prevent X11 pointer acceleration from amplifying captured mouse movement.
grep -qxF 'exec --no-startup-id xset m 0 0' "$CFG" || \
  printf '%s\n' 'exec --no-startup-id xset m 0 0' >> "$CFG"

exec dbus-run-session sway
SWAY_EOF

chmod 700 "$S"
"$BB" chroot "$CH" /bin/chown "$USERNAME:$USERNAME" "/home/$USERNAME/.start_sway.sh"
exec "$BB" chroot "$CH" /bin/su - "$USERNAME" -c "/home/$USERNAME/.start_sway.sh"
EOF
su -c 'chmod 700 /data/local/tmp/start_arch_sway.sh'
```

`PANVK_CSF_DESC_DIRTY=0` disables the driver's per-stage descriptor-table
optimization, which leaves stale entries on this GPU stack and causes
translation faults and visual corruption. The three `PANVK_KBASE_HEAP_*`
variables disable heap renewal and cap the tiler heap at 400 chunks of 1 MiB
per Vulkan context. The first number is what
is committed when the context is created: `32,400` reserves 32 MiB and grows
on demand to the same 400 MiB ceiling. `400,400` would commit the full heap in
every Vulkan process; a desktop with its compositor, terminals, and helpers
can run twenty of them and reserve several gigabytes before any buffer
exists. If CSG translation faults appear under heavy tiling, raise the
initial value again.

The session variables are exported explicitly by the launcher, so nothing
depends on `/etc/environment` (which Arch does not read for this kind of
session).

### Termux-side launcher

Create `~/arch-sway.sh` as the normal Termux user:

```sh
cat > ~/arch-sway.sh <<'EOF'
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
exec su -c 'sh /data/local/tmp/start_arch_sway.sh'
EOF
chmod 700 ~/arch-sway.sh
```

### Native Wayland without an outer X server

See the self-contained [Arch native Wayland guide](../wayland/arch.md). It
contains the complete launcher inline; no repository shell script is needed.

## 8. Start and verify

Starting the launcher stops the existing Termux:Compositor and PulseAudio processes,
so save work in graphical applications first.

```sh
~/arch-sway.sh
```

The Termux:Compositor app should open into an empty sway session. With the default
bindings and the Alt modifier set above:

- <kbd>Alt</kbd>+<kbd>Enter</kbd> opens a `foot` terminal.
- <kbd>Alt</kbd>+<kbd>D</kbd> opens the `wmenu` launcher.
- <kbd>Alt</kbd>+<kbd>Shift</kbd>+<kbd>E</kbd> exits sway.

If the sway window does not fill the screen, edit `~/.config/sway/config` and
set `output X11-1 mode WIDTHxHEIGHT` to your Termux:Compositor display resolution,
then reload with <kbd>Alt</kbd>+<kbd>Shift</kbd>+<kbd>C</kbd>.

### Japanese input

Fcitx5 with Mozc starts automatically with the session. The default toggle is
<kbd>Ctrl</kbd>+<kbd>Space</kbd>; type romaji (e.g. `nihongo`), then
<kbd>Space</kbd> converts to kana/kanji and <kbd>Enter</kbd> commits. To change
the trigger key or add more input methods, run `fcitx5-configtool` and set
`Mozc` in the Input Method list.

If <kbd>Ctrl</kbd>+<kbd>Space</kbd> does not switch to Mozc, verify Fcitx5 is
running and the session has the input-module variables set:

```sh
pgrep -a fcitx5
echo "$GTK_IM_MODULE $QT_IM_MODULE $XMODIFIERS"
```

Termux:Compositor's on-screen keyboard does not feed Android's IME into Wayland, so
Mozc conversion happens inside the container regardless of the Android
keyboard layout.

In a `foot` terminal, logged in as `arata`, run:

```sh
echo "$WAYLAND_DISPLAY" "$DISPLAY"     # DISPLAY is sway's XWayland display, e.g. :1
vulkaninfo --summary
eglinfo -B
xterm &                                 # runs through XWayland
xset q | grep -A2 'Pointer Control'
pactl info | grep -E 'Server Name|Default Sink'
pactl list short sinks
pactl get-sink-mute AAudio_sink
paplay /usr/share/sounds/freedesktop/stereo/complete.oga
DISPLAY=:0 xclip -selection clipboard -target UTF8_STRING -out  # Android clipboard

# Confirm the PanVK settings in the session.
env | grep -E '^PANVK_(CSF_DESC_DIRTY|KBASE_HEAP_(CHUNKS|RENEW_INTERVAL|RENEW_WORK))='
```

To test the accelerated GLX path, override sway's nested XWayland display and
run the GL tools directly on the outer Termux:Compositor server:

```sh
DISPLAY=:0 glxinfo -B
DISPLAY=:0 glmark2 --validate
```

`glxinfo` must report `direct rendering: Yes`, `Accelerated: yes`, and the
`zink Vulkan ... (MESA_PANVK)` renderer. `glmark2 --validate` must report
`GL_RENDERER: zink ...` and successful validation. The `DRI3 not available`
notice is expected from Termux:Compositor; GLX still works through Zink's X11 WSI.

What to expect:

- The `vulkaninfo` summary should list `Mali-G610 MC4` (on the tested device),
  not llvmpipe. This is the primary success check.
- The environment check must print `PANVK_CSF_DESC_DIRTY=0`,
  `PANVK_KBASE_HEAP_CHUNKS=32,400` and both renewal values as `0`. Newer driver
  builds have these heap behaviors by default, so the heap variables are
  optional there; keep `PANVK_CSF_DESC_DIRTY=0` to avoid descriptor-table
  corruption.
- `xterm` opening confirms XWayland works.
- `xset q` reports `acceleration: 0/1` and `threshold: 0`, so X11 does not
  amplify captured mouse movement.
- `pactl info` connects to `tcp:127.0.0.1:4713` and reports
  `Default Sink: AAudio_sink`; `pactl list short sinks` must list
  `AAudio_sink`, and `pactl get-sink-mute AAudio_sink` reports `Mute: no`.
  `paplay` must exit successfully and produce Android audio.
- `DISPLAY=:0 xclip -selection clipboard -target UTF8_STRING -out` prints text
  copied on Android. Copying inside sway sends that text back to Android
  through the same bridge; paste in any Android app to confirm.
- `eglinfo` and `glxinfo` inside nested sway may use llvmpipe or fail to find
  an FBConfig: those are XWayland/EGL paths. Wayland clients are the
  accelerated path - `glmark2-wayland` must report
  `zink Vulkan 1.4(Mali-G610 MC4 (MESA_PANVK))`. Run X11 tools with
  `DISPLAY=:0` to test the accelerated outer X11 path instead.
- No `failed to create dri2 screen`, `drisw`, or `GL_EXT_shader_texture_lod`
  errors is the goal for the GL tools on `DISPLAY=:0`.

An optional benchmark, if packaged for your mirror (`pacman -Ss glmark2`):
`DISPLAY=:0 glmark2 --size 1280x720 -b terrain:duration=5`.

### Fallback: X11 window manager with verified graphics

If GL under nested sway does not work, run a plain X11 window manager directly
on Termux:Compositor. This removes the Wayland layer and runs clients directly on the
X server.

```sh
pacman -S --needed openbox xterm
```

In `/home/arata/.start_sway.sh` (or a copy of it), delete the three `WLR_*`
lines and the sway config block, change `XDG_SESSION_TYPE` to `x11`, and
replace the last line with:

```sh
exec dbus-run-session openbox-session
```

## Updates and rollback

### After a pacman Mesa or glvnd upgrade

If `pacman` replaces the custom files, reinstall the same archive from the Arch
root shell:

```sh
cd /root
tar -xzf panvk-chromium_arch_aarch64.tar.gz -C /
ldconfig
```

Start a new login session afterwards.

### Restore distribution Mesa

```sh
pacman -S mesa libglvnd
pacman -Qkk mesa
```

Start a new login session after rollback. The PanVK package does not include
the Gallium llvmpipe/swrast fallback, so do not force
`GALLIUM_DRIVER=llvmpipe` or `LIBGL_ALWAYS_SOFTWARE=1` with this custom stack.
After rollback, remove the PanVK variables from `.start_sway.sh` as well.

## Troubleshooting

### `pacman` fails to download or install

Confirm `DisableSandbox` is in `/etc/pacman.conf`, recheck the `aid_inet` and
`aid_net_raw` group steps, then start a new login session. Android network
group changes do not retrofit existing processes. For signature errors
(`invalid or corrupted package (PGP signature)`), check that the Android clock
is correct, then run `pacman -Sy archlinuxarm-keyring` followed by
`pacman-key --populate archlinuxarm`.

### `could not determine cachedir mount point` / `not enough free disk space`

pacman's `CheckSpace` option looks up the mount that holds
`/var/cache/pacman/pkg` in `/proc/mounts`. The chroot is a plain folder on
`/data`, not a mount point, so the lookup fails and the transaction aborts.
Disable the check and retry:

```sh
sed -i 's/^CheckSpace/#CheckSpace/' /etc/pacman.conf
pacman -Syu
```

Check real free space from Termux with `df -h /data`. To keep `CheckSpace` on
instead, make the chroot a mount point by adding this as the first mount line
in both launchers, before the `dev`, `proc` and `sys` lines (only on a fresh
start, with no other chroot mounts active, otherwise it hides them):

```sh
ism "$CH" || "$BB" mount --bind "$CH" "$CH"
```

### DNS fails

Check `/etc/resolv.conf` inside Arch. Both launchers replace a dangling
symlink with a regular file containing `nameserver 1.1.1.1`.

### D-Bus reports an empty machine ID or the system bus will not start

Run this as Arch root:

```sh
dbus-uuidgen > /etc/machine-id
systemd-sysusers
```

Then restart the session.

### sway exits with "cannot open display" or an X11 backend error

Make sure `~/arch-sway.sh` started Termux:Compositor first, then check from Termux:

```sh
cat ~/x11.log
ls -l $PREFIX/tmp/.X11-unix/
```

The socket `X0` must exist, and the chroot's `/tmp` is bound to the Termux
`tmp` directory, so it must also be visible as `/tmp/.X11-unix/X0` inside
Arch. If it is not, rerun the launcher so the bind mount is recreated.

### sway fails with "Failed to create a Vulkan renderer"

The patched wlroots from section 5.1 can be overwritten by a `wlroots0.20`
package upgrade. Check whether the installed library still has the patch:

```sh
pacman -Qo /usr/lib/libwlroots-0.20.so
strings /usr/lib/libwlroots-0.20.so | grep -c 'Using non-matching physical device'
```

A count of `0` means the stock library is back, so the Vulkan renderer can no
longer match PanVK without a DRM node. Rebuild section 5.1. To get a session
running before rebuilding, set `WLR_RENDERER=pixman` in `.start_sway.sh`; the
compositor then renders in software instead of failing to start.

### The sway window is small or off-screen

Set `output X11-1 mode WIDTHxHEIGHT` in `~/.config/sway/config` to match the
Termux:Compositor display resolution, then reload.

### GL falls back to software or applications fail to start

First check which X display is active. Inside sway, `DISPLAY` normally points
to its nested XWayland server (`:1`), which uses llvmpipe and can fail with
`glXChooseFBConfig() failed`. The outer Termux:Compositor server is `:0` and provides
the accelerated Zink/PanVK GLX path:

```sh
echo "DISPLAY=$DISPLAY"
DISPLAY=:0 glxinfo -B
DISPLAY=:0 glmark2 --validate
```

Wayland-native clients (for example `glmark2-wayland`) run on sway directly
and must report `zink Vulkan 1.4(Mali-G610 MC4 (MESA_PANVK))`; if they report
llvmpipe, check `WLR_RENDERER=vulkan` in the session environment and confirm
the patched wlroots from section 5.1 is installed.

Do not reuse an older software-rendering launcher. The launcher in this guide
removes software overrides and selects Zink for the entire session. Start a
new session after changing it. In a `foot` terminal, the following must not
print software overrides:

```sh
env | grep -E 'LIBGL|GALLIUM_DRIVER|MESA_LOADER_DRIVER_OVERRIDE|VK_DRIVER_FILES'
```

Expected values include `GALLIUM_DRIVER=zink`,
`MESA_LOADER_DRIVER_OVERRIDE=zink`, and the PanVK ICD path. No
`LIBGL_ALWAYS_SOFTWARE` or `LIBGL_KOPPER_DISABLE` value should be present. If
applications launched inside nested sway still need hardware acceleration, use
the X11 window manager fallback in section 8.

### Vulkan lists both Mali and llvmpipe

Ensure this exact ICD selection is present in the session:

```sh
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/panfrost_icd.aarch64.json
```

Then open a new session. If the file name differs, use the name you saw in the
archive listing in section 6. The llvmpipe entry comes from `vulkan-swrast`.

### Black screen or immediate exit

Inspect the logs from Termux:

```sh
cat ~/x11.log
cat ~/pulse.log
su -c 'sh /data/local/tmp/start_arch_sway.sh'
```

The last command runs sway in the foreground and preserves its error output.
Also verify `command -v sway` inside Arch and confirm that the `arata` user
exists.

### `sudo` reports a setuid error

Some Android `/data` mounts use `nosuid`. If the device and root-manager setup
permit it, this can be changed until reboot:

```sh
su -c 'mount -o remount,suid /data'
```

Only apply this if the error actually occurs. The installation steps in this
guide run as root and do not require `sudo`.

### Unrelated desktop warnings

Missing PipeWire, Bluetooth, NetworkManager, polkit, seatd, or systemd session
services are separate from Vulkan/EGL acceleration. They do not indicate a
PanVK failure.

## Source and verified revision

- Driver source and build records:
  <https://github.com/Shiraishi-Arata/mesa-for-android-container/tree/custom/panvk-chromium>
- Native Arch Linux ARM package:
  <https://github.com/Shiraishi-Arata/chroot/releases/download/panvk/panvk-chromium_arch_aarch64.tar.gz>
- The Arch Linux build and compiler tests passed in
  [workflow run 49042960494](https://github.com/Shiraishi-Arata/mesa-for-android-container/actions/runs/49042960494).
- Tested renderer: `zink Vulkan 1.4 (Mali-G610 MC4 / MESA_PANVK)`.
- sway compositing uses the wlroots Vulkan renderer on PanVK with the
  patched wlroots from section 5.1. This is not a claim that every
  application, Wayland client, or Mali GPU is supported.
