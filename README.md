# Debian 13 (trixie) chroot on rooted Android with Termux:X11, Plasma X11 and Mali GPU

From an empty phone to a working desktop. Every step is written for a rooted Android device with a Mali GPU (the Mali-G610 in your logs), Termux, and Termux:X11.

**Honesty note.** This guide was assembled from your real logs plus commonly used steps. Nothing here was tested on your device. Steps marked ⚠ are the ones I am least sure about; if one fails, send me the exact output.

## 0. What you end up with

- A Debian 13 (trixie) root filesystem in `/data/local/tmp/chrootDebian`, entered with `chroot`, not proot.
- KDE Plasma 6.3 running as an **X11 session** (Debian 13 ships Plasma 6.3.6, and its X11 session still works), shown in Termux:X11.
- PulseAudio sound through Termux.
- GPU options for apps (virgl, zink/PanVK, or software), with an honest explanation of which one will work.

**Why not Arch + Plasma 6.8?** Plasma 6.8 removed the X11 session. Termux:X11 is an X server, so KWin would have to run nested, and in your logs it kept dying because it wanted a DRM render node that this Android kernel does not provide. Plasma 6.3 on Debian avoids all of that.

## 1. Requirements

- Rooted phone (Magisk or KernelSU), arm64, at least 8 GB free in `/data`.
- **Termux** (from F-Droid or GitHub, not the old Play Store build).
- **Termux:X11** app (APK from the termux-x11 GitHub releases, nightly is fine).
- **BusyBox** with `chroot`, `mount`, `tar`. Your scripts expect it at `/system/xbin/bb` (for example from the BusyBox-for-Android-NDK Magisk module). If yours lives elsewhere, edit the `BB=` line in every script below.
- Grant Termux root in your root manager the first time `su` is run.

## 2. Termux side

In Termux:

```
pkg update
pkg install x11-repo
pkg install termux-x11-nightly pulseaudio wget tar xz-utils
```

The Termux:X11 Android app and the `termux-x11-nightly` package should both be nightly builds so they match.

For the GPU option in section 9 you may also want:

```
pkg install virglrenderer-android angle-android
```

## 3. Get the Debian rootfs

Pick one.

### Option A: official Debian Docker rootfs (recommended, small)

```
cd ~/storage/downloads 2>/dev/null || cd ~
wget https://github.com/debuerreotype/docker-debian-artifacts/raw/dist-arm64v8/trixie/rootfs.tar.xz
```

⚠ If that URL has moved, search for the `docker-debian-artifacts` repository, branch `dist-arm64v8`, folder `trixie`. Download only from the Debian-run repository.

### Option B: copy from proot-distro

```
pkg install proot-distro
proot-distro install debian
```

Then archive `$PREFIX/var/lib/proot-distro/installed-rootfs/debian` as root and extract it as in section 4. ⚠ Check that it is Debian 13 with `cat /etc/debian_version` afterwards.

## 4. Extract the rootfs as root

The files must keep their ownership and permissions, so extract as root:

```
su
mkdir -p /data/local/tmp/chrootDebian
exit
xz -dc rootfs.tar.xz | su -c "/system/xbin/bb tar xpf - -C /data/local/tmp/chrootDebian"
```

Check:

```
su -c "ls /data/local/tmp/chrootDebian"
```

You should see `bin etc usr var ...`.

**Optional, only if `sudo` later says it must be setuid:** Android may mount `/data` as `nosuid`. Fix until reboot:

```
su -c "mount -o remount,suid /data"
```

## 5. First entry: a root shell in the chroot

Save as `/data/local/tmp/debian_shell.sh` (run it with `su -c "sh /data/local/tmp/debian_shell.sh"`):

```sh
#!/bin/sh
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

# DNS: replace any symlink/empty file with a real one
rm -f $CH/etc/resolv.conf
echo "nameserver 1.1.1.1" > $CH/etc/resolv.conf

exec "$BB" chroot $CH /usr/bin/env -i HOME=/root TERM=$TERM \
  PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  /bin/bash -l
```

