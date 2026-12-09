#!/usr/bin/env bash
# Everything about `dots switch` that can be tested without logging out, in one go. Nothing here touches the
# running desktop or the real login: throwaway $HOMEs, greetd's command rule with fake Hyprlands, the profiles'
# Hyprland configs through `Hyprland --verify-config`, and each profile's check= lines (headless).
# Run it before a real switch; it exits non-zero if any profile would be refused or any test fails.
#   tests/dots-safe.sh            headless only
#   tests/dots-safe.sh --nested   also start each profile in a nested Hyprland (a window on workspace 5, no focus:
#                                 tests/dots-nested.sh) and do a --now round trip inside it (bug 5's relink race)
Y=$(cd "$(dirname "$0")/.." && pwd)
rc=0
step() { printf '\n== %s\n' "$1"; }

step "greeter command under greetd's rules (tests/greeter.test.sh)"
"$Y/tests/greeter.test.sh" || rc=1
step "dots and the session loop (tests/dots.test.sh)"
"$Y/tests/dots.test.sh" || rc=1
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
    export XDG_STATE_HOME=\$NESTED_HOME/.local/state DOTS_HOME=$HOME/.local/share/dots DOTS_NO_CHECKS=1 DOTS_NO_STOP=1 DOTS_NO_NOTIFY=1 DOTS_NO_SPLASH=1
    $Y/bin/dots switch caelestia --now && sleep 1.5 && $Y/bin/dots switch yomichi --now && sleep 1.5
    [ \"\$(readlink .config/hypr)\" = $Y/config/hypr ] || { echo 'FAIL  ~/.config/hypr not back on yomichi'; exit 1; }
    ls .config/caelestia/hypr-*.lua 2>/dev/null && { echo 'FAIL  stray files left in .config/caelestia'; exit 1; }
    echo 'links back, no stray files'" 2>&1) || rc=1
  grep -vE '^ +(run|skip|nested:) ' <<<"$out"
  grep -qE '^ *FAIL ' <<<"$out" && rc=1
fi
echo
[ $rc -eq 0 ] && echo "all safe checks passed" || echo "some checks failed: don't switch for real yet"
exit $rc
