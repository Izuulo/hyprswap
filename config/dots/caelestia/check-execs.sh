#!/bin/sh
# dots preflight for the caelestia profile: what its Hyprland would start (check-execs.lua), plus a grep of
# its config tree for secret-service or polkit starters that don't go through hl.exec_cmd (exec-once lines,
# scripts, units), which our skip-list in hypr-user.lua can't catch. Never touches the running session.
D=${DOTS_HOME:-$HOME/.local/share/dots}/caelestia
Y=${YOMICHI:-$HOME/yomichi}
sb=$(mktemp -d) || exit 1
trap 'rm -rf "$sb"' EXIT
mkdir -p "$sb/.config/caelestia"
ln -s "$D/hypr" "$sb/.config/hypr"
ln -s "$Y/config/dots/caelestia/hypr-user.lua" "$Y/config/dots/caelestia/hypr-vars.lua" "$sb/.config/caelestia/"
lua=$(command -v lua5.4 || command -v lua) || { echo "no lua interpreter"; exit 1; }
HOME=$sb "$lua" "$Y/config/dots/caelestia/check-execs.lua" || exit 1
# Anything else that could start one. The two hl.exec_cmd lines in execs.lua are known and skipped by hypr-user.lua.
other=$(grep -rnE 'gnome-keyring|polkit-gnome|keepassxc.*secret|kwalletd|ksecretd' "$D/hypr" "$D/uwsm" 2>/dev/null \
        | grep -vE 'execs\.lua:[0-9]+: *hl\.exec_cmd\("(gnome-keyring-daemon|/usr/lib/polkit-gnome/)')
if [ -n "$other" ]; then
    printf '%s\n' "$other"
    echo "Caelestia's config starts a keyring or polkit agent some other way; hypr-user.lua's skip-list doesn't cover it."
    exit 1
fi
