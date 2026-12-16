#!/usr/bin/env bash
# Nested test tier for hyprswap profiles:
# start the profile's whole Hyprland as a window inside the running session and check that its shell comes up and
# its monitor rules apply, without switching, logging out or touching the running desktop.
#   tests/hyprswap-nested.sh <profile> [--timeout S] [--keep] [--shot] [--exec CMD]
#     --timeout S  how long to wait for the profile's ready= layer (default 45)
#     --keep       leave the sandbox folder (logs, execs.log, screenshots) instead of deleting it
#     --shot       save a screenshot of each fake monitor to the sandbox (implies --keep)
#     --exec CMD   afterwards run CMD (sh) against the nested instance and check the monitors again
#
# Isolation: the nested Hyprland and every --exec command run inside tests/lib/overlay.sh (bubblewrap: / read-only,
# the real home behind an overlay whose writes vanish, a fresh /tmp with only this sandbox folder bound, /run/user
# hidden but for the parent Wayland socket, its own PID namespace), and every hyprswap call goes through it too (hyprswap
# creates its state folder and moves kigae's old state on its first run). Inside that, the nested Hyprland runs with
#   - HOME = a throwaway home: the live base's links (copied as links), then the profile's links over them
#   - its own XDG_RUNTIME_DIR (so its instance, qs instances and sockets live in the sandbox, and systemctl --user
#     can't find the user manager), its own session bus (dbus-run-session), env -i (nothing inherited but PATH/LANG)
#   - stub pkill/killall/systemctl/notify-send first on PATH (scripts like bar.sh `pkill -x waybar`)
#   - a wrapper config (nested.lua) that skips startup commands with side effects outside the sandbox (keyrings,
#     polkit agents, KWallet, hypridle, matugen/wallpaper hooks, mpris-proxy, gammastep, ...) and logs every exec
# Monitors: the nested instance gets headless outputs named like the real ones (DP-3, DP-1), so the profile's
# monitor rules apply to them; each is compared with the live monitor of that name (a difference is a warning: the
# profile may set it differently). The window opens on workspace 5 without focus; that exec is the only thing sent to
# the live Hyprland. Cleanup ends only processes carrying this sandbox's runtime dir.
set -uo pipefail
K=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
. "$K/tests/lib/overlay.sh"

if [ "${1:-}" = --inner ]; then   # run by the outer Hyprland's exec_cmd: become the nested session, in the overlay
  SB=$2
  case $SB in /tmp/dn.*) ;; *) echo "hyprswap-nested: --inner needs a sandbox made by this script" >&2; exit 2 ;; esac
  # This process has the live compositor's environment: point WAYLAND_DISPLAY at the parent socket by its full path,
  # so in_overlay binds exactly that one socket out of /run/user.
  export WAYLAND_DISPLAY; WAYLAND_DISPLAY=$(cat "$SB/parent-wayland")
  OVERLAY_WAYLAND=1 OVERLAY_GPU=1 OVERLAY_EXTRA_BIND=$SB in_overlay env -i HOME="$SB/home" XDG_RUNTIME_DIR="$SB/r" WAYLAND_DISPLAY="$WAYLAND_DISPLAY" \
    PATH="$SB/stub:$(cat "$SB/path")" LANG="${LANG:-C.UTF-8}" XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=Hyprland \
    HYPRSWAP_HOME="$(cat "$SB/hyprswap-home")" HYPRSWAP_NESTED=1 HYPRSWAP_NESTED_LOG="$SB/execs.log" QS_UPSTREAM="$(cat "$SB/qs-upstream")" \
    dbus-run-session -- Hyprland -c "$SB/nested.lua" > "$SB/hyprland.log" 2>&1
  exit
fi

p=${1:?usage: tests/hyprswap-nested.sh <profile> [--timeout S] [--keep] [--shot]}; shift
T=45; keep=""; shot=""; then=""
while [ $# -gt 0 ]; do
  case $1 in
    --timeout) T=$2; shift ;;
    --keep) keep=1 ;;
    --shot) shot=1; keep=1 ;;
    --exec) then=$2; shift ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac; shift
