#!/usr/bin/env bash
# Tests for bin/dots and bin/yomichi-session against a throwaway $HOME, in a sandbox. Run: tests/dots.test.sh
# The filesystem safety of a switch (backups, rollback, interruptions, bad paths) is in tests/dots-safety.test.sh.
set -uo pipefail
. "$(dirname "$0")/lib/sandbox.sh"   # real home hidden and read-only, no desktop reachable
Y=$SANDBOX_REPO
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); }
bad()  { FAIL=$((FAIL + 1)); echo "FAIL: $*"; }
check() { if eval "$1"; then ok; else bad "$2"; fi; }

setup() {
  rm -rf "$T/home" "$T/src" "$T/profiles" "$T/runs" "$T/hypr-seen"
  mkdir -p "$T/home/.config/real-fish" "$T/src/hypr" "$T/src/fish" "$T/src/foot" "$T/profiles" "$T/repo/hypr"
  export HOME=$T/home XDG_STATE_HOME=$T/home/.local/state DOTS_PROFILES=$T/profiles DOTS_HOME=$T/src
  export DOTS_NO_SPLASH=1 DOTS_NO_EXIT=1 DOTS_NO_NOTIFY=1 DOTS_SECRETS_OWNER=ksecretd DOTS_YES=1
  ln -s "$T/repo/hypr" "$HOME/.config/hypr"              # like install.sh: a link into the repo
  mv "$HOME/.config/real-fish" "$HOME/.config/fish"      # a real directory
  echo mine > "$HOME/.config/fish/config.fish"
  cat > "$T/profiles/yomichi" <<'EOF'
name=yomichi
ready=^menubar$
EOF
  cat > "$T/profiles/other" <<'EOF'
# a test profile
name=Other Shell
requires=sh
ready=^other
.config/hypr   $DOTS_HOME/hypr
.config/fish   $DOTS_HOME/fish
.config/foot   $DOTS_HOME/foot
EOF
  cat > "$T/profiles/broken" <<'EOF'
requires=definitely-not-a-command-xyz
.config/hypr   $DOTS_HOME/hypr
EOF
  cat > "$T/profiles/missing" <<'EOF'
.config/hypr   $DOTS_HOME/hypr
.config/nope   $DOTS_HOME/does-not-exist
EOF
  cat > "$T/profiles/failcheck" <<'EOF'
check=true
check=echo "shell won't load"; exit 1
.config/hypr   $DOTS_HOME/hypr
EOF
  printf '%s\n' "stop=dots-test-app-$$" '.config/foot   $DOTS_HOME/foot' > "$T/profiles/apps"
}
dots() { "$Y/bin/dots" "$@"; }
S() { echo "$XDG_STATE_HOME/yomichi/dots"; }

# --- apply and restore ---
setup
check '[ "$(dots status --name)" = yomichi ]' "fresh state is yomichi"
dots switch other --now >/dev/null 2>&1
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/src/hypr" ]' "hypr linked to profile"
check '[ "$(readlink "$HOME/.config/fish")" = "$T/src/fish" ]' "fish linked to profile"
check '[ "$(readlink "$HOME/.config/foot")" = "$T/src/foot" ]' "absent path linked"
check '[ "$(dots status --name)" = other ]' "current is other"
check '[ -e "$(S)/just-switched" ]' "just-switched marker written"
check '[ "$(tail -1 "$(S)/applied-other.tsv" | cut -f1)" = .config/hypr ]' "hypr is linked last"
check '[ -z "$(find "$HOME/.config" -maxdepth 1 -name "*.dots-new")" ]' "no temporary links left"
dots switch yomichi --now >/dev/null 2>&1
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "hypr link restored"
check '[ -d "$HOME/.config/fish" ] && [ ! -L "$HOME/.config/fish" ]' "real fish dir moved back"
check '[ "$(cat "$HOME/.config/fish/config.fish")" = mine ]' "fish contents intact"
check '[ ! -e "$HOME/.config/foot" ] && [ ! -L "$HOME/.config/foot" ]' "absent path removed again"
check '[ "$(dots status --name)" = yomichi ]' "back on yomichi"

# --- a path the user changed while the profile was active is left alone ---
setup
dots switch other --now >/dev/null 2>&1
rm "$HOME/.config/foot"; mkdir "$HOME/.config/foot"; echo user > "$HOME/.config/foot/foot.ini"
dots switch yomichi --now >/dev/null 2>&1
check '[ "$(cat "$HOME/.config/foot/foot.ini" 2>/dev/null)" = user ]' "user-changed path kept"
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "others still restored"
setup
dots switch other --now >/dev/null 2>&1
rm "$HOME/.config/foot"; mkdir "$HOME/.config/foot"
dots switch yomichi --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 3 ]' "a changed path makes the switch exit 3"

