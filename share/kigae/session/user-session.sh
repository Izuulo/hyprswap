#!/bin/sh
# The command a login screen should run for kigae: the kigae-session loop (so `kigae switch` can restart Hyprland
# with another desktop without logging out), or plain start-hyprland when the loop is missing or fails at once.
# A broken loop can never lock you out.
# greetd: copy this somewhere the greeter can run it and use that path as the session command. Keep it one word:
# greetd 0.10 joins the command with plain spaces before handing it to sh, so `sh -c '<script>'` falls apart.
# The loop: ~/.local/bin/kigae-session (make link; make install points S= at its PREFIX), else the one on PATH.
LOG=${XDG_STATE_HOME:-$HOME/.local/state}/kigae/session.log
S=$HOME/.local/bin/kigae-session
[ -x "$S" ] || S=$(command -v kigae-session 2>/dev/null) || S=""
if [ -n "$S" ] && [ -x "$S" ]; then
    t0=$(date +%s)
    "$S" && exit 0
    rc=$?
    [ $(( $(date +%s) - t0 )) -ge "${KIGAE_HOOK_QUICK:-5}" ] && exit "$rc"   # it ran: a real session that ended badly
    mkdir -p "$(dirname "$LOG")"
    echo "$(date '+%F %T') user-session: kigae-session failed at once ($rc), starting plain Hyprland" >> "$LOG"
fi
exec start-hyprland
