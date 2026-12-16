# hyprswap modules, session: the saved-logins check, the overlay, the session loop, exiting Hyprland, notifications

# Saved logins (org.freedesktop.secrets) must stay with one owner in every profile, when the config names it
# (secrets=ksecretd keeps them on KWallet; no secrets= line, no check). Every query has a
# timeout: when the name is stuck (a D-Bus activation that never finishes), anything that asks it hangs forever.
secrets_owner() {  # prints the owner's process name, or nothing when nobody answers
  [ -n "${HYPRSWAP_SECRETS_OWNER+x}" ] && { echo "$HYPRSWAP_SECRETS_OWNER"; return; }   # tests
  timeout 3 busctl --user status org.freedesktop.secrets 2>/dev/null | sed -n 's/^Comm=//p'
}
# ksecretd exits with every Hyprland ("The Wayland connection broke") and comes back only when an app asks for a
# saved login, so a switch soon after a Hyprland restart can find nobody there. Ask D-Bus to start the service (what
# the first app would do), then look again: whatever the service files start is judged like any other owner.
secrets_start_owner() {  # starts the service, prints the owner afterwards (nothing when nobody came up)
  [ -n "${HYPRSWAP_SECRETS_OWNER+x}" ] && { echo "${HYPRSWAP_SECRETS_STARTS:-}"; return; }   # tests
  timeout 5 busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus \
    StartServiceByName su org.freedesktop.secrets 0 >/dev/null 2>&1
  secrets_owner
}
secrets_problem() {  # prints what is wrong, nothing when all is well (or the check is off)
  [ -n "$SECRETS_WANT" ] || return 0
  local o; o=$(secrets_owner)
  # Between two Hyprland runs (apply-pending) ksecretd has just exited with the compositor ("The Wayland connection
  # broke"), so nobody answering is expected there; another owner (gnome-keyring) is still refused.
  [ -z "$o" ] && [ -n "${BETWEEN_RUNS:-}" ] && return 0
  [ -n "$o" ] || o=$(secrets_start_owner)
  [ "$o" = "$SECRETS_WANT" ] || { echo "saved logins are served by '${o:-nobody (not answering)}', not $SECRETS_WANT (fix: hyprswap secrets --fix)"; return; }
  [ "$SECRETS_WANT" = ksecretd ] && [ -z "${HYPRSWAP_SECRETS_OWNER+x}" ] && pgrep -u "$(id -u)" -x gnome-keyring-d >/dev/null \
    && echo "gnome-keyring is running next to KWallet (fix: hyprswap secrets --fix)"
  return 0
}
secrets_fix() {  # hand the name back to ksecretd: end the other owner by PID, start ksecretd directly
  local pid o
  [ "$SECRETS_WANT" = ksecretd ] || { echo "hyprswap: secrets --fix only hands saved logins back to KWallet (secrets=ksecretd)" >&2; return 1; }
  o=$(secrets_owner)
  pid=$(timeout 3 busctl --user status org.freedesktop.secrets 2>/dev/null | sed -n 's/^PID=//p')
  [ -n "$pid" ] && [ "$o" != ksecretd ] && kill "$pid" 2>/dev/null
  pkill -u "$(id -u)" -x gnome-keyring-d 2>/dev/null   # the kernel cuts names to 15 chars; -x never matches us
  pkill -u "$(id -u)" -x ksecretd 2>/dev/null
  pkill -u "$(id -u)" -x kwalletd6 2>/dev/null
  sleep 0.5
  # Started directly, not by D-Bus activation: that clears an activation that got stuck.
  systemd-run --user --collect --quiet /usr/bin/ksecretd || return 1
  sleep 1
  o=$(secrets_owner)
  [ "$o" = ksecretd ] || { echo "hyprswap: still not KWallet (owner: ${o:-nobody})" >&2; return 1; }
  echo "saved logins are back on KWallet; it is locked now, so the next app asks for your password once"
}

# --- the session ------------------------------------------------------------------------------------------------
fly_away() {  # every monitor slides to its own empty workspace, so the windows fly off before the overlay
  [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [ -z "${HYPRSWAP_NO_EXIT:-}" ] || return 0
  local m
  for m in $(hyprctl monitors -j 2>/dev/null | jq -r '.[].name'); do
    hyprctl dispatch "hl.dsp.focus({ monitor = \"$m\" })" >/dev/null
    hyprctl dispatch "hl.dsp.focus({ workspace = \"name:hyprswap-$m\" })" >/dev/null
  done
}

splash() {  # splash in|out [profile]
  local mode=$1 p=${2:-$(current)} f
  [ -n "${HYPRSWAP_NO_SPLASH:-}" ] && return 0
  if [ "$mode" = in ]; then
    [ -f "$S/just-switched" ] || return 0
    p=$(cat "$S/just-switched"); rm -f "$S/just-switched"
  fi
  f=$(pfile "$p") || return 0
  command -v qs >/dev/null || return 0
  [ "$mode" = out ] && fly_away
  HYPRSWAP_MODE=$mode HYPRSWAP_TITLE=$(title "$p") HYPRSWAP_READY=$(key "$f" ready) HYPRSWAP_PROFILE=$p HYPRSWAP_BASE=$BASE \
    HYPRSWAP_BASE_TITLE=$(title "$BASE") HYPRSWAP_BIN=$K/bin/hyprswap HYPRSWAP_YES=1 \
    setsid -f qs -p "$K/share/hyprswap/switcher/shell.qml" >/dev/null 2>&1 9>&- &
}

in_loop() {  # is a hyprswap-session loop running for this login?
  [ -n "${HYPRSWAP_SESSION:-}" ] && return 0
  local pid; pid=$(cat "$S/session.pid" 2>/dev/null) || return 1
  # yomichi-session: the loop's name before hyprswap; the shim in ~/.local/bin still runs under it until the login hook
  # calls hyprswap-session. Remove once no machine runs the old loop.
  tr '\0' ' ' 2>/dev/null < "/proc/$pid/cmdline" | grep -qE 'hyprswap-session|yomichi-session'
}

exit_hyprland() {
  [ -n "${HYPRSWAP_NO_EXIT:-}" ] && return 0
  hyprctl dispatch 'hl.dsp.exit()' >/dev/null
}

hypr_alive() {  # Hyprland still answers after ~2 s (polled; false as soon as it stops answering)
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do hyprctl version >/dev/null 2>&1 || return 1; sleep 0.2; done
  return 0
}

say() {  # say <message>: stderr, plus a notification when run from a key bind
  echo "hyprswap: $*" >&2
  [ -z "${HYPRSWAP_NO_NOTIFY:-}" ] && command -v notify-send >/dev/null && notify-send -a hyprswap "hyprswap" "$*" 2>/dev/null || true
}
