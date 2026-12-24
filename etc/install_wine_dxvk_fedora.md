# Install Wine 11.23 and DXVK on Fedora 45 ARM64 (Mali-G610)

This guide installs a Wine 11.23 plus DXVK 3.2.1 stack that runs x86-64 Windows
programs — games such as Unity DX11 builds — on an ARM64 device with a
Mali-G610 class GPU, inside the Fedora 45 chroot from `x11/fedora.md`.

Fedora's own `wine` package cannot do this. It is an ARM64 build, and ARM64
Wine executes only ARM PE binaries; an x86-64 `.exe` will not start under it.
The stack used here is therefore three parts: Box64 translates the x86-64 Wine
binaries to ARM64, Wine provides the Windows API layer, and DXVK translates
Direct3D 11 to the Mali GPU through Mesa's PanVK Vulkan driver.

The graphics path is the same PanVK driver family verified in the main
`debian.md` and in `x11/fedora.md`. The Wine and DXVK versions are the ones the
Debian Wine guide tests with a Unity 6000 game that reported
`Renderer: Mali-G610 MC4` under DXVK. Other Mali models, Adreno GPUs, and older
Android kernels are not covered.

## Requirements

- Fedora 45 ARM64, on hardware or inside the chroot described in
  `x11/fedora.md` (the XFCE X11 session).
- A working Vulkan device: `vulkaninfo --summary` must list `Mali-G610`, not
  llvmpipe.
- An X11 display: the local desktop, or Termux:Compositor with `DISPLAY=:0`.
- At least 6 GB free under `/home` for Wine, the prefix, and shader caches.

## 1. Install prerequisites

Run as the desktop user (`arata` in `x11/fedora.md`):

```bash
sudo dnf install -y wget xz dpkg libgcc libstdc++ freetype fontconfig \
  alsa-lib gnutls libX11 libXext libXrender libXfixes libXi libXcursor \
  libXrandr libXinerama libXcomposite mesa-libGL mesa-libEGL \
  vulkan-loader pulseaudio-libs
```

`xz` provides `xz` for the Wine archive, and `dpkg` provides `dpkg-deb` for
the Box64 install in step 3. `libgcc` and `libstdc++` provide the GCC runtime
libraries Wine's Unix-side libraries link against; a minimal Fedora rootfs
does not include them, and Wine fails with
`Error loading needed lib libgcc_s.so.1`. The rest are Wine runtime
libraries; the XFCE desktop from `x11/fedora.md` already provides most of
them, so `dnf` only adds what is missing.

## 2. Check the Vulkan device

DXVK requires a real Vulkan driver. In the XFCE session started by
`~/fedora-xfce.sh`, confirm the GPU before installing anything:

```bash
echo "$VK_DRIVER_FILES"
vulkaninfo --summary | grep -E 'deviceName|apiVersion'
```

`VK_DRIVER_FILES` must name the PanVK manifest,
`/usr/share/vulkan/icd.d/panfrost_icd.aarch64.json`, and the summary must list
`Mali-G610 MC4` (or another Mali name reported by PanVK) with an `apiVersion`
of 1.4 or 1.3. If only llvmpipe appears, fix the driver selection first, as in
`x11/fedora.md`; DXVK will not be usable.

## 3. Download Box64, Wine, and DXVK

```bash
mkdir -p ~/winesetup
cd ~/winesetup

# Box64 0.4.5, RK3588-specialized build. Fedora's own box64 package is older
# (0.3.6 at the time of writing). The package repository rebuilds daily and
# deletes old files, so resolve the current name from its index first.
BOX64_PKG=$(wget -qO- https://rfort.net/box64-debs/debian/Packages |
  awk '/^Package: box64-rk3588$/{found=1} found && /^Filename:/{sub(/^\.\//,"",$2); print $2; exit}')
wget -O box64-rk3588.deb "https://rfort.net/box64-debs/debian/$BOX64_PKG"
mkdir -p box64
dpkg-deb -x box64-rk3588.deb box64/

# Wine 11.23, Kron4ek x86-64 multilib build (32+64-bit PE in one package)
wget -O wine-11.23-amd64.tar.xz \
  https://github.com/Kron4ek/Wine-Builds/releases/download/11.23/wine-11.23-amd64.tar.xz
tar -xJf wine-11.23-amd64.tar.xz

# DXVK 3.2.1
wget -O dxvk-3.2.1.tar.gz \
  https://github.com/doitsujin/dxvk/releases/download/v3.2.1/dxvk-3.2.1.tar.gz
tar -xzf dxvk-3.2.1.tar.gz
```

