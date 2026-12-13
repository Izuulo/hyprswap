#!/usr/bin/env bash
# Safety tests for bin/kigae: what a switch does to the files under $HOME, checked by comparing full snapshots
# (every path's type, mode, symlink target and content hash), never by exit codes alone.
# Runs inside tests/lib/sandbox.sh: real home hidden and read-only, no desktop reachable, own PID namespace.
#   tests/kigae-safety.test.sh            everything
#   tests/kigae-safety.test.sh -v         also print each passing check
set -uo pipefail
. "$(dirname "$0")/lib/sandbox.sh"
Y=$SANDBOX_REPO
T=$(mktemp -d /tmp/kigae-safety.XXXXXX)
VERBOSE=""; [ "${1:-}" = -v ] && VERBOSE=1
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); [ -z "$VERBOSE" ] || echo "ok: $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $*"; }
check() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }
section() { [ -z "$VERBOSE" ] || printf '\n== %s\n' "$1"; }

export HOME=$T/home KIGAE_PROFILES=$T/profiles KIGAE_HOME=$T/src
export KIGAE_NO_SPLASH=1 KIGAE_NO_EXIT=1 KIGAE_NO_NOTIFY=1 KIGAE_NO_CHECKS=1 KIGAE_SECRETS_OWNER=ksecretd
export KIGAE_YES=1   # never ask, even when the tests are run from a terminal (the prompt has its own tests)
S=$HOME/.local/state/kigae
kigae() { "$Y/bin/kigae" "$@"; }

# snap <dir>: one line per path: path, type, mode, link target, content hash. kigae's own state is left out.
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
stop=kigae-safety-alpha-app
.config/fish                    $KIGAE_HOME/alpha/fish
.config/foot                    $KIGAE_HOME/alpha/foot
.config/btop                    $KIGAE_HOME/alpha/btop
.config/starship.toml           $KIGAE_HOME/alpha/starship.toml
.config/caelestia/hypr-user.lua $KIGAE_HOME/alpha/user.lua
.config/newparent/deep/x        $KIGAE_HOME/alpha/x
.config/hypr                    $KIGAE_HOME/alpha/hypr
EOF
  cat > "$T/profiles/beta" <<'EOF'
name=Beta
.config/hypr           $KIGAE_HOME/beta/hypr
.config/kitty          $KIGAE_HOME/beta/kitty
.config/starship.toml  $KIGAE_HOME/beta/starship.toml
EOF
  mkdir -p "$HOME/.config/kigae" && printf 'base=yomichi\n' > "$HOME/.config/kigae/config"
  ORIG=$(snap "$HOME"); REPO0=$(snap "$T/repo"); SRC0=$(snap "$T/src")
  ORIG_FISH=$(snap "$HOME/.config/fish")
}
# same_home: $HOME is exactly as fresh() made it (prints the difference when it isn't)
same_home() { local now; now=$(snap "$HOME"); [ "$now" = "$ORIG" ] && return 0; diff <(echo "$ORIG") <(echo "$now") | head -8 >&2; return 1; }
same_as() { local now; now=$(snap "$HOME"); [ "$now" = "$1" ] && return 0; diff <(echo "$1") <(echo "$now") | head -8 >&2; return 1; }
outside_untouched() { [ "$(snap "$T/repo")" = "$REPO0" ] && [ "$(snap "$T/src")" = "$SRC0" ]; }
no_leftovers() { [ -z "$(find "$HOME" \( -name '*.kigae-tmp.*' -o -name '*.dots-new' \) -print -quit)" ]; }
stash_empty() { [ -z "$(find "$S/stash" -mindepth 1 -print -quit 2>/dev/null)" ]; }
state_clean() { [ ! -e "$S/txn" ] && ! compgen -G "$S/applied-*.tsv" >/dev/null && [ ! -e "$S/pending" ]; }
links_to() { [ -L "$HOME/$1" ] && [ "$(readlink "$HOME/$1")" = "$2" ]; }
is_alpha() {
  local e; for e in fish foot btop hypr; do links_to ".config/$e" "$T/src/alpha/$e" || return 1; done
  links_to .config/starship.toml "$T/src/alpha/starship.toml" && links_to .config/caelestia/hypr-user.lua "$T/src/alpha/user.lua" \
    && links_to .config/newparent/deep/x "$T/src/alpha/x" && [ "$(kigae status --name)" = alpha ]
}
is_beta() {
  links_to .config/hypr "$T/src/beta/hypr" && links_to .config/kitty "$T/src/beta/kitty" \
    && links_to .config/starship.toml "$T/src/beta/starship.toml" && [ "$(kigae status --name)" = beta ]
}
back_to_base() { same_home && stash_empty && state_clean && no_leftovers && outside_untouched && [ "$(kigae status --name)" = yomichi ]; }
stashdir() { find "$S/stash" -mindepth 1 -maxdepth 1 -type d | head -1; }