Copy it with `cp debian_shell.sh /data/local/tmp/` from a root shell or `su -c "cp ... "`, then run it. You are now `root` inside Debian.

## 6. Configure Debian (inside the chroot, as root)

### 6.1 Update and base packages

```
apt update
apt full-upgrade -y
apt install -y sudo locales dbus dbus-x11 nano wget ca-certificates \
  pulseaudio-utils libpulse0 x11-xserver-utils xdg-utils
```

If `apt update` cannot resolve names, check `/etc/resolv.conf` and your phone's network first.

### 6.2 Android network groups (important)

Android only lets processes in group `inet` (GID 3003) use the network. Without this, every non-root user, including apt's `_apt`, gets network errors:

```
groupadd -g 3003 aid_inet
groupadd -g 3004 aid_net_raw
usermod -g aid_inet _apt
```

### 6.3 Locale

```
sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen
echo 'LANG=en_US.UTF-8' > /etc/default/locale
```

### 6.4 Your user

```
adduser sayuki
usermod -aG sudo,audio,video,aid_inet,aid_net_raw sayuki
```

Change `sayuki` everywhere if you want another name. The launch script below uses that name.

### 6.5 Machine id

The rootfs ships an empty `/etc/machine-id`, which confuses D-Bus. Fix it once:

```
[ "$(wc -c < /etc/machine-id)" -ge 32 ] || dbus-uuidgen > /etc/machine-id
```

## 7. Install the desktop

### KDE Plasma (X11)

```
apt install -y kde-plasma-desktop kwin-x11
```

Install `kwin-x11` explicitly: on Debian 13 a minimal install of `plasma-desktop` does not pull it in, and the session will not work without it. Afterwards:

```
command -v startplasma-x11
```

must print a path.

### Or XFCE (what you had before)

```
apt install -y xfce4 xfce4-terminal
```

For XFCE, use your old `start_debian.sh` unchanged.

Exit the chroot with `exit` when done.

## 8. The launch scripts

There are two: one for Termux, one for root.

### 8.1 `/data/local/tmp/start_debian_plasma.sh` (root)

```sh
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
```

### 8.2 `~/debian-plasma.sh` (Termux, run as your normal Termux user)

```bash
#!/bin/bash
export XDG_RUNTIME_DIR="$HOME/.runtime"
mkdir -p "$XDG_RUNTIME_DIR"; chmod 700 "$XDG_RUNTIME_DIR"
su -c "chown $(id -u):$(id -g) $PREFIX/tmp; chmod 1777 $PREFIX/tmp"

pkill -f com.termux.x11 2>/dev/null
pkill pulseaudio 2>/dev/null
pkill -f virgl_test_server 2>/dev/null
rm -f "$PREFIX/tmp/.X0-lock" "$PREFIX/tmp/.X11-unix/X0"
sleep 1

termux-x11 :0 -ac > "$HOME/x11.log" 2>&1 &
X11PID=$!
for i in 1 2 3 4 5 6 7 8 9 10; do
  [ -S "$PREFIX/tmp/.X11-unix/X0" ] && break
  sleep 0.5
done
if ! kill -0 $X11PID 2>/dev/null || [ ! -S "$PREFIX/tmp/.X11-unix/X0" ]; then
  echo "!! termux-x11 died (see ~/x11.log)"
  exit 1
fi
am start --user 0 -n com.termux.x11/com.termux.x11.MainActivity >/dev/null 2>&1

# PulseAudio: foreground mode in the background (avoids the self-exec error)
pulseaudio --daemonize=no --exit-idle-time=-1 \
  --load="module-native-protocol-tcp auth-ip-acl=127.0.0.1 auth-anonymous=1" \
  > "$HOME/pulse.log" 2>&1 &

if [ "$GPU" = virgl ]; then
  virgl_test_server_android > "$HOME/virgl.log" 2>&1 &
  sleep 1
  chmod 777 "$PREFIX/tmp/.virgl_test" 2>/dev/null
fi

chmod 1777 "$PREFIX/tmp"
su -c "GPU=${GPU:-soft} sh /data/local/tmp/start_debian_plasma.sh"
```