# --- forget: drop a record whose paths something else relinked since; nothing on disk changes ---
setup
dots switch other --now >/dev/null 2>&1
mkdir -p "$T/elsewhere"; ln -sfn "$T/elsewhere" "$HOME/.config/hypr"      # another installer relinks two paths
rm "$HOME/.config/foot"; ln -s "$T/elsewhere" "$HOME/.config/foot"
check '! dots forget other </dev/null >/dev/null 2>&1 && [ -f "$(S)/applied-other.tsv" ]' "forget without --yes and no terminal refuses"
out=$(dots forget other --yes 2>&1); rc=$?
check '[ $rc -eq 0 ] && [ ! -e "$(S)/applied-other.tsv" ]' "forget --yes drops the record"
check '[ "$(dots status --name)" = yomichi ]' "after forget, back on the base by record"
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/elsewhere" ] && [ "$(readlink "$HOME/.config/fish")" = "$T/src/fish" ]' "forget leaves every path as it is"
check 'ls "$(S)"/forgotten/*-applied-other.tsv >/dev/null 2>&1' "the old record is kept in forgotten/"
check '[ -n "$(find "$(S)/stash" -path "*/.config/fish/config.fish" 2>/dev/null)" ]' "the stashed original stays in the stash"
check 'grep -q "still Other Shell" <<<"$out"' "forget names paths still linked to the profile"
check '! dots forget other --yes >/dev/null 2>&1' "forget without a record refuses"
setup
dots switch other --now >/dev/null 2>&1; echo "leave other" > "$(S)/txn"
check '! dots forget other --yes >/dev/null 2>&1' "forget refuses during an unfinished switch"
rm -f "$(S)/txn"

# --- without ~/.config/dots/config, a yomichi profile that owns paths isn't taken as the base ---
setup
printf '%s\n' 'name=yomichi' '.config/foot   $DOTS_HOME/foot' > "$T/profiles/yomichi"
check '[ "$(dots status --base 2>/dev/null)" = home ]' "no config + pathful yomichi: base is home"

# --- check= lines gate the switch; stop= lines end the profile's apps; confirm clears the markers ---
setup
dots switch failcheck --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "failing check= refuses the switch"
dots check failcheck >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "dots check reports the failing check"
check 'dots check other >/dev/null 2>&1' "dots check passes a good profile"
dots switch apps --now >/dev/null 2>&1
bash -c "exec -a dots-test-app-$$ sleep 300" & app=$!
sleep 0.2
dots switch yomichi --now >/dev/null 2>&1
sleep 0.2
check '! kill -0 $app 2>/dev/null' "leaving a profile stops its stop= apps"
kill $app 2>/dev/null
dots switch other --now >/dev/null 2>&1
dots confirm
check '[ ! -e "$(S)/just-switched" ] && [ ! -e "$(S)/switched-at" ]' "confirm clears the switch markers"

# --- saved logins must stay with KWallet: no switch while another daemon (or nobody) serves them ---
setup
DOTS_SECRETS_OWNER=gnome-keyring-d dots switch other --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "switch refused while gnome-keyring serves secrets"
DOTS_SECRETS_OWNER= dots switch other --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "switch refused while nobody answers for secrets"
DOTS_SECRETS_OWNER= dots secrets >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "dots secrets reports a missing owner"
check 'dots secrets >/dev/null 2>&1' "dots secrets passes with ksecretd"
# Between two Hyprland runs ksecretd is gone (it exits with the compositor), so nobody answering is normal there.
setup
put_pending() { mkdir -p "$(S)"; printf '%s\n' "$1" > "$(S)/pending"; }
put_pending other; DOTS_SECRETS_OWNER= dots apply-pending >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && [ "$(readlink "$HOME/.config/hypr")" != "$T/repo/hypr" ]' "apply-pending switches while nobody answers for secrets (between runs)"
setup
put_pending other; DOTS_SECRETS_OWNER=gnome-keyring-d dots apply-pending >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "apply-pending still refuses while gnome-keyring serves secrets"

# --- refusals change nothing ---
setup
dots switch broken --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "missing requirement refused"
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "refused switch left hypr"
dots switch missing --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "missing source refused"
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "missing source left hypr"
dots switch nosuch --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "unknown profile refused"
unset YOMICHI_SESSION
dots switch other >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ ! -e "$(S)/pending" ] && [ "$(dots status --name)" = yomichi ]' "switch outside the loop is refused, never a silent logout"
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "refused loop switch left hypr"