`dpkg-deb` only unpacks the Box64 files into the home directory; nothing is
installed system-wide or registered with RPM. Do not use `dpkg -i` on Fedora:
the package's Debian dependencies are not installed there. The package also
ships the x86-64 support libraries Wine needs (including `libgcc_s.so.1`)
under `box64/usr/lib/box64-x86_64-linux-gnu/`; steps 4 and 6 add that
directory with `BOX64_LD_LIBRARY_PATH`. Verify the result:

```bash
test -x ~/winesetup/box64/usr/local/bin/box64 && echo box64-ok
test -x ~/winesetup/wine-11.23-amd64/bin/wine && echo wine-ok
```

Both must print. Nothing is installed into system paths by these steps; the
binaries run from the home directory.

## 4. Create the Wine prefix

Box64 only emulates processes it starts. When the Wine launcher tries to spawn
its own `wineserver` as an x86-64 child process without Box64 registered in the
kernel, it fails with:

```text
wine: could not exec wineserver
```

The fix used here is to start `wineserver` under Box64 first. Do that, wait,
then create the prefix:

```bash
export WINEBIN=~/winesetup/wine-11.23-amd64/bin
export BOX64BIN=~/winesetup/box64/usr/local/bin
export BOX64_LD_LIBRARY_PATH=~/winesetup/box64/usr/lib/box64-x86_64-linux-gnu
export WINEPREFIX=~/.wine-ft
export PATH=$BOX64BIN:$WINEBIN:$PATH

# wineserver chdirs into the prefix; it must exist before the server starts
mkdir -p "$WINEPREFIX"

nohup $BOX64BIN/box64 $WINEBIN/wineserver >/dev/null 2>&1 &
sleep 4

WINEDLLOVERRIDES="mscoree,mshtml=" WINEDEBUG=-all \
  $BOX64BIN/box64 $WINEBIN/wine wineboot --init
```

`BOX64_LD_LIBRARY_PATH` points Box64 at the x86-64 libraries shipped in the
Box64 package; without it Wine fails with
`Error loading needed lib libgcc_s.so.1`, because Fedora has no x86-64
libraries of its own. `mkdir` is required on a fresh setup: `wineserver`
chdirs into the prefix and exits with `chdir ... No such file or directory`
if it does not exist. `mscoree` and `mshtml` are disabled so Wine never offers
to download Mono or Gecko; they are not needed for games. Prefix creation
takes a few minutes on emulated ARM. Mali kernel driver messages in the
output are normal.

## 5. Install DXVK into the prefix

```bash
cp ~/winesetup/dxvk-3.2.1/x64/*.dll ~/.wine-ft/drive_c/windows/system32/
```

Then force the D3D11 and DXGI DLLs to the copies just installed, so Wine loads
DXVK instead of its own slower wined3d:

```bash
export WINEBIN=~/winesetup/wine-11.23-amd64/bin
export BOX64BIN=~/winesetup/box64/usr/local/bin
export PATH=$BOX64BIN:$WINEBIN:$PATH
export BOX64_LD_LIBRARY_PATH=~/winesetup/box64/usr/lib/box64-x86_64-linux-gnu
export WINEPREFIX=~/.wine-ft

# The server exits when idle, so start it again before these short commands.
$BOX64BIN/box64 $WINEBIN/wineserver >/dev/null 2>&1 &
sleep 2

box64 wine reg add 'HKCU\Software\Wine\DllOverrides' /v d3d11     /d native /f
box64 wine reg add 'HKCU\Software\Wine\DllOverrides' /v dxgi      /d native /f
box64 wine reg add 'HKCU\Software\Wine\DllOverrides' /v d3d10core /d native /f
```