# ---------------------------------------------------------------------------------------------------------------
section "1. a normal switch"
fresh
kigae switch alpha --now >/dev/null 2>&1; rc=$?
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
check '[ "$(kigae status 2>&1 | grep -c "\->")" -ge 7 ]' "kigae status lists what alpha linked"

section "5. rollback restores the previous state exactly"
kigae switch yomichi --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ]' "switch back exits 0"
check 'back_to_base' "home is byte-for-byte as before (modes, links, dangling link, real file), stash empty, state clean"
check '[ "$(stat -c %a "$HOME/.config/fish/config.fish")" = 600 ] && [ "$(stat -c %a "$HOME/.config/fish/conf.d")" = 700 ]' "file and folder modes restored"
check '[ "$(readlink "$HOME/.config/btop")" = ../nowhere ] && [ "$(readlink "$HOME/.config/fish/functions")" = ../fish-functions ]' "relative and dangling links restored as written"
check '[ ! -e "$HOME/.config/newparent" ]' "folders the switch created are removed again"

# the session loop's fallback (after a crash right after a switch) also restores exactly
fresh
kigae switch alpha --now >/dev/null 2>&1
kigae fallback >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && back_to_base' "kigae fallback restores exactly"

# ---------------------------------------------------------------------------------------------------------------
section "2. switching between several profiles"
fresh
kigae switch alpha --now >/dev/null 2>&1
kigae switch beta --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && is_beta' "alpha -> beta: beta's links are in place"
check '[ -d "$HOME/.config/fish" ] && [ ! -L "$HOME/.config/fish" ] && [ "$(snap "$HOME/.config/fish")" = "$ORIG_FISH" ]' "alpha -> beta: alpha's real fish folder is back"
check '[ ! -e "$HOME/.config/foot" ] && [ ! -L "$HOME/.config/foot" ]' "alpha -> beta: alpha-only absent paths are gone"
check '[ "$(cat "$(stashdir)/.config/starship.toml")" = "my star" ]' "beta stashed the real starship.toml, not alpha's link"
kigae switch alpha --now >/dev/null 2>&1
check 'is_alpha' "beta -> alpha"
kigae switch yomichi --now >/dev/null 2>&1
check 'back_to_base' "alpha -> beta -> alpha -> yomichi ends exactly where it started"

# ---------------------------------------------------------------------------------------------------------------
section "9. repeated switches change nothing"
fresh
for i in $(seq 1 12); do
  case $((i % 3)) in 0) to=beta ;; *) to=alpha ;; esac
  kigae switch $to --now >/dev/null 2>&1 || { bad "cycle $i: switch to $to failed"; break; }
  kigae switch yomichi --now >/dev/null 2>&1 || { bad "cycle $i: back failed"; break; }
  same_home 2>/dev/null || { bad "cycle $i: home differs after the round trip"; break; }
done
check 'back_to_base' "12 round trips: home identical, stash empty, state clean"
check '[ "$(ls "$S" | grep -v -e "^lock$" -e "^history.log$" -e "^stash$" -e "^backups$" -e "^just-switched$" -e "^switched-at$")" = "" ]' "the state folder holds nothing else after many switches"
kigae switch alpha --now >/dev/null 2>&1; a=$(snap "$HOME")
kigae switch alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && same_as "$a"' "switching to the profile you are on changes nothing"
kigae switch yomichi --now >/dev/null 2>&1

