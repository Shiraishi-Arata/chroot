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
