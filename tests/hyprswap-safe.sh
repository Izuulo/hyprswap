#!/usr/bin/env bash
# Everything about `hyprswap switch` that can be tested without logging out, in one go. Every step runs sandboxed: the
# suites (tests/*.test.sh) in throwaway homes inside bubblewrap (tests/lib/sandbox.sh), and everything that has to
# read the real files (hyprswap secrets, each profile's `hyprswap check`, the nested tier) inside tests/lib/overlay.sh,
# where the real home sits behind an overlay whose writes vanish. hyprswap itself only ever runs in that overlay here:
# any hyprswap run creates its state folder and moves kigae's old state on its first run. Extra checks for this machine
# (a login screen's own test, say) come from safe_check=<command> lines in ~/.config/hyprswap/config; each runs as a
# step, in the overlay too. A fingerprint of the live setup is taken before and compared after.
# Run it before a real switch; it exits non-zero if any profile would be refused or any test fails.
#   tests/hyprswap-safe.sh            headless only
#   tests/hyprswap-safe.sh --nested   also start each profile in a nested Hyprland (a window on workspace 5, no focus:
#                                 tests/hyprswap-nested.sh) and do a --now round trip inside it (bug 5's relink race)
# The fingerprint covers this checkout and every profile root, so editing them (or another session committing in
# them) while this runs gives a false "CHANGED"; run it again on a quiet tree.
set -uo pipefail
K=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
. "$K/tests/lib/overlay.sh"
rc=0
step() { printf '\n== %s\n' "$1"; }
cfg=${XDG_CONFIG_HOME:-$HOME/.config}/hyprswap/config
[ -e "$cfg" ] || cfg=${XDG_CONFIG_HOME:-$HOME/.config}/kigae/config   # not moved from kigae (the old name) yet
names=$(overlay_hyprswap list --names) || { echo "hyprswap list failed (in the overlay)" >&2; exit 1; }
base=$(head -1 <<<"$names")