# ---------------------------------------------------------------------------------------------------------------
section "6. invalid profiles and paths are refused, and nothing changes"
fresh
refused() {  # refused <description> <profile lines...>: a profile with these lines must be refused untouched
  local d=$1; shift
  printf '%s\n' "$@" > "$T/profiles/bad"
  kigae switch bad --now >/dev/null 2>&1; local rc=$?
  check '[ $rc -ne 0 ] && same_home 2>/dev/null && state_clean && outside_untouched' "refused: $d"
  kigae check bad >/dev/null 2>&1 && bad "kigae check passes: $d"
  rm -f "$T/profiles/bad"
}
refused "a path outside \$HOME (../)"          '../escape $KIGAE_HOME/alpha/x'
refused "a path climbing out (.config/../..)"  '.config/../../escape $KIGAE_HOME/alpha/x'
refused "an absolute path"                     '/tmp/escape $KIGAE_HOME/alpha/x'
refused "the whole .config folder"             '.config $KIGAE_HOME/alpha/fish'
refused "a path with a . part"                 '.config/./fish $KIGAE_HOME/alpha/fish'
refused "a path outside .config and .local/share" '.bashrc $KIGAE_HOME/alpha/x'
refused "kigae's own state folder"               '.local/state/kigae/x $KIGAE_HOME/alpha/x'
refused "a path written through a link into the repo" '.config/repo-linked/new $KIGAE_HOME/alpha/x'
refused "the same path twice"                  '.config/foot $KIGAE_HOME/alpha/foot' '.config/foot $KIGAE_HOME/alpha/btop'
refused "one path inside another"              '.config/caelestia $KIGAE_HOME/alpha/fish' '.config/caelestia/hypr-user.lua $KIGAE_HOME/alpha/user.lua'
refused "a source outside the allowed roots"   '.config/foot /etc'
refused "a relative source missing under the root" '.config/foot alpha/foot'
refused "an unknown key"                       'nmae=typo' '.config/foot $KIGAE_HOME/alpha/foot'
refused "a missing source"                     '.config/foot $KIGAE_HOME/alpha/nope'
refused "a line with no source"                '.config/foot'
refused "a stop= pattern that would match almost anything" 'stop=qs' '.config/foot $KIGAE_HOME/alpha/foot'
kigae switch ../profiles/alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && same_home' "refused: a profile name with ../"
mkdir -p "$T/sbx"; kigae sandbox ../x "$T/sbx" >/dev/null 2>&1
check '[ -z "$(ls -A "$T/sbx")" ]' "kigae sandbox refuses a bad profile name"
echo '../../profiles/alpha' > "$S/pending"
kigae apply-pending >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && same_home && [ ! -e "$S/pending" ]' "a bad name in the pending file is refused and dropped"
check '! HOME=/ "$Y/bin/kigae" switch alpha --now >/dev/null 2>&1' "refused: HOME=/"

# A lost record must not turn alpha's links into "originals" that a later switch back would restore.
fresh
kigae switch alpha --now >/dev/null 2>&1
rm -f "$S"/applied-alpha.tsv; a=$(snap "$HOME")
kigae switch alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && same_as "$a" && [ ! -e "$S/applied-alpha.tsv" ]' "paths already linked to a profile without a record: refused, nothing recorded"

# ---------------------------------------------------------------------------------------------------------------
section "7. permission errors"
fresh
chmod 555 "$HOME/.config/caelestia"; ORIG=$(snap "$HOME")
kigae switch alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && back_to_base' "a read-only folder holding a path: refused before anything moved"
chmod 755 "$HOME/.config/caelestia"
fresh
chmod 500 "$HOME/.config/fish"; ORIG=$(snap "$HOME")
kigae switch alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && back_to_base' "a real folder that can't be moved (no write permission on it): refused"
chmod 700 "$HOME/.config/fish"
fresh
kigae status >/dev/null; chmod 555 "$S"
kigae switch alpha --now >/dev/null 2>&1; rc=$?
chmod 755 "$S"
check '[ $rc -ne 0 ] && same_home && state_clean' "a read-only state folder: refused, nothing changed"

