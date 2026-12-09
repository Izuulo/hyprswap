#!/bin/sh
# dots preflight for the caelestia profile: Caelestia's shell must load with the installed Quickshell.
# (noctalia-qs, which provides "quickshell-git", can't: "Unrecognized pragma DefaultEnv".) Loaded offscreen
# with its own runtime dir and no session bus or display, so it can't touch the running desktop. Offscreen has no
# layer shell, so a good load ends in "No PanelWindow backend loaded": that one (and its "Failed to load") is fine.
rt=$(mktemp -d) || exit 1
chmod 700 "$rt"
out=$(env -u WAYLAND_DISPLAY -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE XDG_RUNTIME_DIR="$rt" \
      DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent QT_QPA_PLATFORM=offscreen \
      timeout 5 qs -c caelestia -n 2>&1)
rm -rf "$rt"
bad=$(printf '%s\n' "$out" | grep 'ERROR' | grep -v -e 'Failed to load configuration' -e 'No PanelWindow backend loaded')
if [ -n "$bad" ]; then
    printf '%s\n' "$bad" | head -3
    echo "Caelestia's shell doesn't load with this Quickshell ($(pacman -Qqo /usr/bin/qs 2>/dev/null || echo unknown build))."
    echo "It needs upstream quickshell-git; see config/dots/README.md."
    exit 1
fi