Make it executable with `chmod +x ~/debian-plasma.sh`.

### 8.3 Run it

```
./debian-plasma.sh              # software rendering, should always boot
GPU=virgl ./debian-plasma.sh    # GPU OpenGL via virgl (see section 9)
GPU=zink ./debian-plasma.sh     # PanVK via Vulkan (see section 9)
```

The Termux:X11 app opens with the Plasma desktop. Do the first boot in `soft` mode and only then experiment with GPU modes.

## 9. GPU setup (PanVK, virgl, software)

### 9.1 What actually matters

Your logs show the GPU is exposed through Arm's `kbase` driver (`/dev/mali0`), not through a DRM render node. Standard Mesa PanVK was designed for the mainline `panthor` DRM driver. Running PanVK on Android's `kbase` needs a newer Mesa with a kbase backend. Your Arch install printed `kbase: CSF driver ... panvk ... Mali-G610`, so Arch's Mesa has it. **Debian 13 ships a Mesa 25.0 series (⚠ confirm with `apt policy mesa-vulkan-drivers`), which is older than that**, so PanVK on stock trixie will most likely not see your GPU.

Three separate things can go wrong, and they are easy to confuse:

1. **Does the Vulkan driver see the GPU?** (the `vulkaninfo` test below)
2. **Can zink present on X11?** In your Arch logs zink said `failed to choose pdev` even though panvk loaded; zink on X11 needs the Vulkan device to match the X server's DRI3 device.
3. **Can KWin use it?** Not relevant here: this setup runs KWin with compositing off.

### 9.2 Test whether stock Mesa works

Inside the chroot as `sayuki`:

```
sudo apt install -y mesa-vulkan-drivers vulkan-tools mesa-utils libgl1-mesa-dri
ls -l /dev/mali0 /dev/dma_heap
ls /usr/share/vulkan/icd.d/
VK_DRIVER_FILES=$(ls /usr/share/vulkan/icd.d/panfrost_icd*.json | head -n1) vulkaninfo --summary 2>&1 | grep -v 'MESA: info'
```

If the summary lists a PanVK / Mali-G610 device, stock Mesa works and `GPU=zink` is worth trying. If it lists no device, go to 9.3 or 9.4.

### 9.3 Option A: virgl (recommended for OpenGL apps)

virgl does not need PanVK at all. A server in Termux renders with Android's own OpenGL ES, and the chroot's Mesa talks to it through a socket in `/tmp`, which is the same directory in Termux and in the chroot.

In Termux: `pkg install virglrenderer-android angle-android` (already in section 2). Run with `GPU=virgl ./debian-plasma.sh`. Then inside Plasma, in a terminal:

```
glxinfo -B | head -n 20
```

`OpenGL renderer string` should mention `virgl`. ⚠ If the server needs flags to pick its backend, check `virgl_test_server_android --help` in Termux. If you want Prism Launcher / Minecraft (OpenGL), this is the mode to use.

### 9.4 Option B: a newer Mesa on Debian

Because trixie's Mesa predates the kbase backend, you need a newer one. ⚠ I cannot verify which Debian suites have it. Check what `testing`/`sid` ship with `apt policy mesa-vulkan-drivers` after adding them, and look for the log lines `kbase: CSF driver` when you run `vulkaninfo`. Mixing suites can pull a newer `libc6` and break the system, so do this on a copy of the rootfs (`cp -a` it first) and not on the only copy.

### 9.5 Option C: a community PanVK build ⚠

