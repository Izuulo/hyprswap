#!/usr/bin/env bash
# Safety tests for bin/dots: what a switch does to the files under $HOME, checked by comparing full snapshots
# (every path's type, mode, symlink target and content hash), never by exit codes alone.
# Runs inside tests/lib/sandbox.sh: real home hidden and read-only, no desktop reachable, own PID namespace.
#   tests/dots-safety.test.sh            everything
#   tests/dots-safety.test.sh -v         also print each passing check
set -uo pipefail
. "$(dirname "$0")/lib/sandbox.sh"
Y=$SANDBOX_REPO
T=$(mktemp -d /tmp/dots-safety.XXXXXX)
VERBOSE=""; [ "${1:-}" = -v ] && VERBOSE=1
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); [ -z "$VERBOSE" ] || echo "ok: $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $*"; }
check() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }
section() { [ -z "$VERBOSE" ] || printf '\n== %s\n' "$1"; }

export HOME=$T/home DOTS_PROFILES=$T/profiles DOTS_HOME=$T/src
export DOTS_NO_SPLASH=1 DOTS_NO_EXIT=1 DOTS_NO_NOTIFY=1 DOTS_NO_CHECKS=1 DOTS_SECRETS_OWNER=ksecretd
S=$HOME/.local/state/yomichi/dots
dots() { "$Y/bin/dots" "$@"; }

# snap <dir>: one line per path: path, type, mode, link target, content hash. dots' own state is left out.
snap() {
  [ -d "$1" ] || { echo "(missing $1)"; return; }
  (cd "$1" && find . -path ./.local/state -prune -o -printf '%p\t%y\t%m\t%l\n' | LC_ALL=C sort |
    while IFS=$'\t' read -r p y m l; do
      h=-; [ "$y" = f ] && h=$(sha256sum < "$p" | cut -c1-16)
      printf '%s\t%s\t%s\t%s\t%s\n' "$p" "$y" "$m" "$l" "$h"
    done)
}