done
PF=$(overlay_hyprswap which "$p" 2>/dev/null | cut -f1) && [ -n "$PF" ] || { echo "no profile $p (hyprswap list)" >&2; exit 2; }
[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [ -n "${WAYLAND_DISPLAY:-}" ] || { echo "needs a running Hyprland session" >&2; exit 2; }
ready=$(sed -n 's/^ready=//p' "$PF" | tail -1)
live_mons=$(hyprctl monitors -j)   # the real monitors: the nested instance gets headless ones with the same names
names=$(jq -r '.[].name' <<<"$live_mons")
[ -n "$names" ] || { echo "hyprctl monitors found no live monitors" >&2; exit 2; }

SB=$(mktemp -d /tmp/dn.XXXXXX)   # short: unix socket paths (run/hypr/<61-char instance>/.socket2.sock) max 108 bytes
mkdir -p "$SB/home" "$SB/r" "$SB/stub"; chmod 700 "$SB/r"
case $WAYLAND_DISPLAY in /*) echo "$WAYLAND_DISPLAY" ;; *) echo "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ;; esac > "$SB/parent-wayland"
echo "$PATH" > "$SB/path"
echo "${QS_UPSTREAM:-$HOME/.local/opt/quickshell-upstream}" > "$SB/qs-upstream"   # the private Quickshell lives in the real home
echo "${HYPRSWAP_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/hyprswap/sources}" > "$SB/hyprswap-home"   # fetched sources, which the links may point into
nested=""   # the nested instance's signature, once it is up: cleanup only ever talks to that one
cleanup() {
  [ -n "$nested" ] && HYPRLAND_INSTANCE_SIGNATURE=$nested XDG_RUNTIME_DIR=$SB/r timeout 3 hyprctl dispatch 'hl.dsp.exit()' >/dev/null 2>&1
  for _ in $(seq 25); do
    pids=$(grep -lsz "^XDG_RUNTIME_DIR=$SB/r\$" /proc/[0-9]*/environ 2>/dev/null | cut -d/ -f3)
    [ -z "$pids" ] && break
    sleep 0.2
  done
  # the --inner script, found by its command line: a Hyprland that started late (or never answered) dies with it,
  # since the sandbox runs --die-with-parent
  for c in /proc/[0-9]*/cmdline; do
    [[ "$(tr '\0' ' ' < "$c" 2>/dev/null)" == *"hyprswap-nested.sh --inner $SB " ]] || continue
    pid=${c#/proc/}; pid=${pid%/cmdline}
    [ "$pid" != $$ ] && [ "$(stat -c %u "/proc/$pid" 2>/dev/null)" = "$(id -u)" ] && kill "$pid" 2>/dev/null
  done
  sleep 0.5
  # whatever outlived the nested Hyprland (daemonized shells): only ours, found by this sandbox's runtime dir
  for pid in $(grep -lsz "^XDG_RUNTIME_DIR=$SB/r\$" /proc/[0-9]*/environ 2>/dev/null | cut -d/ -f3); do
    [ "$(stat -c %u "/proc/$pid" 2>/dev/null)" = "$(id -u)" ] && kill "$pid" 2>/dev/null
  done
  if [ -n "$keep" ]; then echo "kept: $SB"; else rm -rf "$SB"; fi
}
trap cleanup EXIT
kg() { OVERLAY_EXTRA_BIND=$SB overlay_hyprswap "$@"; }   # hyprswap, sandboxed; it can write only to $SB
pass=0; fail=0
ok()  { echo "  ok    $*"; pass=$((pass + 1)); }
bad() { echo "  FAIL  $*"; fail=$((fail + 1)); }