If a `reg` command still prints `wine: could not exec wineserver`, the server
exited between commands: re-run the two server lines and the failing command.
Without the binfmt registration from step 8, Wine cannot start the server
itself.

The launcher script in step 6 sets the same overrides through
`WINEDLLOVERRIDES`, so a partial registry edit does not affect launching.

## 6. Create the launcher script

Save this as `~/winesetup/run-wine.sh` and adjust `WINEPREFIX` and the program
path as needed:

```bash
#!/bin/bash
export WINEBIN=/home/$(id -un)/winesetup/wine-11.23-amd64/bin
export BOX64BIN=/home/$(id -un)/winesetup/box64/usr/local/bin
export BOX64_LD_LIBRARY_PATH=/home/$(id -un)/winesetup/box64/usr/lib/box64-x86_64-linux-gnu
export WINEPREFIX=/home/$(id -un)/.wine-ft
export PATH=$BOX64BIN:$WINEBIN:$PATH

export BOX64_LOG=0
export BOX64_NOBANNER=1
export WINEDLLOVERRIDES="d3d11,dxgi,d3d10core=n"
export DXVK_LOG_LEVEL=${DXVK_LOG_LEVEL:-none}

# PanVK ICD selected by the Fedora session (see x11/fedora.md)
export VK_DRIVER_FILES=${VK_DRIVER_FILES:-/usr/share/vulkan/icd.d/panfrost_icd.aarch64.json}

# Mali-G610 tiler heap for DXVK: 400 MiB ceiling, 32 MiB committed up front.
export PANVK_KBASE_HEAP_CHUNKS=32,400
export PANVK_KBASE_HEAP_RENEW_INTERVAL=0
export PANVK_KBASE_HEAP_RENEW_WORK=0

# Enter the program's own directory first, like a Windows double-click would
TARGET="${1:-}"
if [ -n "$TARGET" ] && [ -f "$TARGET" ]; then
    case "$TARGET" in
        *.exe|*.EXE|*.msi|*.bat|*.cmd|*.lnk)
            TARGET="$(readlink -f "$TARGET")"
            set -- "$TARGET" "${@:2}"
            cd "$(dirname "$TARGET")" || exit 1
            ;;
    esac
fi

if ! pgrep -x wineserver >/dev/null 2>&1; then
    ($BOX64BIN/box64 $WINEBIN/wineserver >/dev/null 2>&1 &)
    sleep 4
fi

exec $BOX64BIN/box64 $WINEBIN/wine "$@"
```

The heap settings disable renewal and cap the tiler heap at 400 MiB per
Vulkan context, with only 32 MiB committed up front. Older PanVK builds can
also allocate a 400 MiB spare heap per Vulkan queue; newer builds skip it. See
the fixed-heap note in `x11/fedora.md` for the ceiling and memory tradeoff.

Run any Windows program with it:

```bash
chmod +x ~/winesetup/run-wine.sh
~/winesetup/run-wine.sh /path/to/YourProgram.exe
```

A quick universal test that needs no game copy:

```bash
~/winesetup/run-wine.sh ~/.wine-ft/drive_c/windows/system32/notepad.exe
```

An `Untitled - Notepad` window must appear within about a minute.

## 7. Optional: right-click "Open With" in Thunar

This adds a permanent "Wine Windows Program Loader" entry to the XFCE file
manager, for every `.exe`, `.msi`, `.msp`, and `.reg` file.

The commands below use `xdg-mime` and `update-desktop-database`; install them
if they are missing:

```bash
sudo dnf install -y xdg-utils desktop-file-utils
```

Create `~/.local/share/applications/wine.desktop` (create the directory if
needed), replacing `REPLACE_WITH_YOUR_USER` with the desktop username in both
paths:

```ini
[Desktop Entry]
Type=Application
Version=1.0
Name=Wine Windows Program Loader
GenericName=Run a Windows program
Comment=Run Windows applications and games (Box64 + Wine 11.23 + DXVK)
TryExec=/home/REPLACE_WITH_YOUR_USER/winesetup/box64/usr/local/bin/box64
Exec=/home/REPLACE_WITH_YOUR_USER/winesetup/run-wine.sh %f
Icon=application-x-executable
NoDisplay=false
Terminal=false
StartupNotify=false
Categories=System;Emulator;
MimeType=application/x-ms-dos-program;application/x-msdownload;application/x-wine-extension-msp;application/x-wine-extension-reg;
```

Register the associations and refresh the caches:

```bash
xdg-mime default wine.desktop application/x-ms-dos-program
xdg-mime default wine.desktop application/x-msdownload
xdg-mime default wine.desktop application/x-wine-extension-msp
xdg-mime default wine.desktop application/x-wine-extension-reg
update-desktop-database ~/.local/share/applications
desktop-file-validate ~/.local/share/applications/wine.desktop
thunar -q
```

`thunar -q` stops the running file manager; the next window starts with the
new menu. Confirm the registration:

```bash
xdg-mime query default application/x-ms-dos-program
```

This must print `wine.desktop`. If the Open With menu still does not list the
entry, start a new XFCE login session.

## 8. Optional: register Box64 and Wine system-wide

With a binfmt handler, Box64 starts for any x86-64 binary the kernel is asked
to run, including Wine's own child processes. After this, plain
`wine YourProgram.exe` works from any terminal and the script's manual
`wineserver` pre-start becomes a harmless no-op.

The chroot has no systemd, so `/etc/binfmt.d` is never applied automatically;
register the handlers directly. `/proc/sys/fs/binfmt_misc` must be mounted
(Android kernels that expose it usually have it mounted already):

```bash
mountpoint -q /proc/sys/fs/binfmt_misc || \
  sudo mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc

sudo install -m 755 ~/winesetup/box64/usr/local/bin/box64 /usr/local/bin/box64
sudo ln -sf ~/winesetup/wine-11.23-amd64/bin/wine /usr/local/bin/wine
sudo ln -sf ~/winesetup/wine-11.23-amd64/bin/wineserver /usr/local/bin/wineserver
```

If the mount fails, the kernel has no binfmt_misc support and this section
must be skipped; everything before it still works. Some container kernels do
not provide binfmt_misc at all: check with `grep binfmt /proc/filesystems`
before mounting. When the mount or the check fails, there is no system-wide
handler; keep using `~/winesetup/run-wine.sh`, which pre-starts `wineserver`
under Box64 and does not need binfmt_misc.

Register the x86-64 ELF handler (the magic line from Box64's
`system/box64.conf.cmake`) and the PE ("MZ") handler:

```bash
sudo tee /proc/sys/fs/binfmt_misc/register >/dev/null <<'EOF'
:box64:M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x3e\x00:\xff\xff\xff\xff\xff\xff\xff\x00\x00\x00\x00\xff\xff\xff\xff\xff\xfe\xff\xff\xff:/usr/local/bin/box64:
EOF

sudo tee /proc/sys/fs/binfmt_misc/register >/dev/null <<'EOF'
:wine:M::MZ::\xff\xff:/usr/local/bin/wine:F
EOF

ls /proc/sys/fs/binfmt_misc/
```

The listing must contain `box64` and `wine`. If a registration fails with
`File exists`, the handler is already registered; remove it first with
`sudo sh -c 'echo -1 > /proc/sys/fs/binfmt_misc/box64'`.

Registration does not survive a device restart; re-run these commands after
each one.

## 9. Verify a running program

```bash
# the emulated process and the Wineserver are alive
ps aux | grep -E '[w]ineserver|YourProgram.exe'

# the window is mapped on the X display
DISPLAY=${DISPLAY:-:0} xwininfo -root -tree | grep -i yourprogram
```

For Unity games, the player log confirms the renderer DXVK selected:

```bash
tail -40 ~/.wine-ft/drive_c/users/$(id -un)/AppData/LocalLow/<Company>/<Product>/Player.log
```

The line that matters:

```text
Renderer: Mali-G610 MC4 (ID=0xa8670005)
```

That is the Mali GPU driven through PanVK and DXVK, not software rendering.

## 10. Troubleshooting

`wine: could not exec wineserver`

Wine tried to start a child process the kernel cannot run. Start the server
under Box64 as in step 4, or complete step 8. This is the single most common
failure on ARM64.

`error while loading shared libraries: libX…so`

Wine's Unix side is missing a library. Find its Fedora package and install it:

```bash
sudo dnf provides '*/libXcursor.so.1'
sudo dnf install -y libXcursor
```

The package list in step 1 covers the usual ones.

`Error loading needed lib libgcc_s.so.1`

Box64 cannot find the x86-64 libraries shipped in its own package. Export the
directory as in step 4:

```bash
export BOX64_LD_LIBRARY_PATH=~/winesetup/box64/usr/lib/box64-x86_64-linux-gnu
```

Installing Fedora's aarch64 `libgcc` does not help here: the emulated Wine
libraries need the x86-64 build, which only the Box64 package provides.

The program starts and immediately exits with no message

Run it with diagnostics and keep the log:

```bash
DXVK_LOG_LEVEL=info ~/winesetup/run-wine.sh /path/to/YourProgram.exe 2>&1 | tee /tmp/wine-dxvk.log
```

The first run compiles shaders into
`~/.wine-ft/drive_c/users/$(id -un)/AppData/Local/dxvk/`. A slow or stuttering
first launch is expected until that cache exists.

DXVK reports llvmpipe or fails to create a Vulkan instance

`echo $VK_DRIVER_FILES` must point at
`/usr/share/vulkan/icd.d/panfrost_icd.aarch64.json`, and `vulkaninfo --summary`
must list the Mali device. Install the custom PanVK package as in
`x11/fedora.md` and start a new session; DXVK cannot use llvmpipe usefully.

`d3d12: failed to create D3D12 device (0x80004002)`

Expected. DXVK implements Direct3D 9/10/11, not 12; D3D12 would need
vkd3d-proton. Programs that try D3D12 first and fall back to D3D11, which
includes this Unity build, run on the D3D11 path.

Low frame rate

First confirm it is not the shader cache above. Then try Box64's large-block
dynarec by adding this line to the launcher before `exec`:

```bash
export BOX64_DYNAREC_BIGBLOCK=1
```

Remove it if a program becomes unstable. For an on-screen frame counter, launch
with `DXVK_HUD=fps`. Note that all x86 code runs through emulation, so frame
rates will not match x86 hardware.

32-bit only programs fail

The Kron4ek `amd64` build handles 64-bit PE through Box64. A 32-bit-only
program also needs Box86, installed next to Box64 the same way; Fedora does
not package it, so build it from source or extract a Debian build. It is not
required for 64-bit games.

Mono or Gecko install prompts appear

They come from a prefix created without the override in step 4. Answer no, or
recreate the prefix with `WINEDLLOVERRIDES="mscoree,mshtml="` present.

The prefix is stuck after a crash

Kill the stale server, then start again:

```bash
export WINEBIN=~/winesetup/wine-11.23-amd64/bin
export BOX64BIN=~/winesetup/box64/usr/local/bin
$BOX64BIN/box64 $WINEBIN/wineserver -k
```

## 11. Paths after installation

- Box64 binary: `~/winesetup/box64/usr/local/bin/box64`
- Box64 x86-64 support libraries: `~/winesetup/box64/usr/lib/box64-x86_64-linux-gnu`
- Wine 11.23: `~/winesetup/wine-11.23-amd64`
- DXVK source archive: `~/winesetup/dxvk-3.2.1`
- Wine prefix with DXVK installed: `~/.wine-ft`
- Shader cache: `~/.wine-ft/drive_c/users/$(id -un)/AppData/Local/dxvk`
- Launcher: `~/winesetup/run-wine.sh`