# The fake home looks like the real one: links into a repo (install.sh), real folders with their own modes,
# a relative link inside a real folder, a dangling link, a real file where a profile wants a link, and paths
# that no profile names. $T/repo and $T/src stand for ~/yomichi and ~/.local/share/dots.
fresh() {
  chmod -R u+w "$T" 2>/dev/null; rm -rf "$T/home" "$T/src" "$T/repo" "$T/profiles" "$T/bin" "$T/runs" "$T/hypr-seen"
  mkdir -p "$T/repo/config/hypr" "$T/repo/config/linked" "$T/profiles"
  echo 'yomichi hypr' > "$T/repo/config/hypr/hyprland.lua"
  echo 'repo file' > "$T/repo/config/linked/inside"
  local a=$T/src/alpha b=$T/src/beta
  mkdir -p "$a/hypr" "$a/fish" "$a/foot" "$a/btop" "$b/hypr" "$b/kitty"
  echo 'alpha hypr' > "$a/hypr/hyprland.lua"; echo 'alpha fish' > "$a/fish/config.fish"
  echo 'alpha foot' > "$a/foot/foot.ini";     echo 'alpha btop' > "$a/btop/btop.conf"
  echo 'alpha star' > "$a/starship.toml";     echo 'alpha user' > "$a/user.lua"; echo 'alpha x' > "$a/x"
  echo 'beta hypr' > "$b/hypr/hyprland.lua";  echo 'beta kitty' > "$b/kitty/kitty.conf"; echo 'beta star' > "$b/starship.toml"

  local c=$HOME/.config
  mkdir -p "$c/fish/conf.d" "$c/fish-functions" "$c/caelestia" "$c/other" "$HOME/.local/state"
  ln -s "$T/repo/config/hypr" "$c/hypr"
  echo 'my fish' > "$c/fish/config.fish"; chmod 600 "$c/fish/config.fish"
  echo 'abbr' > "$c/fish/conf.d/a.fish"; chmod 700 "$c/fish/conf.d"
  echo 'fn' > "$c/fish-functions/f.fish"; ln -s ../fish-functions "$c/fish/functions"
  echo 'my star' > "$c/starship.toml"; chmod 640 "$c/starship.toml"
  ln -s ../nowhere "$c/btop"                                   # dangling, relative
  : > "$c/caelestia/hypr-user.lua"                             # a real empty file, as on the live machine
  echo keep > "$c/other/keep"
  ln -s "$T/repo/config/linked" "$c/repo-linked"               # a folder that is a link into the repo

  cat > "$T/profiles/yomichi" <<'EOF'
name=yomichi
ready=^menubar$
EOF
  cat > "$T/profiles/alpha" <<'EOF'
# like caelestia: links over links, real folders, a real file, a dangling link, an absent path, new parents
name=Alpha
stop=dots-safety-alpha-app
.config/fish                    $DOTS_HOME/alpha/fish
.config/foot                    $DOTS_HOME/alpha/foot
.config/btop                    $DOTS_HOME/alpha/btop
.config/starship.toml           $DOTS_HOME/alpha/starship.toml
.config/caelestia/hypr-user.lua $DOTS_HOME/alpha/user.lua
.config/newparent/deep/x        $DOTS_HOME/alpha/x
.config/hypr                    $DOTS_HOME/alpha/hypr
EOF
  cat > "$T/profiles/beta" <<'EOF'
name=Beta
.config/hypr           $DOTS_HOME/beta/hypr
.config/kitty          $DOTS_HOME/beta/kitty
.config/starship.toml  $DOTS_HOME/beta/starship.toml
EOF
  ORIG=$(snap "$HOME"); REPO0=$(snap "$T/repo"); SRC0=$(snap "$T/src")
  ORIG_FISH=$(snap "$HOME/.config/fish")
}
# same_home: $HOME is exactly as fresh() made it (prints the difference when it isn't)
same_home() { local now; now=$(snap "$HOME"); [ "$now" = "$ORIG" ] && return 0; diff <(echo "$ORIG") <(echo "$now") | head -8 >&2; return 1; }
same_as() { local now; now=$(snap "$HOME"); [ "$now" = "$1" ] && return 0; diff <(echo "$1") <(echo "$now") | head -8 >&2; return 1; }
outside_untouched() { [ "$(snap "$T/repo")" = "$REPO0" ] && [ "$(snap "$T/src")" = "$SRC0" ]; }
no_leftovers() { [ -z "$(find "$HOME" \( -name '*.dots-tmp.*' -o -name '*.dots-new' \) -print -quit)" ]; }
stash_empty() { [ -z "$(find "$S/stash" -mindepth 1 -print -quit 2>/dev/null)" ]; }
state_clean() { [ ! -e "$S/txn" ] && ! compgen -G "$S/applied-*.tsv" >/dev/null && [ ! -e "$S/pending" ]; }
links_to() { [ -L "$HOME/$1" ] && [ "$(readlink "$HOME/$1")" = "$2" ]; }
is_alpha() {
  local e; for e in fish foot btop hypr; do links_to ".config/$e" "$T/src/alpha/$e" || return 1; done
  links_to .config/starship.toml "$T/src/alpha/starship.toml" && links_to .config/caelestia/hypr-user.lua "$T/src/alpha/user.lua" \
    && links_to .config/newparent/deep/x "$T/src/alpha/x" && [ "$(dots status --name)" = alpha ]
}
is_beta() {
  links_to .config/hypr "$T/src/beta/hypr" && links_to .config/kitty "$T/src/beta/kitty" \
    && links_to .config/starship.toml "$T/src/beta/starship.toml" && [ "$(dots status --name)" = beta ]
}
back_to_base() { same_home && stash_empty && state_clean && no_leftovers && outside_untouched && [ "$(dots status --name)" = yomichi ]; }
stashdir() { find "$S/stash" -mindepth 1 -maxdepth 1 -type d | head -1; }

