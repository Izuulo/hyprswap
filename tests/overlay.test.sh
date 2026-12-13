#!/usr/bin/env bash
# tests/lib/overlay.sh: writes inside never reach the real files; the processes inside can't see the outside ones.
set -uo pipefail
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
check '[ "$(overlay_kigae list --names)" = home ] && [ ! -e "$T/home/.local/state/kigae" ]' "overlay_kigae runs kigae without writing its state"
check '! overlay_kigae which nosuch 2>/dev/null' "overlay_kigae passes kigae's exit status through"
mkdir -p "$T/home/.local/state/yomichi/dots"; echo home > "$T/home/.local/state/yomichi/dots/current"
check '[ "$(overlay_kigae status --name 2>/dev/null)" = home ] && [ -d "$T/home/.local/state/yomichi/dots" ] && [ ! -L "$T/home/.local/state/yomichi/dots" ] && [ ! -e "$T/home/.local/state/kigae" ]' "overlay_kigae: dots' old state moves inside, stays put outside"
echo "overlay: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
