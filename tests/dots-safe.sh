#!/usr/bin/env bash
# Everything about `dots switch` that can be tested without logging out, in one go. Nothing here touches the
# running desktop or the real login: throwaway $HOMEs inside a bubblewrap sandbox (tests/lib/sandbox.sh), greetd's
# command rule with fake Hyprlands, the profiles' Hyprland configs through `Hyprland --verify-config`, and each
# profile's check= lines (headless). A fingerprint of the live setup is taken before and compared after.
# Run it before a real switch; it exits non-zero if any profile would be refused or any test fails.
#   tests/dots-safe.sh            headless only
#   tests/dots-safe.sh --nested   also start each profile in a nested Hyprland (a window on workspace 5, no focus:
#                                 tests/dots-nested.sh) and do a --now round trip inside it (bug 5's relink race)
Y=$(cd "$(dirname "$0")/.." && pwd)
rc=0
step() { printf '\n== %s\n' "$1"; }
# The live setup's fingerprint: every path a profile can take over (type, mode, link target, contents), the top of
# ~/.config, dots' state and the repo's tracked files. It must be the same after all of this as before.
live_fp() {
  local f d S=${XDG_STATE_HOME:-$HOME/.local/state}/yomichi/dots
  for f in "$Y"/config/dots/profiles/*; do
    case $f in *.install) continue ;; esac
    while read -r d _; do
      case $d in ''|\#*|*=*) continue ;; esac
      [ -e "$HOME/$d" ] || [ -L "$HOME/$d" ] || { echo "$d absent"; continue; }
      find "$HOME/$d" -maxdepth 3 -printf '%p %y %m %l\n' 2>/dev/null | sort
      find "$HOME/$d" -maxdepth 3 -type f -exec sha256sum {} + 2>/dev/null | sort
    done < "$f"
  done
  find "$HOME/.config" -maxdepth 1 -printf '%P %y %l\n' | sort
  find "$S" -path "$S/session.log" -prune -o -printf '%P %y %m %s\n' 2>/dev/null | sort
  git -C "$Y" diff HEAD --stat 2>/dev/null; git -C "$Y" status --porcelain 2>/dev/null
}
fp0=$(live_fp | sha256sum)

step "greeter command under greetd's rules (tests/greeter.test.sh)"
"$Y/tests/greeter.test.sh" || rc=1
step "dots and the session loop (tests/dots.test.sh, sandboxed)"
"$Y/tests/dots.test.sh" || rc=1
step "switch safety: backups, rollback, bad paths, permissions, every interruption (tests/dots-safety.test.sh, sandboxed)"
"$Y/tests/dots-safety.test.sh" || rc=1
step "installed login screen matches the repo"
if diff -q <(sed "s/@GREETER_USER@/$(id -un)/" "$Y/shell/greeter/shell.qml") /var/lib/qs-greeter/shell.qml >/dev/null \
   && diff -q "$Y/shell/greeter/user-session.sh" /var/lib/qs-greeter/user-session.sh >/dev/null; then
  echo "in sync"
else
  echo "OUT OF SYNC: run shell/greeter/sync.sh"; rc=1
fi
step "saved logins served by KWallet (dots secrets)"
"$Y/bin/dots" secrets || rc=1
for f in "$Y"/config/dots/profiles/*; do
  case $f in *.install) continue ;; esac
  p=${f##*/}; [ "$p" = yomichi ] && continue
  step "dots check $p (Hyprland config + check= lines, headless)"
  "$Y/bin/dots" check "$p" || rc=1
done
if [ "${1:-}" = --nested ]; then
  for f in "$Y"/config/dots/profiles/*; do
    case $f in *.install) continue ;; esac
    step "nested Hyprland: ${f##*/} (tests/dots-nested.sh)"
    out=$("$Y/tests/dots-nested.sh" "${f##*/}" 2>&1) || rc=1
    grep -vE '^ +(run|skip|nested:) ' <<<"$out"
  done
  # Switching both ways inside a running Hyprland must keep the monitors and leave no stray files: the old
  # non-atomic, hypr-last deactivate let an auto-reload run Caelestia's config without hypr-user.lua (bug 5).
  step "nested Hyprland: dots --now round trip keeps the monitors"
  out=$("$Y/tests/dots-nested.sh" yomichi --exec "
    export XDG_STATE_HOME=\$NESTED_HOME/.local/state DOTS_HOME=$HOME/.local/share/dots DOTS_NO_CHECKS=1 DOTS_NO_STOP=1 DOTS_NO_NOTIFY=1 DOTS_NO_SPLASH=1 DOTS_YES=1
    $Y/bin/dots switch caelestia --now && sleep 1.5 && $Y/bin/dots switch yomichi --now && sleep 1.5
    [ \"\$(readlink .config/hypr)\" = $Y/config/hypr ] || { echo 'FAIL  ~/.config/hypr not back on yomichi'; exit 1; }
    ls .config/caelestia/hypr-*.lua 2>/dev/null && { echo 'FAIL  stray files left in .config/caelestia'; exit 1; }
    echo 'links back, no stray files'" 2>&1) || rc=1
  grep -vE '^ +(run|skip|nested:) ' <<<"$out"
  grep -qE '^ *FAIL ' <<<"$out" && rc=1
fi
step "the live setup is exactly as before these tests"
if [ "$(live_fp | sha256sum)" = "$fp0" ]; then echo "unchanged"; else echo "CHANGED: something touched the live setup"; rc=1; fi
echo
[ $rc -eq 0 ] && echo "all safe checks passed" || echo "some checks failed: don't switch for real yet"
exit $rc