# Going back fails half way (the folder holding most paths turned read-only): every path not yet restored stays
# recorded, and a later run finishes the job exactly.
fresh
kigae switch alpha --now >/dev/null 2>&1
chmod 555 "$HOME/.config"
kigae switch yomichi --now >/dev/null 2>&1; rc=$?
st=$(kigae status 2>&1)
chmod 755 "$HOME/.config"
check '[ $rc -ne 0 ]' "a switch back that can't finish exits non-zero"
check '[ "$(kigae status --name)" = alpha ] && [ -s "$S/applied-alpha.tsv" ]' "what couldn't be restored is still recorded"
check 'grep -qi "unfinished\|repair" <<<"$st"' "kigae status says the switch is unfinished and how to repair it"
kigae repair >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && back_to_base' "kigae repair then restores exactly"

# ---------------------------------------------------------------------------------------------------------------
section "8. errors and interruptions at every step"
# KIGAE_FAULT=fail@N makes the Nth filesystem step fail; kill@N kills dots with SIGKILL there (power cut, OOM);
# term@N sends SIGTERM (logout, Ctrl+C). Every step of every kind of switch is tried.
faults() {  # faults <kind> <setup cmd> <switch args> <expectation after the run>
  local kind=$1 setup=$2 args=$3 expect=$4 n rc tried=0
  for n in $(seq 1 120); do
    fresh; eval "$setup" >/dev/null 2>&1
    (KIGAE_FAULT=$kind@$n "$Y/bin/kigae" $args >/dev/null 2>&1; exit $?) 2>/dev/null; rc=$?
    [ "$rc" -eq 0 ] && break                      # past the last step: the run finished
    tried=$n
    if ! eval "$expect"; then bad "$kind@$n during '$args' (after: $setup): $expect"; return; fi
  done
  [ "$tried" -gt 3 ] && ok "$kind at each of the $tried steps of '$args' ($setup)" || bad "$kind: only $tried steps seen in '$args'"
}
faults fail ":"                                 "switch alpha --now"   'back_to_base'
faults fail "kigae switch alpha --now"           "switch beta --now"    'back_to_base 2>/dev/null || { kigae repair >/dev/null 2>&1 && back_to_base; }'
faults fail "kigae switch alpha --now"           "switch yomichi --now" '{ [ "$(kigae status --name)" = yomichi ] && back_to_base; } || { kigae repair >/dev/null 2>&1 && back_to_base; }'
faults term ":"                                 "switch alpha --now"   'back_to_base'
faults term "kigae switch alpha --now"           "switch yomichi --now" 'kigae repair >/dev/null 2>&1; back_to_base'
faults kill ":"                                 "switch alpha --now"   'kigae repair >/dev/null 2>&1; back_to_base'
faults kill "kigae switch alpha --now"           "switch beta --now"    'kigae repair >/dev/null 2>&1; back_to_base'
faults kill "kigae switch alpha --now"           "switch yomichi --now" 'kigae repair >/dev/null 2>&1; back_to_base'
# After a kill, the next switch recovers first on its own (no repair needed) and then works.
faults kill ":"                                 "switch alpha --now"   'kigae switch alpha --now >/dev/null 2>&1 && is_alpha && kigae switch yomichi --now >/dev/null 2>&1 && back_to_base'
# The session loop recovers before starting Hyprland: a switch killed half way is undone at the next login.
mkdir -p "$T/fakebin"
cat > "$T/fakebin/start-hyprland" <<'EOF'
#!/bin/sh
readlink "$HOME/.config/hypr" >> "$T/hypr-seen"; exit 0
EOF
chmod +x "$T/fakebin/start-hyprland"
fresh; mkdir -p "$S"; echo alpha > "$S/pending"
(KIGAE_FAULT=kill@5 "$Y/bin/kigae" apply-pending >/dev/null 2>&1; exit $?) 2>/dev/null
T=$T PATH="$T/fakebin:$PATH" KIGAE_QUICK=0 "$Y/bin/kigae-session" >/dev/null 2>&1
check '[ "$(head -1 "$T/hypr-seen" 2>/dev/null)" = "$T/repo/config/hypr" ] && back_to_base' "a switch killed half way is undone before the next Hyprland starts"

# ---------------------------------------------------------------------------------------------------------------
section "concurrency, drift, stop= safety"
fresh
KIGAE_FAULT=slow kigae switch alpha --now >/dev/null 2>&1 & p1=$!
KIGAE_FAULT=slow kigae switch alpha --now >/dev/null 2>&1 & p2=$!
wait $p1; r1=$?; wait $p2; r2=$?
check '[ $r1 -eq 0 ] && [ $r2 -eq 0 ] && is_alpha' "two switches at once (double key press): one waits, both end on alpha"
kigae switch yomichi --now >/dev/null 2>&1
check 'back_to_base' "and switching back still restores the true originals"

