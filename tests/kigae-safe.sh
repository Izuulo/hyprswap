#!/usr/bin/env bash
# Everything about `dots switch` that can be tested without logging out, in one go. Nothing here touches the
# running desktop or the real login: throwaway $HOMEs inside a bubblewrap sandbox (tests/lib/sandbox.sh), greetd's
# command rule with fake Hyprlands, the profiles' Hyprland configs through `Hyprland --verify-config`, and each
# profile's check= lines (headless). A fingerprint of the live setup is taken before and compared after.
# Run it before a real switch; it exits non-zero if any profile would be refused or any test fails.
#   tests/kigae-safe.sh            headless only
#   tests/kigae-safe.sh --nested   also start each profile in a nested Hyprland (a window on workspace 5, no focus:
#                                 tests/kigae-nested.sh) and do a --now round trip inside it (bug 5's relink race)
Y=$(cd "$(dirname "$0")/.." && pwd)
rc=0
step() { printf '\n== %s\n' "$1"; }
# The live setup's fingerprint: every path a profile can take over (type, mode, link target, contents), the top of
# ~/.config, dots' state and the repo's tracked files. It must be the same after all of this as before.
live_fp() {
  local f d S=${XDG_STATE_HOME:-$HOME/.local/state}/kigae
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

# The login screen is whichever repo ~/.config/quickshell/greeter links into (tsukiyo now); its repo has the test.
G=$(readlink -f "$HOME/.config/quickshell/greeter"); GR=$(cd "$G/../.." && pwd)
step "greeter command under greetd's rules (${GR##*/}/tests/greeter.test.sh)"
"$GR/tests/greeter.test.sh" || rc=1
step "kigae and the session loop (tests/kigae.test.sh, sandboxed)"
"$Y/tests/kigae.test.sh" || rc=1
step "switch safety: backups, rollback, bad paths, permissions, every interruption (tests/kigae-safety.test.sh, sandboxed)"
"$Y/tests/kigae-safety.test.sh" || rc=1
step "installed login command matches the repo and runs the session loop"
if diff -q "$G/user-session.sh" /var/lib/qs-greeter/user-session.sh >/dev/null \
   && grep -qE 'kigae-session|yomichi-session' /var/lib/qs-greeter/user-session.sh; then
  echo "in sync"
else
  echo "OUT OF SYNC or no session loop: run $G/sync.sh"; rc=1
fi
step "saved logins served by KWallet (kigae secrets)"
"$Y/bin/kigae" secrets || rc=1
for f in "$Y"/config/dots/profiles/*; do
  case $f in *.install) continue ;; esac
  p=${f##*/}; [ "$p" = "$("$Y/bin/kigae" status --base)" ] && continue
  step "kigae check $p (Hyprland config + check= lines, headless)"
  "$Y/bin/kigae" check "$p" || rc=1
done
if [ "${1:-}" = --nested ]; then
  for f in "$Y"/config/dots/profiles/*; do
    case $f in *.install) continue ;; esac
    step "nested Hyprland: ${f##*/} (tests/kigae-nested.sh)"
    out=$("$Y/tests/kigae-nested.sh" "${f##*/}" 2>&1) || rc=1
    grep -vE '^ +(run|skip|nested:) ' <<<"$out"
  done
  # Switching both ways inside a running Hyprland must keep the monitors and leave no stray files: the old
  # non-atomic, hypr-last deactivate let an auto-reload run a config without its hooks (bug 5).
  base=$("$Y/bin/kigae" status --base)
  for f in "$Y"/config/dots/profiles/*; do
    case $f in *.install) continue ;; esac
    p=${f##*/}; [ "$p" = "$base" ] && continue
    step "nested Hyprland: kigae --now round trip $base -> $p -> $base keeps the monitors"
    out=$("$Y/tests/kigae-nested.sh" "$base" --exec "
      export XDG_STATE_HOME=\$NESTED_HOME/.local/state KIGAE_NO_CHECKS=1 KIGAE_NO_STOP=1 KIGAE_NO_NOTIFY=1 KIGAE_NO_SPLASH=1 KIGAE_YES=1
      h0=\$(readlink .config/hypr)
      $Y/bin/kigae switch $p --now && sleep 1.5
      [ \"\$($Y/bin/kigae status --name)\" = $p ] || { echo 'FAIL  not on $p after the switch'; exit 1; }
      $Y/bin/kigae switch $base --now && sleep 1.5
      [ \"\$(readlink .config/hypr)\" = \"\$h0\" ] || { echo 'FAIL  ~/.config/hypr not back on $base'; exit 1; }
      [ -z \"\$(find .config .local -name '*.kigae-tmp.*' -o -name '*.dots-new' 2>/dev/null)\" ] || { echo 'FAIL  stray temp links'; exit 1; }
      echo 'links back, no stray files'" 2>&1) || rc=1
    grep -vE '^ +(run|skip|nested:) ' <<<"$out"
    grep -qE '^ *FAIL ' <<<"$out" && rc=1
  done
fi
step "the live setup is exactly as before these tests"
if [ "$(live_fp | sha256sum)" = "$fp0" ]; then echo "unchanged"; else echo "CHANGED: something touched the live setup"; rc=1; fi
echo
[ $rc -eq 0 ] && echo "all safe checks passed" || echo "some checks failed: don't switch for real yet"
exit $rc