# ---------------------------------------------------------------------------------------------------------------
section "1. a normal switch"
fresh
dots switch alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ]' "switch to alpha exits 0"
check 'is_alpha' "every alpha path links to alpha's source"
check '[ "$(cat "$HOME/.config/other/keep")" = keep ] && links_to .config/repo-linked "$T/repo/config/linked"' "paths alpha doesn't name are untouched"
check '[ -d "$HOME/.config/newparent/deep" ] && [ ! -L "$HOME/.config/newparent/deep" ]' "missing parent folders are created"
check 'no_leftovers' "no temporary links left behind"
check 'outside_untouched' "the repo and the profile sources were not written"
check '[ ! -e "$S/txn" ]' "no unfinished-switch marker after a good switch"

section "4. backups hold the original data"
st=$(stashdir)
check '[ -n "$st" ] && [ "$(snap "$st/.config/fish")" = "$ORIG_FISH" ]' "the real fish folder is in the stash, identical (contents, modes, inner link)"
check '[ "$(cat "$st/.config/starship.toml")" = "my star" ] && [ "$(stat -c %a "$st/.config/starship.toml")" = 640 ]' "the real starship.toml is stashed with its mode"
check '[ -f "$st/.config/caelestia/hypr-user.lua" ] && [ ! -s "$st/.config/caelestia/hypr-user.lua" ]' "the real empty hypr-user.lua is stashed"
check '[ "$(dots status 2>&1 | grep -c "\->")" -ge 7 ]' "dots status lists what alpha linked"

section "5. rollback restores the previous state exactly"
dots switch yomichi --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ]' "switch back exits 0"
check 'back_to_base' "home is byte-for-byte as before (modes, links, dangling link, real file), stash empty, state clean"
check '[ "$(stat -c %a "$HOME/.config/fish/config.fish")" = 600 ] && [ "$(stat -c %a "$HOME/.config/fish/conf.d")" = 700 ]' "file and folder modes restored"
check '[ "$(readlink "$HOME/.config/btop")" = ../nowhere ] && [ "$(readlink "$HOME/.config/fish/functions")" = ../fish-functions ]' "relative and dangling links restored as written"
check '[ ! -e "$HOME/.config/newparent" ]' "folders the switch created are removed again"

# the session loop's fallback (after a crash right after a switch) also restores exactly
fresh
dots switch alpha --now >/dev/null 2>&1
dots fallback >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && back_to_base' "dots fallback restores exactly"

# ---------------------------------------------------------------------------------------------------------------
section "2. switching between several profiles"
fresh
dots switch alpha --now >/dev/null 2>&1
dots switch beta --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && is_beta' "alpha -> beta: beta's links are in place"
check '[ -d "$HOME/.config/fish" ] && [ ! -L "$HOME/.config/fish" ] && [ "$(snap "$HOME/.config/fish")" = "$ORIG_FISH" ]' "alpha -> beta: alpha's real fish folder is back"
check '[ ! -e "$HOME/.config/foot" ] && [ ! -L "$HOME/.config/foot" ]' "alpha -> beta: alpha-only absent paths are gone"
check '[ "$(cat "$(stashdir)/.config/starship.toml")" = "my star" ]' "beta stashed the real starship.toml, not alpha's link"
dots switch alpha --now >/dev/null 2>&1
check 'is_alpha' "beta -> alpha"
dots switch yomichi --now >/dev/null 2>&1
check 'back_to_base' "alpha -> beta -> alpha -> yomichi ends exactly where it started"

# ---------------------------------------------------------------------------------------------------------------
section "9. repeated switches change nothing"
fresh
for i in $(seq 1 12); do
  case $((i % 3)) in 0) to=beta ;; *) to=alpha ;; esac
  dots switch $to --now >/dev/null 2>&1 || { bad "cycle $i: switch to $to failed"; break; }
  dots switch yomichi --now >/dev/null 2>&1 || { bad "cycle $i: back failed"; break; }
  same_home 2>/dev/null || { bad "cycle $i: home differs after the round trip"; break; }