# The user replaced a path while the profile was active: theirs is kept, the original stays in the stash.
fresh
kigae switch alpha --now >/dev/null 2>&1
st=$(stashdir)
rm "$HOME/.config/fish"; mkdir "$HOME/.config/fish"; echo theirs > "$HOME/.config/fish/config.fish"
kigae switch yomichi --now >/dev/null 2>"$T/err"; rc=$?
check '[ $rc -eq 3 ] && [ "$(cat "$HOME/.config/fish/config.fish")" = theirs ]' "a path changed while active is kept, exit 3"
check '[ "$(snap "$st/.config/fish")" = "$ORIG_FISH" ] && grep -q "$st/.config/fish" "$T/err"' "its original stays in the stash and the message says where"
check 'state_clean && links_to .config/hypr "$T/repo/config/hypr" && [ "$(cat "$HOME/.config/starship.toml")" = "my star" ]' "everything else is restored and the state is clean"
# An empty folder inside an original kept in the stash is data too: later switches must not tidy it away.
fresh
mkdir "$HOME/.config/fish/empty"
kigae switch alpha --now >/dev/null 2>&1
st=$(stashdir)
rm "$HOME/.config/fish"; mkdir "$HOME/.config/fish"
kigae switch yomichi --now >/dev/null 2>&1; kigae switch beta --now >/dev/null 2>&1; kigae switch yomichi --now >/dev/null 2>&1
check '[ -d "$st/.config/fish/empty" ] && [ -f "$st/.config/fish/config.fish" ]' "a kept original keeps its empty folders through later switches"

# stop= patterns never end dots itself (a pattern matching its own command line used to kill the switch half way)
fresh
printf '%s\n' 'stop=bin/kigae switch' '.config/foot $KIGAE_HOME/alpha/foot' > "$T/profiles/selfstop"
kigae switch selfstop --now >/dev/null 2>&1
kigae switch yomichi --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && back_to_base' "a stop= pattern matching kigae's own command line doesn't kill the switch"

# leaving a profile ends its stop= apps (inside the sandbox's PID namespace: only our own sleep exists)
fresh
kigae switch alpha --now >/dev/null 2>&1
bash -c "exec -a kigae-safety-alpha-app sleep 300" & app=$!
sleep 0.2
KIGAE_NO_STOP= kigae switch yomichi --now >/dev/null 2>&1
sleep 0.2
check '! kill -0 $app 2>/dev/null' "leaving a profile ends its stop= apps"
kill $app 2>/dev/null; wait $app 2>/dev/null

# ---------------------------------------------------------------------------------------------------------------
section "11. the plan is what runs"
# `kigae plan --raw` before a switch must list exactly the steps the switch then carries out (KIGAE_TRACE logs each
# executed plan line), for every kind of switch: in, out, profile to profile, a changed path, an unfinished switch.
STEPS='^(restore|mkdir|stash|link)\b'
plan_is_run() {  # plan_is_run <description> <setup> <profile>
  local d=$1 setup=$2 p=$3 planned ran
  fresh; eval "$setup" >/dev/null 2>&1
  planned=$(kigae plan "$p" --raw 2>/dev/null | grep -E "$STEPS")
  rm -f "$T/trace"
  KIGAE_TRACE=$T/trace kigae switch "$p" --now >/dev/null 2>&1
  ran=$(cat "$T/trace" 2>/dev/null)
  if [ -n "$ran" ] && [ "$planned" = "$ran" ]; then ok "plan == executed steps: $d"
  else bad "plan == executed steps: $d"; diff <(echo "$planned") <(echo "$ran") | head -8; fi
}
plan_is_run "base -> alpha"                    ":"                                          alpha
plan_is_run "base -> beta"                     ":"                                          beta
plan_is_run "alpha -> base"                    "kigae switch alpha --now"                    yomichi
plan_is_run "alpha -> beta (predicted after leaving alpha)" "kigae switch alpha --now"       beta
plan_is_run "beta -> alpha"                    "kigae switch beta --now"                     alpha
plan_is_run "alpha -> base with a path changed meanwhile" \
  'kigae switch alpha --now; rm "$HOME/.config/fish"; mkdir "$HOME/.config/fish"; echo x > "$HOME/.config/newparent/deep/y"' yomichi
