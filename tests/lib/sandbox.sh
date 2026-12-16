# Source this at the top of a test to run the rest of it inside a bubblewrap sandbox where the real desktop can't be
# touched, even by a bug in the test or in the code under test:
#   - the whole filesystem is read-only, the real home is hidden behind an empty tmpfs (only the repo shows, read-only)
#   - /tmp and /run/user are fresh tmpfs: no session bus, no Hyprland socket, no Wayland display
#   - own PID, IPC, network and UTS namespaces: pkill/kill only see the test's own processes
#   - the Hyprland/Wayland/D-Bus variables are unset, and hyprctl, notify-send, qs, systemd-run and busctl are
#     stubs that only log to $SANDBOX_CALLS
# Before the test runs, probes check each of these and refuse to go on if one doesn't hold.
# Needs bwrap (bubblewrap). Usage: . "$(dirname "$0")/lib/sandbox.sh"
if [ -z "${HYPRSWAP_IN_SANDBOX:-}" ]; then
  command -v bwrap >/dev/null || { echo "sandbox: bwrap (bubblewrap) is needed to run this test safely" >&2; exit 2; }
  _sb_self=$(readlink -f "$0")
  _sb_repo=$(cd "$(dirname "$_sb_self")/.." && pwd -P)   # tests/<x>.sh -> the repo
  _sb_home=$(cd "$HOME" && pwd -P)
  exec bwrap --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp --tmpfs /run/user --tmpfs "$_sb_home" \
    --ro-bind "$_sb_repo" "$_sb_repo" --remount-ro "$_sb_home" \
    --unshare-pid --unshare-ipc --unshare-net --unshare-uts --die-with-parent --new-session \
    --unsetenv HYPRLAND_INSTANCE_SIGNATURE --unsetenv WAYLAND_DISPLAY --unsetenv DISPLAY \
    --unsetenv DBUS_SESSION_BUS_ADDRESS --unsetenv HYPRSWAP_SESSION --unsetenv XDG_STATE_HOME --unsetenv XDG_CONFIG_HOME \
    --unsetenv HYPRSWAP_HOME --unsetenv HYPRSWAP_PROFILES --unsetenv HYPRSWAP_YES --unsetenv HYPRSWAP_TRACE \
    --unsetenv KIGAE_SESSION --unsetenv KIGAE_HOME --unsetenv KIGAE_PROFILES --unsetenv KIGAE_YES --unsetenv KIGAE_TRACE \
    --unsetenv YOMICHI_SESSION --unsetenv DOTS_HOME --unsetenv DOTS_PROFILES --unsetenv DOTS_YES --unsetenv DOTS_TRACE \
    --setenv XDG_RUNTIME_DIR /tmp/runtime \
    --setenv HYPRSWAP_IN_SANDBOX 1 --setenv SANDBOX_REAL_HOME "$_sb_home" --setenv SANDBOX_REPO "$_sb_repo" \
    /usr/bin/env bash "$_sb_self" "$@"
fi

# Inside: prove the isolation before anything else runs.
_sb_fail() { echo "sandbox: isolation probe failed: $*; not running the test" >&2; exit 2; }
mkdir -p /tmp/runtime && chmod 700 /tmp/runtime
( : > "$SANDBOX_REAL_HOME/.hyprswap-sandbox-probe" ) 2>/dev/null && _sb_fail "the real home is writable"
_sb_top=${SANDBOX_REPO#"$SANDBOX_REAL_HOME"/}; _sb_top=${_sb_top%%/*}   # the repo's folder in the home (a worktree is deeper)
[ -z "$(ls -A "$SANDBOX_REAL_HOME" | grep -vx "$_sb_top")" ] || _sb_fail "the real home is visible"
( : > "$SANDBOX_REPO/.hyprswap-sandbox-probe" ) 2>/dev/null && _sb_fail "the repo is writable"
[ -z "$(ls -A /run/user)" ] || _sb_fail "/run/user is visible (session bus, Hyprland socket)"
[ "$(pgrep -c . 2>/dev/null)" -lt 20 ] || _sb_fail "host processes are visible (no PID namespace)"
[ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}${WAYLAND_DISPLAY:-}${DBUS_SESSION_BUS_ADDRESS:-}" ] || _sb_fail "desktop variables are set"

# Stubs for everything that reaches the desktop: they log and succeed.
export SANDBOX_CALLS=/tmp/sandbox-calls.log
mkdir -p /tmp/sandbox-stubs
for _sb_c in hyprctl notify-send qs systemd-run busctl; do
  printf '#!/bin/sh\necho "%s $*" >> "$SANDBOX_CALLS"\n' "$_sb_c" > "/tmp/sandbox-stubs/$_sb_c"
  chmod +x "/tmp/sandbox-stubs/$_sb_c"
done
export PATH=/tmp/sandbox-stubs:$PATH
unset _sb_c