done
check 'back_to_base' "12 round trips: home identical, stash empty, state clean"
check '[ "$(ls "$S" | grep -v -e "^lock$" -e "^history.log$" -e "^stash$" -e "^just-switched$" -e "^switched-at$")" = "" ]' "the state folder holds nothing else after many switches"
dots switch alpha --now >/dev/null 2>&1; a=$(snap "$HOME")
dots switch alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && same_as "$a"' "switching to the profile you are on changes nothing"
dots switch yomichi --now >/dev/null 2>&1

# ---------------------------------------------------------------------------------------------------------------
section "6. invalid profiles and paths are refused, and nothing changes"
fresh
refused() {  # refused <description> <profile lines...>: a profile with these lines must be refused untouched
  local d=$1; shift
  printf '%s\n' "$@" > "$T/profiles/bad"
  dots switch bad --now >/dev/null 2>&1; local rc=$?
  check '[ $rc -ne 0 ] && same_home 2>/dev/null && state_clean && outside_untouched' "refused: $d"
  dots check bad >/dev/null 2>&1 && bad "dots check passes: $d"
  rm -f "$T/profiles/bad"
}
refused "a path outside \$HOME (../)"          '../escape $DOTS_HOME/alpha/x'
refused "a path climbing out (.config/../..)"  '.config/../../escape $DOTS_HOME/alpha/x'
refused "an absolute path"                     '/tmp/escape $DOTS_HOME/alpha/x'
refused "the whole .config folder"             '.config $DOTS_HOME/alpha/fish'
refused "a path with a . part"                 '.config/./fish $DOTS_HOME/alpha/fish'
refused "a path outside .config and .local/share" '.bashrc $DOTS_HOME/alpha/x'
refused "dots' own state folder"               '.local/state/yomichi/dots/x $DOTS_HOME/alpha/x'
refused "a path written through a link into the repo" '.config/repo-linked/new $DOTS_HOME/alpha/x'
refused "the same path twice"                  '.config/foot $DOTS_HOME/alpha/foot' '.config/foot $DOTS_HOME/alpha/btop'
refused "one path inside another"              '.config/caelestia $DOTS_HOME/alpha/fish' '.config/caelestia/hypr-user.lua $DOTS_HOME/alpha/user.lua'
refused "a source outside the allowed roots"   '.config/foot /etc'
refused "a relative source"                    '.config/foot alpha/foot'
refused "a missing source"                     '.config/foot $DOTS_HOME/alpha/nope'
refused "a line with no source"                '.config/foot'
refused "a stop= pattern that would match almost anything" 'stop=qs' '.config/foot $DOTS_HOME/alpha/foot'
dots switch ../profiles/alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && same_home' "refused: a profile name with ../"
mkdir -p "$T/sbx"; dots sandbox ../x "$T/sbx" >/dev/null 2>&1
check '[ -z "$(ls -A "$T/sbx")" ]' "dots sandbox refuses a bad profile name"
echo '../../profiles/alpha' > "$S/pending"
dots apply-pending >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && same_home && [ ! -e "$S/pending" ]' "a bad name in the pending file is refused and dropped"
check '! HOME=/ "$Y/bin/dots" switch alpha --now >/dev/null 2>&1' "refused: HOME=/"

# A lost record must not turn alpha's links into "originals" that a later switch back would restore.
fresh
dots switch alpha --now >/dev/null 2>&1
rm -f "$S"/applied-alpha.tsv; a=$(snap "$HOME")
dots switch alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && same_as "$a" && [ ! -e "$S/applied-alpha.tsv" ]' "paths already linked to a profile without a record: refused, nothing recorded"

