#!/bin/sh
# Private headless display servers for testing on Linux (docs/testing.md
# "Testing on Linux"), so a test never draws on or types into the desktop
# the user is working in:
#   - sway, headless, at a fractional scale (Wayland; wl_drive.py drives it),
#   - weston, headless, with Xwayland (X11 on a free display; x_drive.py).
# Usage: tools/linux/session.sh start|stop DIR [SCALE]
# Prints the environment to source for each. Every runtime file stays in DIR.
set -e
cmd=$1; dir=$(realpath -m "$2"); scale=${3:-1.5}
case $cmd in
start)
    mkdir -p "$dir/sway" "$dir/weston"; chmod 700 "$dir/sway" "$dir/weston"
    cat > "$dir/sway.conf" <<CONF
xwayland disable
output HEADLESS-1 mode --custom 1600x1100@60Hz scale $scale
default_border none
focus_follows_mouse no
CONF
    env -u DISPLAY -u WAYLAND_DISPLAY -u SWAYSOCK XDG_RUNTIME_DIR="$dir/sway" WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 \
        sway -c "$dir/sway.conf" > "$dir/sway.log" 2>&1 &
    echo $! > "$dir/sway.pid"
    env -u DISPLAY -u WAYLAND_DISPLAY XDG_RUNTIME_DIR="$dir/weston" \
        weston --backend=headless --renderer=gl --width=1600 --height=1100 --socket=toki-test --xwayland --debug --idle-time=0 > "$dir/weston.log" 2>&1 &
    echo $! > "$dir/weston.pid"
    sleep 3
    x=$(sed -n 's/.*xserver listening on display \(:[0-9]*\).*/\1/p' "$dir/weston.log" | head -1)
    echo "# Wayland (sway, scale $scale; shots and input: wl_drive.py):"
    echo "export XDG_RUNTIME_DIR=$dir/sway WAYLAND_DISPLAY=wayland-1; unset DISPLAY"
    echo "# X11 (Xwayland $x in weston; input: x_drive.py $x; shots: weston-screenshooter):"
    echo "export XDG_RUNTIME_DIR=$dir/weston WAYLAND_DISPLAY=toki-test DISPLAY=$x TOKI_VIDEO=x11"
    ;;
stop)
    # Only the servers this script started (their PIDs are in DIR).
    for name in sway weston; do
        [ -f "$dir/$name.pid" ] && kill "$(cat "$dir/$name.pid")" 2>/dev/null || true
        rm -f "$dir/$name.pid"
    done
    ;;
esac
