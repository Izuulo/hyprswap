#!/usr/bin/env bash
# Everything about `dots switch` that can be tested without logging out, in one go. Nothing here touches the
# running desktop or the real login: throwaway $HOMEs, greetd's command rule with fake Hyprlands, the profiles'
# Hyprland configs through `Hyprland --verify-config`, and each profile's check= lines (headless).
# Run it before a real switch; it exits non-zero if any profile would be refused or any test fails.
#   tests/dots-safe.sh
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
echo
[ $rc -eq 0 ] && echo "all safe checks passed" || echo "some checks failed: don't switch for real yet"
exit $rc
