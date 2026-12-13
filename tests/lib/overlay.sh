# Source this, then: in_overlay <cmd> [args...]
# Runs <cmd> against the real home with every write thrown away: bubblewrap mounts an overlay on $HOME whose upper
# layer is an invisible tmpfs, the rest of / is read-only, /tmp is fresh, and the PID namespace is its own (kill and
# pkill can't reach real processes). /run/user is hidden (no session bus, no Hyprland socket) unless
# OVERLAY_WAYLAND=1, which binds only the parent Wayland socket (for the nested tier). Needs bubblewrap >= 0.9.
in_overlay() {
  command -v bwrap >/dev/null || { echo "overlay: bwrap (bubblewrap) is needed" >&2; return 2; }
  local h; h=$(cd "$HOME" && pwd -P)
  local args=(--ro-bind / / --dev-bind /dev /dev --proc /proc --tmpfs /tmp
              --overlay-src "$h" --tmp-overlay "$h"
              --tmpfs /run/user --unshare-pid --unshare-ipc --die-with-parent
              --unsetenv XDG_STATE_HOME --unsetenv XDG_CONFIG_HOME --unsetenv DBUS_SESSION_BUS_ADDRESS
              --setenv KIGAE_NO_EXIT 1 --setenv KIGAE_NO_NOTIFY 1 --setenv KIGAE_NO_SPLASH 1 --setenv KIGAE_IN_OVERLAY 1)
  if [ "${OVERLAY_WAYLAND:-}" = 1 ] && [ -n "${WAYLAND_DISPLAY:-}" ]; then
    local w=$WAYLAND_DISPLAY; [[ $w == /* ]] || w=$XDG_RUNTIME_DIR/$w
    args+=(--dir "$(dirname "$w")" --bind "$w" "$w")
  else
    args+=(--unsetenv WAYLAND_DISPLAY --unsetenv HYPRLAND_INSTANCE_SIGNATURE --unsetenv DISPLAY)
  fi
  bwrap "${args[@]}" -- "$@"
}
