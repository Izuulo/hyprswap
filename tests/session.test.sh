#!/usr/bin/env bash
# The login hook (share/hyprswap/session/user-session.sh), run the way greetd runs it, with fake hyprswap-session and
# start-hyprland. Sandboxed: nothing real is started.
set -uo pipefail
. "$(dirname "$0")/lib/sandbox.sh"
K=$SANDBOX_REPO
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0
check() { if eval "$1"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $2"; fi; }
H=$K/share/hyprswap/session/user-session.sh
fake() {  # fake <hyprswap-session body or "">: a home with that loop, and a start-hyprland that logs it ran
  rm -rf "$T/home" "$T/bin"; mkdir -p "$T/home/.local/bin" "$T/bin"
  printf '#!/bin/sh\necho ran >> "%s/started"\n' "$T" > "$T/bin/start-hyprland"; chmod +x "$T/bin/start-hyprland"
  rm -f "$T/started"
  if [ -n "$1" ]; then printf '#!/bin/sh\n%s\n' "$1" > "$T/home/.local/bin/hyprswap-session"; chmod +x "$T/home/.local/bin/hyprswap-session"; fi
}
run() { env -i HOME=$T/home PATH="$T/bin:/usr/bin:/bin" HYPRSWAP_HOOK_QUICK=1 sh -c "$H"; }   # greetd: one word, through sh

fake 'exit 0';                  run; check '[ ! -e "$T/started" ]' "loop ran and ended: no plain Hyprland"
fake '';                        run; check '[ "$(cat "$T/started")" = ran ]' "no loop installed: plain Hyprland"
fake 'exit 7';                  run; check '[ "$(cat "$T/started")" = ran ]' "loop failed at once: plain Hyprland"
check 'grep -q "failed at once (7)" "$T/home/.local/state/hyprswap/session.log"' "the fallback is logged"
fake 'sleep 1.2; exit 7';       run; rc=$?; check '[ $rc -eq 7 ] && [ ! -e "$T/started" ]' "loop ran a while, then failed: its status, no restart"
# installed elsewhere (no ~/.local/bin/hyprswap-session): the hook finds hyprswap-session on PATH
fake ''; printf '#!/bin/sh\necho loop >> "%s/started"\n' "$T" > "$T/bin/hyprswap-session"; chmod +x "$T/bin/hyprswap-session"
run; check '[ "$(cat "$T/started")" = loop ]' "no ~/.local/bin loop: hyprswap-session from PATH runs, no plain Hyprland"
rm -f "$T/bin/hyprswap-session"
check '[ "$(grep -c "^Exec=hyprswap-session$" "$K/share/hyprswap/session/hyprswap-hyprland.desktop")" = 1 ]' "session entry runs hyprswap-session"
echo "session: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