plan_is_run "an unfinished (killed) switch, then beta" \
  '(KIGAE_FAULT=kill@6 "$Y/bin/kigae" switch alpha --now; exit 0) 2>/dev/null' beta
plan_is_run "a killed switch back, then alpha" \
  'kigae switch alpha --now; (KIGAE_FAULT=kill@4 "$Y/bin/kigae" switch yomichi --now; exit 0) 2>/dev/null' alpha
fresh
check '[ "$(kigae plan alpha --raw | grep -c "^mkdir")" = 2 ] && kigae plan alpha --raw | tail -2 | grep -q "^link	.config/hypr	"' "the plan creates both new folders and links ~/.config/hypr last"

section "12. a dry run changes nothing"
DRYOUT=/tmp/kigae-dry.out   # outside $T, which snapall covers
snapall() { (cd "$T" && find . -printf '%p\t%y\t%m\t%l\t%s\n' | LC_ALL=C sort); }   # everything: home, state, repo, sources
dry_same() {  # dry_same <description> <args>: the run changes nothing at all
  local before after rc
  before=$(snapall); kigae switch $2 >"$DRYOUT" 2>&1; rc=$?; after=$(snapall)
  check '[ "$before" = "$after" ]' "dry run changes nothing: $1"
  return $rc
}
fresh; kigae status >/dev/null
dry_same "base -> alpha" "alpha --now --dry-run"; rc=$?
check '[ $rc -eq 0 ]' "a dry run that would work exits 0"
check 'grep -q "will put aside ~/.config/fish (real folder, 2 files, " "$DRYOUT" && grep -q "will link ~/.config/hypr → $T/src/alpha/hypr (now: link to $T/repo/config/hypr)" "$DRYOUT"' "the dry run says what it would put aside and link, in words"
check 'grep -q "will create ~/.config/newparent/" "$DRYOUT" && grep -q "Back up first" "$DRYOUT"' "the dry run mentions new folders and the first-use backup"
kigae switch alpha --now >/dev/null 2>&1
dry_same "alpha -> beta" "beta --now --dry-run"
check 'grep -q "will put back ~/.config/fish from the stash (real folder" "$DRYOUT" && grep -q "will put aside ~/.config/starship.toml (real file" "$DRYOUT" && grep -q "will stop: kigae-safety-alpha-app" "$DRYOUT"' "a profile-to-profile dry run predicts the second half"
dry_same "alpha -> base" "yomichi --now --dry-run"
printf '%s\n' '.config/foot $KIGAE_HOME/alpha/nope' > "$T/profiles/bad"
dry_same "a refused profile" "bad --now --dry-run"; rc=$?
check '[ $rc -ne 0 ] && grep -q "^won.t switch: .*missing" "$DRYOUT"' "a dry run of a refused switch says why and exits non-zero"
rm -f "$T/profiles/bad"
dry_same "without the session loop" "beta --dry-run"; rc=$?
check '[ $rc -ne 0 ] && grep -q "session loop" "$DRYOUT"' "a dry run outside the session loop says it would be refused"
kigae switch yomichi --now >/dev/null 2>&1
dry_same "kigae plan" "alpha --now --dry-run"
before=$(snapall); kigae plan alpha >/dev/null 2>&1; kigae plan alpha --raw >/dev/null 2>&1
check '[ "$before" = "$(snapall)" ]' "kigae plan changes nothing"

section "13. the confirm prompt"
if command -v script >/dev/null && script -qec true /dev/null </dev/null >/dev/null 2>&1; then
  fresh
  printf 'n\n' | KIGAE_YES= script -qec "'$Y/bin/kigae' switch alpha --now" /dev/null >"$T/tty" 2>&1
  check 'same_home && grep -q "Switch? \[y/N\]" "$T/tty" && grep -q "will link" "$T/tty"' "from a terminal: shows the plan, asks, and 'n' changes nothing"
  printf 'y\n' | KIGAE_YES= script -qec "'$Y/bin/kigae' switch alpha --now" /dev/null >/dev/null 2>&1
  check 'is_alpha' "from a terminal: 'y' switches"
  printf '' | KIGAE_YES= script -qec "'$Y/bin/kigae' switch yomichi --now --yes" /dev/null >"$T/tty" 2>&1
  check 'back_to_base && ! grep -q "Switch?" "$T/tty"' "--yes skips the question"