Several GitHub projects build PanVK with kbase patches for Android; at least one publishes a glibc build, `libvulkan_panfrost-glibc-aarch64.so`, which could be dropped into a glibc chroot. Its authors say that build was not run on a device. This is third-party native code with access to your GPU driver: verify the published SHA-256, and treat it as an experiment. If you use one:

```
sudo mkdir -p /opt/panvk
sudo cp libvulkan_panfrost-glibc-aarch64.so /opt/panvk/libvulkan_panfrost.so
sudo tee /opt/panvk/panvk_icd.json <<'JSON'
{"file_format_version":"1.0.0","ICD":{"library_path":"/opt/panvk/libvulkan_panfrost.so","api_version":"1.3.0"}}
JSON
VK_DRIVER_FILES=/opt/panvk/panvk_icd.json vulkaninfo --summary 2>&1 | grep -v 'MESA: info'
```

Then point `GPU=zink` at that file by editing the `ICD=` line in the session script.

### 9.5 Environment per mode (what the script sets)

- `soft`: `LIBGL_ALWAYS_SOFTWARE=1 GALLIUM_DRIVER=llvmpipe LIBGL_KOPPER_DISABLE=true`. Slow but always works. `LIBGL_KOPPER_DISABLE` stops Mesa from silently falling back to zink.
- `virgl`: `GALLIUM_DRIVER=virpipe` plus OpenGL version overrides.
- `zink`: `MESA_LOADER_DRIVER_OVERRIDE=zink GALLIUM_DRIVER=zink` and the PanVK ICD file.

To give one app a different mode than the desktop, launch it from a terminal with the variables set, for example `GALLIUM_DRIVER=virpipe MESA_GL_VERSION_OVERRIDE=4.0 prismlauncher`.

## 10. Troubleshooting (the errors you actually hit)

| Symptom | Cause | Fix |
| --- | --- | --- |
| `can't create .../etc/resolv.conf: No such file or directory` | rootfs has `resolv.conf` as a dangling symlink | scripts now `rm -f` it and write a real file |
| `UUID file '/etc/machine-id' ... length 0` | empty `machine-id` | `dbus-uuidgen > /etc/machine-id` (done in section 6.5) |
| `Unknown username "pulse"` in dbus | package created no system user | not needed on Debian; only appears on Arch without `systemd-sysusers` |
| `su: user sayuki does not exist` | user never created | section 6.4 |
| `linker64 ... /proc/self/exe ... cannot self execute` | Termux pulseaudio re-exec | `--daemonize=no` in the launcher |
| `tty: ttyname error` | no controlling tty | harmless |
| `fuse: failed to open /dev/fuse` | document portal wants FUSE | harmless |
| `Failed to gain real time thread priority` | no CAP\_SYS\_NICE | harmless |
| apt/network errors only for non-root users | missing Android `inet` group | section 6.2 |
| `sudo` says it must be setuid | `/data` is `nosuid` | `mount -o remount,suid /data` |
| black Termux:X11 screen | session crashed | run `su -c "sh /data/local/tmp/debian_shell.sh"`, then `su - sayuki -c ~/.start_plasma.sh` and read the output |
| `ZINK: failed to choose pdev` | zink cannot match the X11 device | use `soft` or `virgl` |

To see only the useful part of a noisy log: `./debian-plasma.sh 2>&1 | grep -v 'MESA: info'`.

## 11. Final checklist

1. Termux, Termux:X11, BusyBox installed; root granted.
2. Rootfs extracted to `/data/local/tmp/chrootDebian` as root.
3. Inside the chroot: updated, locale generated, user created, groups `aid_inet` and `aid_net_raw` added, `machine-id` filled.
4. `kde-plasma-desktop` and `kwin-x11` installed, `startplasma-x11` exists.
5. Both launch scripts saved and executable.
6. First boot with `./debian-plasma.sh` (software), desktop appears.
7. Only then try `GPU=virgl`, and last `GPU=zink`.
