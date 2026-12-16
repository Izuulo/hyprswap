#!/usr/bin/env bash
# tests/lib/overlay.sh: writes inside never reach the real files; the processes inside can't see the outside ones.
set -uo pipefail
unset "${!HYPRSWAP_@}" XDG_STATE_HOME XDG_CONFIG_HOME XDG_DATA_HOME   # the caller's hyprswap/XDG settings must not steer these checks
K=$(cd "$(dirname "$0")/.." && pwd)
. "$K/tests/lib/overlay.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0
check() { if eval "$1"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $2"; fi; }
mkdir -p "$T/home/.config"; echo orig > "$T/home/.config/f"
export HOME=$T/home
check 'in_overlay sh -c "echo changed > \$HOME/.config/f; rm -f \$HOME/.config/f; mkdir \$HOME/new; [ -d \$HOME/new ]"' "writes work inside"
check '[ "$(cat "$T/home/.config/f")" = orig ] && [ ! -e "$T/home/new" ]' "nothing reached the real files"
check '[ "$(in_overlay sh -c "cat \$HOME/.config/f")" = orig ]' "the real files are visible inside"
check '[ "$(in_overlay sh -c "ls -A /run/user | wc -l")" = 0 ]' "/run/user hidden"
check '[ "$(in_overlay pgrep -c .)" -lt 5 ]' "own PID namespace"
check '! in_overlay sh -c "exit 3"; [ "$(in_overlay sh -c "exit 3"; echo $?)" = 3 ]' "exit status passed through"
mkdir -p "$T/rw"; OVERLAY_EXTRA_BIND=$T/rw in_overlay sh -c "echo kept > $T/rw/f"
check '[ "$(cat "$T/rw/f")" = kept ]' "OVERLAY_EXTRA_BIND is writable through"
check '[ "$(overlay_hyprswap list --names)" = home ] && [ ! -e "$T/home/.local/state/hyprswap" ]' "overlay_hyprswap runs hyprswap without writing its state"
check '! overlay_hyprswap which nosuch 2>/dev/null' "overlay_hyprswap passes hyprswap's exit status through"
mkdir -p "$T/home/.local/state/kigae"; echo home > "$T/home/.local/state/kigae/current"
check '[ "$(overlay_hyprswap status --name 2>/dev/null)" = home ] && [ -d "$T/home/.local/state/kigae" ] && [ ! -L "$T/home/.local/state/kigae" ] && [ ! -e "$T/home/.local/state/hyprswap" ]' "overlay_hyprswap: kigae's old state moves inside, stays put outside"
check '[ "$(in_overlay sh -c "ls -A /run/dbus | wc -l")" = 0 ]' "system bus hidden"
check '[ -z "$(in_overlay sh -c "ls -d /dev/i2c-* /dev/hidraw* /dev/input /dev/nvidia* /dev/dri 2>/dev/null")" ]' "no i2c, hidraw, input or GPU nodes by default"
if [ -e /dev/dri ]; then
  check '[ "$(OVERLAY_GPU=1 in_overlay sh -c "ls -d /dev/dri /dev/nvidia* 2>/dev/null")" = "$(ls -d /dev/dri /dev/nvidia* 2>/dev/null)" ] && [ -z "$(OVERLAY_GPU=1 in_overlay sh -c "ls -d /dev/i2c-* /dev/hidraw* 2>/dev/null")" ]' "OVERLAY_GPU=1 adds the GPU nodes and nothing else"
fi
check '[ "$(in_overlay sh -c "grep -c @ /proc/net/unix")" = 0 ]' "no abstract unix sockets visible (own network namespace)"
if command -v socat >/dev/null; then   # one of ours, listening outside: reachable outside, not inside
  ab=hyprswap-overlay-test-$$; socat ABSTRACT-LISTEN:"$ab",fork /dev/null 2>/dev/null & sp=$!; sleep 0.3
  check 'socat -u /dev/null ABSTRACT-CONNECT:"$ab" && ! in_overlay socat -u /dev/null ABSTRACT-CONNECT:"$ab" 2>/dev/null' "an abstract socket outside can't be reached inside"
  kill "$sp" 2>/dev/null; wait "$sp" 2>/dev/null
fi
# Only the nested Hyprland gets the GPU: hyprswap-nested.sh's --inner call has OVERLAY_GPU=1, nothing else does
N=$K/tests/hyprswap-nested.sh
check 'grep -q "^ *OVERLAY_WAYLAND=1 OVERLAY_GPU=1 OVERLAY_EXTRA_BIND=\$SB in_overlay env -i " "$N" && [ "$(grep -c OVERLAY_GPU=1 "$N")" = 1 ] && ! grep -q OVERLAY_GPU "$K/tests/hyprswap-safe.sh" && ! sed -n "/^overlay_hyprswap()/,/^}/p" "$K/tests/lib/overlay.sh" | grep -q OVERLAY_GPU' "OVERLAY_GPU=1 on the nested --inner call only"
echo "overlay: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
