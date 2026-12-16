#!/bin/sh
# The command a login screen should run for hyprswap: the hyprswap-session loop (so `hyprswap switch` can restart Hyprland
# with another desktop without logging out), or plain start-hyprland when the loop is missing or fails at once.
# A broken loop can never lock you out.
# greetd: copy this somewhere the greeter can run it and use that path as the session command. Keep it one word:
# greetd 0.10 joins the command with plain spaces before handing it to sh, so `sh -c '<script>'` falls apart.
# The loop: ~/.local/bin/hyprswap-session (make link; make install points S= at its PREFIX), else the one on PATH.
LOG=${XDG_STATE_HOME:-$HOME/.local/state}/hyprswap/session.log
S=$HOME/.local/bin/hyprswap-session
[ -x "$S" ] || S=$(command -v hyprswap-session 2>/dev/null) || S=""
if [ -n "$S" ] && [ -x "$S" ]; then
    t0=$(date +%s)
    "$S" && exit 0
    rc=$?
    [ $(( $(date +%s) - t0 )) -ge "${HYPRSWAP_HOOK_QUICK:-5}" ] && exit "$rc"   # it ran: a real session that ended badly
    mkdir -p "$(dirname "$LOG")"
    echo "$(date '+%F %T') user-session: hyprswap-session failed at once ($rc), starting plain Hyprland" >> "$LOG"
fi
exec start-hyprland