# The home: the base as it is live (its links, copied as links: the base owns no paths in hyprswap, it is whatever its
# own installer linked), then the profile's links over it, as a real switch would leave them.
base=$(kg status --base) || { echo "hyprswap status failed" >&2; exit 1; }
[ "$(kg status --name)" = "$base" ] || { echo "the live desktop isn't on the base ($base); switch back first" >&2; exit 2; }
mkdir -p "$SB/home/.config" "$SB/home/.local/bin"
for d in "$HOME/.config" "$HOME/.config/quickshell" "$HOME/.config/caelestia" "$HOME/.local/bin"; do
  [ -d "$d" ] || continue
  rel=${d#"$HOME"/}; mkdir -p "$SB/home/$rel"
  find "$d" -mindepth 1 -maxdepth 1 -type l -exec cp -P -t "$SB/home/$rel" {} +
done
# ~/.local/bin also holds plain scripts (a shim like kigae -> hyprswap) that binds call; copy those too
[ -d "$HOME/.local/bin" ] && find "$HOME/.local/bin" -mindepth 1 -maxdepth 1 -type f -exec cp -p -t "$SB/home/.local/bin" {} +
[ -d "$HOME/.config/menubar" ] && cp -r "$HOME/.config/menubar" "$SB/home/.config/menubar"   # the bar's settings
# hyprswap's config and profile links, so hyprswap run in the nested home (--exec) knows the same profiles
# (before the move from kigae, hyprswap's old name, they are still in ~/.config/kigae)
for d in "$HOME/.config/hyprswap" "$HOME/.config/kigae"; do
  if [ -d "$d" ] && [ ! -L "$d" ]; then mkdir -p "$SB/home/.config/hyprswap" && cp -rPT "$d" "$SB/home/.config/hyprswap"; break; fi
done
# a plain profile file's root=~/... means the real home, not this sandbox's: pin it to the real home in the copies
[ -d "$SB/home/.config/hyprswap/profiles" ] && find "$SB/home/.config/hyprswap/profiles" -maxdepth 1 -type f \
  -exec sed -i -e "s#^root=~/#root=$HOME/#" -e "s#^root=~\$#root=$HOME#" {} +
if [ "$p" != "$base" ]; then
  mkdir -p "$SB/prof"
  kg sandbox "$p" "$SB/prof" || { echo "hyprswap sandbox failed" >&2; exit 1; }
  (cd "$SB/prof" && find . -type l) | while read -r l; do
    l=${l#./}; mkdir -p "$(dirname "$SB/home/$l")"; ln -sfn "$(readlink "$SB/prof/$l")" "$SB/home/$l"
  done
fi

for c in pkill killall systemctl notify-send; do   # never reach real processes or the real user manager
  printf '#!/bin/sh\necho "nested: skipped %s $*" >> "%s/execs.log"\nexit 1\n' "$c" "$SB" > "$SB/stub/$c"
  chmod +x "$SB/stub/$c"
done
cat > "$SB/nested.lua" <<'EOF'
-- tests/hyprswap-nested.sh: load the profile's real config, skipping startup commands that reach outside the sandbox.
local home = os.getenv("HOME")
package.path = home .. "/.config/hypr/?.lua;" .. home .. "/.config/hypr/?/init.lua;" .. package.path
local deny = { "gnome%-keyring", "polkit", "pam_kwallet", "kwallet", "ksecretd", "hypridle", "hyprlock", "lock%.sh",
               "mpris%-proxy", "gammastep", "geoclue", "trash%-empty", "systemctl", "wallpaper%.sh", "skwd", "matugen",
               "wooting", "overview%-daemon", "spotlight/scripts/start", "awww", "ydotool" }
local real = hl.exec_cmd
local function log(s) local f = io.open(os.getenv("HYPRSWAP_NESTED_LOG"), "a"); if f then f:write(s, "\n"); f:close() end end
hl.exec_cmd = function(cmd, ...)
    if type(cmd) == "string" then
        for _, pat in ipairs(deny) do
            if cmd:find(pat) then log("skip  " .. cmd); return end
        end
        log("run   " .. cmd)
        cmd = cmd .. " >> " .. os.getenv("HYPRSWAP_NESTED_LOG"):gsub("execs", "exec-out") .. " 2>&1"   -- output of each, for debugging
    end
    return real(cmd, ...)
end
-- Record what each key bind would run (binds.log), so the test can check the scripts exist in this profile
local dsp_exec = hl.dsp.exec_cmd
hl.dsp.exec_cmd = function(cmd, ...)
    if type(cmd) == "string" then
        local f = io.open(os.getenv("HYPRSWAP_NESTED_LOG"):gsub("execs", "binds"), "a")
        if f then f:write(cmd, "\n"); f:close() end
    end
    return dsp_exec(cmd, ...)
end
dofile(home .. "/.config/hypr/hyprland.lua")
EOF

echo "nested $p (sandbox $SB)"
cmd="$K/tests/hyprswap-nested.sh --inner $SB"
hyprctl dispatch "hl.dsp.exec_cmd(\"$cmd\", { workspace = \"5 silent\", no_focus = true })" >/dev/null

# Talk to the nested instance from here on
export XDG_RUNTIME_DIR=$SB/r
sock=""
for _ in $(seq 100); do
  sock=$(ls -d "$SB"/r/hypr/*/ 2>/dev/null | head -1)
  [ -n "$sock" ] && [ -S "$sock/.socket.sock" ] && break
  sleep 0.2
done
if [ -z "$sock" ] || [ ! -S "$sock/.socket.sock" ]; then
  bad "nested Hyprland didn't start (log: $SB/hyprland.log, $SB/r/hypr/*/hyprland.log)"; grep -E "ERR|CRIT" "$SB/hyprland.log" "$SB"/r/hypr/*/hyprland.log 2>/dev/null | tail -5; keep=1; exit 1
fi
nested=$(basename "$sock"); export HYPRLAND_INSTANCE_SIGNATURE=$nested
ok "nested Hyprland up ($(hyprctl version -j | jq -r .tag))"
errs=$(hyprctl configerrors 2>/dev/null | grep -v '^$' | grep -vi 'no errors')
[ -z "$errs" ] && ok "config loaded without errors" || bad "config errors: $(head -3 <<<"$errs")"

# Fake monitors with the real names, so the monitor rules for them apply
for n in $names; do hyprctl output create headless "$n" >/dev/null 2>&1; done
sleep 1
warn_n=0
check_monitors() {  # each fake monitor against the live monitor of the same name; differences are warnings
  local mons n want got
  mons=$(hyprctl monitors -j)
  for n in $names; do
    want=$(jq -r --arg n "$n" '.[] | select(.name == $n) | "\(.width)x\(.height)@\(.refreshRate|floor) at \(.x)x\(.y) scale \(.scale) transform \(.transform)"' <<<"$live_mons")
    got=$(jq -r --arg n "$n" '.[] | select(.name == $n) | "\(.width)x\(.height)@\(.refreshRate|floor) at \(.x)x\(.y) scale \(.scale) transform \(.transform)"' <<<"$mons")
    if [ -z "$got" ]; then bad "$n: no such monitor in the nested instance"
    elif [ "$got" = "$want" ]; then ok "$n: $got"
    else echo "  warn  $n: $got (live: $want; the profile sets it differently)"; warn_n=$((warn_n + 1)); fi
  done
}
check_monitors

# The profile's shell: its ready= layer must show up
if [ -n "$ready" ]; then
  found=""
  for _ in $(seq $((T * 2))); do
    found=$(hyprctl layers -j 2>/dev/null | jq -r '.. | .namespace? // empty' | grep -E -m1 -- "$ready")
    [ -n "$found" ] && break
    sleep 0.5
  done
  [ -n "$found" ] && ok "ready layer '$found' (matches $ready)" || bad "no layer matching '$ready' after ${T}s"
fi

# Key binds that run a script by absolute path: the script must exist in this profile (a bind into the other
# desktop's ~/.config/hypr breaks as soon as that folder is relinked)
missing=$(grep -o '^/[^ ]*' "$SB/binds.log" 2>/dev/null | sort -u | while read -r f; do [ -e "$f" ] || echo "$f"; done)
nb=$(sort -u "$SB/binds.log" 2>/dev/null | wc -l)
[ -z "$missing" ] && ok "$nb bind commands, every script they name exists" || bad "binds run missing scripts: $(echo $missing)"
dups=$(hyprctl binds -j | jq -r '.[] | "\(.submap) \(.modmask) \(.key|ascii_downcase) \(.mouse)"' | sort | uniq -d)
[ -z "$dups" ] && ok "no key is bound twice" || bad "keys bound twice (submap modmask key mouse): $(echo $dups)"

# --exec: run a command against the live nested instance (HOME, XDG_RUNTIME_DIR and HYPRLAND_INSTANCE_SIGNATURE
# point at it; NESTED_HOME too), then check the monitors again. For reproducing bugs, e.g. a relink + reload.
if [ -n "$then" ]; then
  echo "  exec  $then"
  OVERLAY_EXTRA_BIND=$SB in_overlay env HOME="$SB/home" XDG_RUNTIME_DIR="$SB/r" HYPRLAND_INSTANCE_SIGNATURE="$nested" \
    NESTED_HOME="$SB/home" HYPRSWAP_HOME="$(cat "$SB/hyprswap-home")" sh -c "cd \$HOME && $then" 2>&1 | sed 's/^/        /'
  sleep 1
  check_monitors
fi

if [ -n "$shot" ] && command -v grim >/dev/null; then
  sleep 2
  for n in $names; do
    WAYLAND_DISPLAY=$(ls "$SB"/r/wayland-* 2>/dev/null | grep -v lock | head -1) grim -o "$n" "$SB/$n.png" 2>/dev/null \
      && echo "  shot  $SB/$n.png"
  done
fi
[ -s "$SB/execs.log" ] && { echo "  startup commands (execs.log; their output is in exec-out.log):"; sed 's/^/    /' "$SB/execs.log"; }
echo "$pass passed, $fail failed, $warn_n warnings"
[ "$fail" -eq 0 ]