# ---------------------------------------------------------------------------------------------------------------
section "7. permission errors"
fresh
chmod 555 "$HOME/.config/caelestia"; ORIG=$(snap "$HOME")
dots switch alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && back_to_base' "a read-only folder holding a path: refused before anything moved"
chmod 755 "$HOME/.config/caelestia"
fresh
chmod 500 "$HOME/.config/fish"; ORIG=$(snap "$HOME")
dots switch alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && back_to_base' "a real folder that can't be moved (no write permission on it): refused"
chmod 700 "$HOME/.config/fish"
fresh
dots status >/dev/null; chmod 555 "$S"
dots switch alpha --now >/dev/null 2>&1; rc=$?
chmod 755 "$S"
check '[ $rc -ne 0 ] && same_home && state_clean' "a read-only state folder: refused, nothing changed"

# Going back fails half way (the folder holding most paths turned read-only): every path not yet restored stays
# recorded, and a later run finishes the job exactly.
fresh
dots switch alpha --now >/dev/null 2>&1
chmod 555 "$HOME/.config"
dots switch yomichi --now >/dev/null 2>&1; rc=$?
st=$(dots status 2>&1)
chmod 755 "$HOME/.config"
check '[ $rc -ne 0 ]' "a switch back that can't finish exits non-zero"
check '[ "$(dots status --name)" = alpha ] && [ -s "$S/applied-alpha.tsv" ]' "what couldn't be restored is still recorded"
check 'grep -qi "unfinished\|repair" <<<"$st"' "dots status says the switch is unfinished and how to repair it"
dots repair >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && back_to_base' "dots repair then restores exactly"

# ---------------------------------------------------------------------------------------------------------------
section "8. errors and interruptions at every step"
# DOTS_FAULT=fail@N makes the Nth filesystem step fail; kill@N kills dots with SIGKILL there (power cut, OOM);
# term@N sends SIGTERM (logout, Ctrl+C). Every step of every kind of switch is tried.
faults() {  # faults <kind> <setup cmd> <switch args> <expectation after the run>
  local kind=$1 setup=$2 args=$3 expect=$4 n rc tried=0
  for n in $(seq 1 120); do
    fresh; eval "$setup" >/dev/null 2>&1
    (DOTS_FAULT=$kind@$n "$Y/bin/dots" $args >/dev/null 2>&1; exit $?) 2>/dev/null; rc=$?
    [ "$rc" -eq 0 ] && break                      # past the last step: the run finished
    tried=$n
    if ! eval "$expect"; then bad "$kind@$n during '$args' (after: $setup): $expect"; return; fi
  done
  [ "$tried" -gt 3 ] && ok "$kind at each of the $tried steps of '$args' ($setup)" || bad "$kind: only $tried steps seen in '$args'"
}
faults fail ":"                                 "switch alpha --now"   'back_to_base'
faults fail "dots switch alpha --now"           "switch beta --now"    'back_to_base 2>/dev/null || { dots repair >/dev/null 2>&1 && back_to_base; }'
faults fail "dots switch alpha --now"           "switch yomichi --now" '{ [ "$(dots status --name)" = yomichi ] && back_to_base; } || { dots repair >/dev/null 2>&1 && back_to_base; }'
faults term ":"                                 "switch alpha --now"   'back_to_base'
faults term "dots switch alpha --now"           "switch yomichi --now" 'dots repair >/dev/null 2>&1; back_to_base'
faults kill ":"                                 "switch alpha --now"   'dots repair >/dev/null 2>&1; back_to_base'
faults kill "dots switch alpha --now"           "switch beta --now"    'dots repair >/dev/null 2>&1; back_to_base'
faults kill "dots switch alpha --now"           "switch yomichi --now" 'dots repair >/dev/null 2>&1; back_to_base'
# After a kill, the next switch recovers first on its own (no repair needed) and then works.
faults kill ":"                                 "switch alpha --now"   'dots switch alpha --now >/dev/null 2>&1 && is_alpha && dots switch yomichi --now >/dev/null 2>&1 && back_to_base'
# The session loop recovers before starting Hyprland: a switch killed half way is undone at the next login.
mkdir -p "$T/fakebin"
cat > "$T/fakebin/start-hyprland" <<'EOF'
#!/bin/sh
readlink "$HOME/.config/hypr" >> "$T/hypr-seen"; exit 0
EOF
chmod +x "$T/fakebin/start-hyprland"
fresh; mkdir -p "$S"; echo alpha > "$S/pending"
(DOTS_FAULT=kill@5 "$Y/bin/dots" apply-pending >/dev/null 2>&1; exit $?) 2>/dev/null
T=$T PATH="$T/fakebin:$PATH" DOTS_QUICK=0 "$Y/bin/yomichi-session" >/dev/null 2>&1
check '[ "$(head -1 "$T/hypr-seen" 2>/dev/null)" = "$T/repo/config/hypr" ] && back_to_base' "a switch killed half way is undone before the next Hyprland starts"