# --- session loop: switch request, normal logout, crash fallback ---
setup
mkdir -p "$T/bin"   # fake start-hyprland, first on PATH; setup never removes it
cat > "$T/bin/start-hyprland" <<'EOF'
#!/usr/bin/env bash
# fake Hyprland: runs the scripted action for this run number
n=$(( $(cat "$T/runs" 2>/dev/null || echo 0) + 1 )); echo $n > "$T/runs"
echo "$(readlink "$HOME/.config/hypr")" >> "$T/hypr-seen"
case $(sed -n "${n}p" "$T/script") in
  switch-other)   "$Y/bin/dots" switch other ;;
  switch-yomichi) "$Y/bin/dots" switch yomichi ;;
  crash)          exit 1 ;;
  logout)         exit 0 ;;
  quit)           exit 0 ;;
esac
exit 0
EOF
chmod +x "$T/bin/start-hyprland"
export T Y PATH="$T/bin:$PATH" DOTS_CRASH_WINDOW=30 DOTS_QUICK=0   # fake runs take no time; quick-exit tests set it
printf '%s\n' switch-other switch-yomichi logout > "$T/script"
"$Y/bin/yomichi-session" >/dev/null 2>&1
check '[ "$(cat "$T/runs")" = 3 ]' "loop ran Hyprland three times"
check '[ "$(sed -n 2p "$T/hypr-seen")" = "$T/src/hypr" ]' "second run saw the other profile"
check '[ "$(sed -n 3p "$T/hypr-seen")" = "$T/repo/hypr" ]' "third run back on yomichi"
check '[ "$(dots status --name)" = yomichi ]' "ended on yomichi"

setup
printf '%s\n' switch-other crash logout > "$T/script"
"$Y/bin/yomichi-session" >/dev/null 2>&1
check '[ "$(cat "$T/runs")" = 3 ]' "crash after switch restarted Hyprland"
check '[ "$(sed -n 3p "$T/hypr-seen")" = "$T/repo/hypr" ]' "crash fell back to yomichi"
check '[ "$(dots status --name)" = yomichi ]' "fallback recorded"

setup
printf '%s\n' logout > "$T/script"
"$Y/bin/yomichi-session" >/dev/null 2>&1
check '[ "$(cat "$T/runs")" = 1 ]' "plain logout ends the loop"

# a clean exit right after a switch (the new profile's Hyprland quit at once) also goes back
setup
printf '%s\n' switch-other quit > "$T/script"
DOTS_QUICK=5 "$Y/bin/yomichi-session" >/dev/null 2>&1
check '[ "$(sed -n 3p "$T/hypr-seen")" = "$T/repo/hypr" ] && [ "$(dots status --name)" = yomichi ]' "quick clean exit after switch falls back"

# Hyprland dying at once over and over ends the loop instead of spinning
setup
printf '%s\n' quit quit quit quit quit > "$T/script"
DOTS_QUICK=5 "$Y/bin/yomichi-session" >/dev/null 2>&1; rc=$?
check '[ "$(cat "$T/runs")" = 3 ] && [ $rc -ne 0 ]' "three quick exits give up with an error"

# the real profiles: tsukiyo is the pathless base, yomichi's paths and sources are valid (sources in this repo)
setup
mkdir -p "$HOME/.config/dots"; printf 'base=tsukiyo\n' > "$HOME/.config/dots/config"
RP=$Y/config/dots/profiles
check '[ "$(DOTS_PROFILES=$RP dots status --base)" = tsukiyo ]' "the real profiles load with base=tsukiyo"
check '[ -z "$(grep -vE "^(#|$|[a-z]+=)" "$RP/tsukiyo")" ]' "tsukiyo (the base) owns no paths"
check 'DOTS_PROFILES=$RP DOTS_NO_CHECKS=1 dots check yomichi >/dev/null 2>&1' "the yomichi profile passes dots check (paths, sources, requires)"
check '[ "$(DOTS_PROFILES=$RP dots plan yomichi --raw | grep -c "^link")" -eq "$(grep -cE "^\.config/" "$RP/yomichi")" ]' "a plan to yomichi links every path it lists"
check '! grep -qE "^\.config/quickshell/(greeter|overview)|^\.config/(environment\.d|skwd|skwd-wall|dots)( |$)" "$RP/yomichi"' "yomichi leaves the shared paths alone (greeter, overview, wallpaper system, environment.d)"
# dots install passes its arguments on
printf '#!/bin/sh\necho "args: $*"\n' > "$T/profiles/other.install"; chmod +x "$T/profiles/other.install"
check '[ "$(dots install other --rebuild-qs)" = "args: --rebuild-qs" ]' "dots install passes arguments to the install script"
# dots sandbox: a throwaway home with the profile's links
mkdir -p "$T/sb"
dots sandbox other "$T/sb"
check '[ "$(readlink "$T/sb/.config/hypr")" = "$T/src/hypr" ] && [ "$(readlink "$T/sb/.config/foot")" = "$T/src/foot" ]' "dots sandbox links the profile's paths"
echo "dots: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
