# Source this, then: in_overlay <cmd> [args...]
# Runs <cmd> against the real home with every write thrown away: bubblewrap mounts an overlay on $HOME whose upper
# layer is an invisible tmpfs, the rest of / is read-only, /tmp is fresh, and the PID namespace is its own (kill and
# pkill can't reach real processes). Nothing inside can reach the live session or hardware: /run/user is hidden (no
# session bus, no Hyprland socket), so is the system bus (/run/dbus: logind would take the caller for the live
# session), /dev is a minimal one (no i2c, hidraw, input, shared /dev/shm) and the network namespace is its own (no
# abstract unix sockets such as Xwayland's; path sockets that are bound still work).
#   OVERLAY_WAYLAND=1        bind only the parent Wayland socket (the nested tier)
#   OVERLAY_GPU=1            bind the GPU nodes: /dev/dri and every /dev/nvidia* (the nested tier)
#   OVERLAY_EXTRA_BIND=<dir> bind one folder read-write (the nested tier's sandbox in /tmp)
# Needs bubblewrap >= 0.9.
in_overlay() {
  command -v bwrap >/dev/null || { echo "overlay: bwrap (bubblewrap) is needed" >&2; return 2; }
  local h; h=$(cd "$HOME" && pwd -P)
  local args=(--ro-bind / / --dev /dev --proc /proc --tmpfs /tmp
              --overlay-src "$h" --tmp-overlay "$h"
              --tmpfs /run/user --tmpfs /run/dbus --unshare-pid --unshare-ipc --unshare-net --die-with-parent
              --unsetenv XDG_STATE_HOME --unsetenv XDG_CONFIG_HOME --unsetenv DBUS_SESSION_BUS_ADDRESS
              --setenv HYPRSWAP_NO_EXIT 1 --setenv HYPRSWAP_NO_NOTIFY 1 --setenv HYPRSWAP_NO_SPLASH 1 --setenv HYPRSWAP_IN_OVERLAY 1)
  if [ "${OVERLAY_WAYLAND:-}" = 1 ] && [ -n "${WAYLAND_DISPLAY:-}" ]; then
    local w=$WAYLAND_DISPLAY; [[ $w == /* ]] || w=${XDG_RUNTIME_DIR:?overlay: WAYLAND_DISPLAY is relative but XDG_RUNTIME_DIR is unset}/$w
    [ -S "$w" ] || { echo "overlay: no Wayland socket at $w" >&2; return 2; }
    args+=(--dir "$(dirname "$w")" --bind "$w" "$w")
  else
    args+=(--unsetenv WAYLAND_DISPLAY --unsetenv HYPRLAND_INSTANCE_SIGNATURE --unsetenv DISPLAY)
  fi
  if [ "${OVERLAY_GPU:-}" = 1 ]; then   # /sys and /run/udev stay readable (--ro-bind /) for the DRM device lookup
    local g
    for g in /dev/dri /dev/nvidia*; do [ -e "$g" ] && args+=(--dev-bind "$g" "$g"); done
  fi
  if [ -n "${OVERLAY_EXTRA_BIND:-}" ]; then   # after --tmpfs /tmp, so a folder in /tmp shows through
    [ -d "$OVERLAY_EXTRA_BIND" ] || { echo "overlay: no folder $OVERLAY_EXTRA_BIND to bind" >&2; return 2; }
    args+=(--bind "$OVERLAY_EXTRA_BIND" "$OVERLAY_EXTRA_BIND")
  fi
  bwrap "${args[@]}" -- "$@"
}

# overlay_hyprswap <args...>: this checkout's bin/hyprswap inside in_overlay. Every hyprswap run creates its state folder and
# moves kigae's old state and config (hyprswap's old name) on its first run, so a test never runs hyprswap against the real home any other way. The
# overlay is fresh each time, so that move happens (invisibly) on every call; its notice is dropped from stderr.
# bubblewrap's overlay (unprivileged: no redirect_dir) can't rename a folder that comes from the real home (EXDEV),
# and hyprswap moves kigae's folders with `mv --no-copy`, so inside the overlay each is first replaced by a copy of
# itself, which lives only in the overlay and can be renamed.
_OVERLAY_K=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)
overlay_hyprswap() {
  local rc
  { in_overlay sh -c 'for o in "$HOME/.local/state/kigae" "$HOME/.config/kigae"; do
      if [ -d "$o" ] && [ ! -L "$o" ]; then
        rm -rf "$o.overlay" && cp -a "$o" "$o.overlay" && rm -rf "$o" && mv -T "$o.overlay" "$o" \
          || { echo "overlay: couldn'"'"'t make $o renamable inside the overlay" >&2; exit 2; }
      fi
      done
      exec "$@"' sh "$_OVERLAY_K/bin/hyprswap" "$@" 2>&1 1>&3 3>&- \
      | grep -vE "^hyprswap: (moved|finished moving) kigae's" >&2; rc=${PIPESTATUS[0]}; } 3>&1
  return "$rc"
}