# ---------------------------------------------------------------------------------------------------------------
section "concurrency, drift, stop= safety"
fresh
DOTS_FAULT=slow dots switch alpha --now >/dev/null 2>&1 & p1=$!
DOTS_FAULT=slow dots switch alpha --now >/dev/null 2>&1 & p2=$!
wait $p1; r1=$?; wait $p2; r2=$?
check '[ $r1 -eq 0 ] && [ $r2 -eq 0 ] && is_alpha' "two switches at once (double key press): one waits, both end on alpha"
dots switch yomichi --now >/dev/null 2>&1
check 'back_to_base' "and switching back still restores the true originals"

# The user replaced a path while the profile was active: theirs is kept, the original stays in the stash.
fresh
dots switch alpha --now >/dev/null 2>&1
st=$(stashdir)
rm "$HOME/.config/fish"; mkdir "$HOME/.config/fish"; echo theirs > "$HOME/.config/fish/config.fish"
dots switch yomichi --now >/dev/null 2>"$T/err"; rc=$?
check '[ $rc -eq 3 ] && [ "$(cat "$HOME/.config/fish/config.fish")" = theirs ]' "a path changed while active is kept, exit 3"
check '[ "$(snap "$st/.config/fish")" = "$ORIG_FISH" ] && grep -q "$st/.config/fish" "$T/err"' "its original stays in the stash and the message says where"
check 'state_clean && links_to .config/hypr "$T/repo/config/hypr" && [ "$(cat "$HOME/.config/starship.toml")" = "my star" ]' "everything else is restored and the state is clean"

# stop= patterns never end dots itself (a pattern matching its own command line used to kill the switch half way)
fresh
printf '%s\n' 'stop=bin/dots switch' '.config/foot $DOTS_HOME/alpha/foot' > "$T/profiles/selfstop"
dots switch selfstop --now >/dev/null 2>&1
dots switch yomichi --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && back_to_base' "a stop= pattern matching dots' own command line doesn't kill the switch"

# leaving a profile ends its stop= apps (inside the sandbox's PID namespace: only our own sleep exists)
fresh
dots switch alpha --now >/dev/null 2>&1
bash -c "exec -a dots-safety-alpha-app sleep 300" & app=$!
sleep 0.2
DOTS_NO_STOP= dots switch yomichi --now >/dev/null 2>&1
sleep 0.2
check '! kill -0 $app 2>/dev/null' "leaving a profile ends its stop= apps"
kill $app 2>/dev/null; wait $app 2>/dev/null

# ---------------------------------------------------------------------------------------------------------------
section "10. nothing outside the sandbox was reachable"
check '[ ! -s "$SANDBOX_CALLS" ] || ! grep -qE "^(hyprctl|systemd-run|qs) " "$SANDBOX_CALLS"' "dots never called hyprctl, qs or systemd-run in these tests"

chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"
echo "dots safety: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