# The live setup's fingerprint: every path a profile can take over (type, mode, link target, contents, and the same
# for what a linked path resolves to), each profile root (its diff against HEAD, its untracked files' contents, and
# the ignored files under the folders the profile links, which is what a running shell writes), the top of
# ~/.config, hyprswap's config and state, kigae's old state and config (which any hyprswap run outside the overlay would move
# or copy), and this checkout. It only reads (git with GIT_OPTIONAL_LOCKS=0: no index refresh), and hyprswap runs in
# the overlay. It must be the same after all of this as before.
fp_tree() {  # fp_tree <path>: the path itself, followed if it is a link (find -H), three levels down, with contents
  find -H "$1" -maxdepth 3 -printf '%p %y %m %l\n' 2>/dev/null | sort
  find -H "$1" -maxdepth 3 -type f -exec sha256sum {} + 2>/dev/null | sort
}
live_fp() {
  local p f r d t S=${XDG_STATE_HOME:-$HOME/.local/state}/hyprswap
  local OS=${XDG_STATE_HOME:-$HOME/.local/state}/kigae C=${XDG_CONFIG_HOME:-$HOME/.config}
  local -x GIT_OPTIONAL_LOCKS=0
  for p in $names; do
    IFS=$'\t' read -r f r < <(overlay_hyprswap which "$p")
    [ -n "$f" ] || { echo "$p: no profile file"; continue; }
    [ "$f" = /dev/null ] && continue
    echo "== $p ($r)"
    while read -r d _; do
      case $d in ''|\#*|*=*) continue ;; esac
      [ -e "$HOME/$d" ] || [ -L "$HOME/$d" ] || { echo "$d absent"; continue; }
      find "$HOME/$d" -maxdepth 0 -printf '%p %y %m %l\n'
      fp_tree "$HOME/$d"
      t=$(readlink -f -- "$HOME/$d") || continue
      if [ -d "$r" ] && { [ "$t" = "$r" ] || [[ $t == "$r"/* ]]; }; then   # ignored files under the linked source
        git -C "$r" ls-files -z -o -i --exclude-standard -- "$t" 2>/dev/null | (cd "$r" && xargs -0r sha256sum) | sort
      fi
    done < "$f"
    git -C "$r" diff HEAD --binary 2>/dev/null | sha256sum
    git -C "$r" status --porcelain 2>/dev/null
    git -C "$r" ls-files -z -o --exclude-standard 2>/dev/null | (cd "$r" && xargs -0r sha256sum) | sort
  done
  find "$HOME/.config" -maxdepth 1 -printf '%P %y %l\n' | sort
  for d in "$S" "$OS" "$C/hyprswap" "$C/kigae"; do
    echo "== $d"
    find "$d/" -path "$d/session.log" -prune -o -printf '%P %y %m %s %l\n' 2>/dev/null | sort
  done
  git -C "$K" diff HEAD --binary 2>/dev/null | sha256sum
  git -C "$K" status --porcelain 2>/dev/null
}
fpd=$(mktemp -d); trap 'rm -rf "$fpd"' EXIT   # the fingerprints, kept to show what changed
live_fp > "$fpd/before"

for t in "$K"/tests/*.test.sh; do
  step "${t##*/} (sandboxed)"
  "$t" || rc=1
done

# Saved logins: hyprswap runs in the overlay, where the session bus is hidden, so the owner is asked here (a read-only
# query with a timeout) and handed in; gnome-keyring next to KWallet is looked for here too (the overlay has its own
# PID namespace, so hyprswap can't see it).
step "saved logins (hyprswap secrets)"
owner=$(timeout 3 busctl --user status org.freedesktop.secrets 2>/dev/null | sed -n 's/^Comm=//p')
HYPRSWAP_SECRETS_OWNER=$owner overlay_hyprswap secrets || rc=1
want=$(sed -n 's/^secrets=//p' "$cfg" 2>/dev/null | tail -1)
if [ "$want" = ksecretd ] && pgrep -u "$(id -u)" -x gnome-keyring-d >/dev/null; then
  echo "gnome-keyring is running next to KWallet (fix: hyprswap secrets --fix)"; rc=1
fi

for p in $names; do
  [ "$p" = "$base" ] && continue
  step "hyprswap check $p (Hyprland config + check= lines, headless, in the overlay)"
  HYPRSWAP_SECRETS_OWNER=$owner overlay_hyprswap check "$p" || rc=1   # the overlay has no session bus: the owner found above
done

while IFS= read -r c; do
  [ -n "$c" ] || continue
  step "safe_check: $c (in the overlay)"
  in_overlay sh -c "$c" || rc=1
done < <(sed -n 's/^safe_check=//p' "$cfg" 2>/dev/null)

if [ "${1:-}" = --nested ]; then
  for p in $names; do
    step "nested Hyprland: $p (tests/hyprswap-nested.sh)"
    out=$("$K/tests/hyprswap-nested.sh" "$p" 2>&1) || rc=1
    grep -vE '^ +(run|skip|nested:) ' <<<"$out"
  done
  # Switching both ways inside a running Hyprland must keep the monitors and leave no stray files: the old
  # non-atomic, hypr-last deactivate let an auto-reload run a config without its hooks (bug 5). The overlay sets
  # HYPRSWAP_NO_EXIT, so hyprswap skips its own reload; the script reloads the nested instance itself, as --now would.
  for p in $names; do
    [ "$p" = "$base" ] && continue
    step "nested Hyprland: hyprswap --now round trip $base -> $p -> $base keeps the monitors"
    out=$("$K/tests/hyprswap-nested.sh" "$base" --exec "
      export XDG_STATE_HOME=\$NESTED_HOME/.local/state HYPRSWAP_NO_CHECKS=1 HYPRSWAP_NO_STOP=1 HYPRSWAP_NO_NOTIFY=1 HYPRSWAP_NO_SPLASH=1 HYPRSWAP_YES=1
      h0=\$(readlink .config/hypr)
      $K/bin/hyprswap switch $p --now && hyprctl reload >/dev/null && sleep 1.5
      [ \"\$($K/bin/hyprswap status --name)\" = $p ] || { echo 'FAIL  not on $p after the switch'; exit 1; }
      $K/bin/hyprswap switch $base --now && hyprctl reload >/dev/null && sleep 1.5
      [ \"\$(readlink .config/hypr)\" = \"\$h0\" ] || { echo 'FAIL  ~/.config/hypr not back on $base'; exit 1; }
      [ -z \"\$(find .config .local -name '*.hyprswap-tmp.*' -o -name '*.dots-new' 2>/dev/null)\" ] || { echo 'FAIL  stray temp links'; exit 1; }
      echo 'links back, no stray files'" 2>&1) || rc=1
    grep -vE '^ +(run|skip|nested:) ' <<<"$out"
    grep -qE '^ *FAIL ' <<<"$out" && rc=1
  done
fi
step "the live setup is exactly as before these tests"
live_fp > "$fpd/after"
if cmp -s "$fpd/before" "$fpd/after"; then echo "unchanged"; else
  echo "CHANGED: something touched the live setup:"; diff "$fpd/before" "$fpd/after" | head -40; rc=1
fi
echo
[ $rc -eq 0 ] && echo "all safe checks passed" || echo "some checks failed: don't switch for real yet"
exit $rc