else
  bad "no pseudo-terminal in the sandbox (script); the prompt wasn't tested"
fi
fresh
KIGAE_YES= kigae switch alpha --now </dev/null >"$T/out" 2>&1
check 'is_alpha && ! grep -q "Switch?" "$T/out"' "without a terminal (key binds, the session loop) it never asks"
kigae switch yomichi --now >/dev/null 2>&1

section "14. init, backups, verify, restore"
fresh
rm -f "$HOME/.config/kigae/config"
kigae init >"$T/out" 2>&1; rc=$?
check '[ $rc -eq 0 ] && [ "$(sed -n "s/^base=//p" "$HOME/.config/kigae/config")" = home ]' "kigae init without a config writes base=home (no yomichi fallback any more)"
printf 'base=yomichi\n' > "$HOME/.config/kigae/config"
bk=$(ls "$S"/backups/*-init.tar 2>/dev/null | head -1)
check '[ -n "$bk" ] && [ -f "${bk%.tar}.manifest" ] && [ "$(stat -c %a "$S/backups")" = 700 ]' "it makes a backup and a manifest in a private backups/ folder"
check 'tar -tvf "$bk" | grep -q "^l.* .config/hypr -> $T/repo/config/hypr" && tar -tf "$bk" | grep -qx ".config/fish/config.fish"' "the backup holds real files, and links as links"
check 'grep -q "^.config/fish/config.fish	f	600		[0-9a-f]\{64\}$" "${bk%.tar}.manifest" && grep -q "^.config/foot	-	-	-	-$" "${bk%.tar}.manifest"' "the manifest has snap()'s columns, and absent paths"
ORIG=$(snap "$HOME"); ORIG_FULL=$(snapall)
kigae verify >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ]' "verify right after init: no differences"
kigae switch alpha --now >/dev/null 2>&1
check '[ -n "$(ls "$S"/backups/*-first-alpha.tar 2>/dev/null)" ] && tar -tf "$(ls "$S"/backups/*-first-alpha.tar)" | grep -qx ".config/starship.toml"' "the first switch to a profile backs up its paths first"
kigae verify >/dev/null 2>&1; rc=$?
check '[ $rc -eq 2 ]' "verify refuses while a profile is active"
kigae switch beta --now >/dev/null 2>&1; kigae switch alpha --now >/dev/null 2>&1; kigae switch yomichi --now >/dev/null 2>&1
check '[ "$(ls "$S"/backups/*-first-alpha.tar | wc -l)" = 1 ]' "later switches don't back up again"
kigae verify >"$T/out" 2>&1; rc=$?
check '[ $rc -eq 0 ]' "verify after several switches: the home matches the manifest"
echo extra >> "$HOME/.config/fish/config.fish"; chmod 644 "$HOME/.config/starship.toml"; rm "$HOME/.config/btop"; mkdir -p "$HOME/.config/foot"
kigae verify >"$T/out" 2>&1; rc=$?
check '[ $rc -eq 1 ] && grep -q "^~/.config/fish/config.fish: content changed" "$T/out" && grep -q "^~/.config/starship.toml: mode now 644 (was 640)" "$T/out"' "verify finds a changed file and a changed mode"
check 'grep -q "^~/.config/btop: now nothing (was a link)" "$T/out" && grep -q "^~/.config/foot: now a folder (was nothing)" "$T/out"' "verify finds a removed link and a new folder"
# restore-backup: asks first, refuses without a terminal, then puts the backup back byte for byte
echo changed > "$HOME/.config/caelestia/hypr-user.lua"; echo new > "$HOME/.config/fish/new"
mutated=$(snap "$HOME")
kigae restore-backup "$bk" </dev/null >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && same_as "$mutated"' "restore-backup without --yes and without a terminal refuses, nothing changes"
kigae switch alpha --now >/dev/null 2>&1; a=$(snap "$HOME")
kigae restore-backup "$bk" --yes >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && same_as "$a"' "restore-backup refuses while a profile is active"
kigae switch yomichi --now >/dev/null 2>&1
kigae restore-backup "${bk##*/}" --yes >"$T/out" 2>&1; rc=$?
check '[ $rc -eq 0 ] && same_home' "restore-backup puts the init backup back byte for byte (contents, modes, links, absent paths)"
check 'grep -q "match the backup" "$T/out" && kigae verify >/dev/null 2>&1' "it says the result matches, and verify agrees"
aside=$(find "$S/stash" -maxdepth 1 -name "*-restore.*" | head -1)
check '[ "$(cat "$aside/.config/fish/new" 2>/dev/null)" = new ] && [ -d "$aside/.config/foot" ]' "what was there before is moved to the stash, not deleted"
kigae switch alpha --now >/dev/null 2>&1; kigae switch yomichi --now >/dev/null 2>&1
check '[ -d "$aside/.config/foot" ]' "and later switches leave it alone (its empty folder too)"
# a fresh home where the tar was written from: also restores a home that lost everything
fresh; kigae init >/dev/null 2>&1; bk=$(ls "$S"/backups/*-init.tar | head -1); ORIG=$(snap "$HOME")
rm -rf "$HOME/.config/fish" "$HOME/.config/starship.toml" "$HOME/.config/btop" "$HOME/.config/caelestia"
kigae restore-backup "$bk" --yes >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && same_home' "restore-backup rebuilds deleted folders and files exactly"
check '! kigae restore-backup /etc/passwd --yes >/dev/null 2>&1 && ! kigae restore-backup nope.tar --yes >/dev/null 2>&1' "restore-backup refuses files that aren't kigae backups"

section "15. base=home: a setup without yomichi"
fresh
rm -f "$T/profiles/yomichi" "$HOME/.config/kigae/config"
check '[ "$(kigae status --base)" = home ] && [ "$(kigae status --name)" = home ]' "without a yomichi profile or a config, the base is home"
check 'grep -q "^\* home  *Your setup$" <<<"$(kigae list)"' "kigae list shows it as Your setup"
kigae init >/dev/null 2>&1
check '[ "$(sed -n "s/^base=//p" "$HOME/.config/kigae/config")" = home ]' "kigae init writes base=home"
ORIG=$(snap "$HOME")
kigae switch alpha --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && is_alpha' "home -> alpha"
kigae switch home --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && same_home && stash_empty && state_clean && [ "$(kigae status --name)" = home ]' "alpha -> home restores exactly"
kigae switch beta --now >/dev/null 2>&1; kigae fallback >/dev/null 2>&1
check 'same_home && [ "$(kigae status --name)" = home ]' "fallback lands on home"
(KIGAE_FAULT=kill@5 "$Y/bin/kigae" switch alpha --now >/dev/null 2>&1; exit 0) 2>/dev/null
kigae repair >/dev/null 2>&1
check 'same_home && state_clean && [ "$(kigae status --name)" = home ]' "a killed switch is repaired back to home"
check 'kigae verify >/dev/null 2>&1' "verify on home: no differences after all that"
printf 'base=alpha\n' > "$HOME/.config/kigae/config"
check '! kigae status >/dev/null 2>&1' "a config naming a profile that owns paths as the base is refused"
printf 'base=../x\n' > "$HOME/.config/kigae/config"
check '! kigae status >/dev/null 2>&1' "a config with a bad base name is refused"
printf 'base=home\n' > "$HOME/.config/kigae/config"
printf '%s\n' '.config/kigae/config $KIGAE_HOME/alpha/x' > "$T/profiles/bad"
kigae switch bad --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ "$(cat "$HOME/.config/kigae/config")" = base=home ]' "a profile can't take over kigae's own config"
rm -f "$T/profiles/bad"

# ---------------------------------------------------------------------------------------------------------------
section "10. nothing outside the sandbox was reachable"
check '[ ! -s "$SANDBOX_CALLS" ] || ! grep -qE "^(hyprctl|systemd-run|qs) " "$SANDBOX_CALLS"' "kigae never called hyprctl, qs or systemd-run in these tests"

chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"
echo "kigae safety: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
