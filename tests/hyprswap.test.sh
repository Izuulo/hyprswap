#!/usr/bin/env bash
# Tests for bin/hyprswap and bin/hyprswap-session against a throwaway $HOME, in a sandbox. Run: tests/hyprswap.test.sh
# The filesystem safety of a switch (backups, rollback, interruptions, bad paths) is in tests/hyprswap-safety.test.sh.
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
  export HOME=$T/home XDG_STATE_HOME=$T/home/.local/state HYPRSWAP_PROFILES=$T/profiles HYPRSWAP_HOME=$T/src
  export HYPRSWAP_NO_SPLASH=1 HYPRSWAP_NO_EXIT=1 HYPRSWAP_NO_NOTIFY=1 HYPRSWAP_SECRETS_OWNER=ksecretd HYPRSWAP_YES=1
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
install=other.install
.config/hypr   $HYPRSWAP_HOME/hypr
.config/fish   $HYPRSWAP_HOME/fish
.config/foot   $HYPRSWAP_HOME/foot
EOF
  cat > "$T/profiles/broken" <<'EOF'
requires=definitely-not-a-command-xyz
.config/hypr   $HYPRSWAP_HOME/hypr
EOF
  cat > "$T/profiles/missing" <<'EOF'
.config/hypr   $HYPRSWAP_HOME/hypr
.config/nope   $HYPRSWAP_HOME/does-not-exist
EOF
  cat > "$T/profiles/failcheck" <<'EOF'
check=true
check=echo "shell won't load"; exit 1
.config/hypr   $HYPRSWAP_HOME/hypr
EOF
  mkdir -p "$HOME/.config/hyprswap" && printf 'base=yomichi\nsecrets=ksecretd\n' > "$HOME/.config/hyprswap/config"
  printf '%s\n' "stop=hyprswap-test-app-$$" '.config/foot   $HYPRSWAP_HOME/foot' > "$T/profiles/apps"
}
hyprswap() { "$Y/bin/hyprswap" "$@"; }
S() { echo "$XDG_STATE_HOME/hyprswap"; }

# --- apply and restore ---
setup
check '[ "$(hyprswap status --name)" = yomichi ]' "fresh state is yomichi"
hyprswap switch other --now >/dev/null 2>&1
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/src/hypr" ]' "hypr linked to profile"
check '[ "$(readlink "$HOME/.config/fish")" = "$T/src/fish" ]' "fish linked to profile"
check '[ "$(readlink "$HOME/.config/foot")" = "$T/src/foot" ]' "absent path linked"
check '[ "$(hyprswap status --name)" = other ]' "current is other"
check '[ -e "$(S)/just-switched" ]' "just-switched marker written"
check '[ "$(tail -1 "$(S)/applied-other.tsv" | cut -f1)" = .config/hypr ]' "hypr is linked last"
check '[ -z "$(find "$HOME/.config" -maxdepth 1 \( -name "*.hyprswap-tmp.*" -o -name "*.dots-new" \))" ]' "no temporary links left"
ln -s /nonexistent "$HOME/.config/foot.dots-tmp.abcdef"
hyprswap switch yomichi --now >/dev/null 2>&1
check '[ ! -L "$HOME/.config/foot.dots-tmp.abcdef" ]' "an old .dots-tmp leftover is cleaned"
hyprswap switch other --now >/dev/null 2>&1
hyprswap switch yomichi --now >/dev/null 2>&1
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "hypr link restored"
check '[ -d "$HOME/.config/fish" ] && [ ! -L "$HOME/.config/fish" ]' "real fish dir moved back"
check '[ "$(cat "$HOME/.config/fish/config.fish")" = mine ]' "fish contents intact"
check '[ ! -e "$HOME/.config/foot" ] && [ ! -L "$HOME/.config/foot" ]' "absent path removed again"
check '[ "$(hyprswap status --name)" = yomichi ]' "back on yomichi"

# --- a path the user changed while the profile was active is left alone ---
setup
hyprswap switch other --now >/dev/null 2>&1
rm "$HOME/.config/foot"; mkdir "$HOME/.config/foot"; echo user > "$HOME/.config/foot/foot.ini"
hyprswap switch yomichi --now >/dev/null 2>&1
check '[ "$(cat "$HOME/.config/foot/foot.ini" 2>/dev/null)" = user ]' "user-changed path kept"
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "others still restored"
setup
hyprswap switch other --now >/dev/null 2>&1
rm "$HOME/.config/foot"; mkdir "$HOME/.config/foot"
hyprswap switch yomichi --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 3 ]' "a changed path makes the switch exit 3"

# --- forget: drop a record whose paths something else relinked since; nothing on disk changes ---
setup
hyprswap switch other --now >/dev/null 2>&1
mkdir -p "$T/elsewhere"; ln -sfn "$T/elsewhere" "$HOME/.config/hypr"      # another installer relinks two paths
rm "$HOME/.config/foot"; ln -s "$T/elsewhere" "$HOME/.config/foot"
check '! hyprswap forget other </dev/null >/dev/null 2>&1 && [ -f "$(S)/applied-other.tsv" ]' "forget without --yes and no terminal refuses"
out=$(hyprswap forget other --yes 2>&1); rc=$?
check '[ $rc -eq 0 ] && [ ! -e "$(S)/applied-other.tsv" ]' "forget --yes drops the record"
check '[ "$(hyprswap status --name)" = yomichi ]' "after forget, back on the base by record"
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/elsewhere" ] && [ "$(readlink "$HOME/.config/fish")" = "$T/src/fish" ]' "forget leaves every path as it is"
check 'ls "$(S)"/forgotten/*-applied-other.tsv >/dev/null 2>&1' "the old record is kept in forgotten/"
check '[ -n "$(find "$(S)/stash" -path "*/.config/fish/config.fish" 2>/dev/null)" ]' "the stashed original stays in the stash"
check 'grep -q "still Other Shell" <<<"$out"' "forget names paths still linked to the profile"
check '! hyprswap forget other --yes >/dev/null 2>&1' "forget without a record refuses"
setup
hyprswap switch other --now >/dev/null 2>&1; echo "leave other" > "$(S)/txn"
check '! hyprswap forget other --yes >/dev/null 2>&1' "forget refuses during an unfinished switch"
rm -f "$(S)/txn"

# --- without ~/.config/hyprswap/config, a yomichi profile that owns paths isn't taken as the base ---
setup
rm -f "$HOME/.config/hyprswap/config"
printf '%s\n' 'name=yomichi' '.config/foot   $HYPRSWAP_HOME/foot' > "$T/profiles/yomichi"
check '[ "$(hyprswap status --base 2>/dev/null)" = home ]' "no config + pathful yomichi: base is home"

# --- check= lines gate the switch; stop= lines end the profile's apps; confirm clears the markers ---
setup
hyprswap switch failcheck --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "failing check= refuses the switch"
hyprswap check failcheck >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "hyprswap check reports the failing check"
check 'hyprswap check other >/dev/null 2>&1' "hyprswap check passes a good profile"
hyprswap switch apps --now >/dev/null 2>&1
bash -c "exec -a hyprswap-test-app-$$ sleep 300" & app=$!
sleep 0.2
hyprswap switch yomichi --now >/dev/null 2>&1
sleep 0.2
check '! kill -0 $app 2>/dev/null' "leaving a profile stops its stop= apps"
kill $app 2>/dev/null
hyprswap switch other --now >/dev/null 2>&1
hyprswap confirm
check '[ ! -e "$(S)/just-switched" ] && [ ! -e "$(S)/switched-at" ]' "confirm clears the switch markers"

# --- saved logins must stay with KWallet: no switch while another daemon (or nobody) serves them ---
setup
HYPRSWAP_SECRETS_OWNER=gnome-keyring-d hyprswap switch other --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "switch refused while gnome-keyring serves secrets"
HYPRSWAP_SECRETS_OWNER= hyprswap switch other --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "switch refused while nobody answers for secrets"
HYPRSWAP_SECRETS_OWNER= hyprswap secrets >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "hyprswap secrets reports a missing owner"
check 'hyprswap secrets >/dev/null 2>&1' "hyprswap secrets passes with ksecretd"
# Nobody answering usually means ksecretd exited with the last Hyprland and nothing asked for it since: the check
# starts the service (D-Bus activation) and judges whoever comes up. HYPRSWAP_SECRETS_STARTS stubs who that is.
HYPRSWAP_SECRETS_OWNER= HYPRSWAP_SECRETS_STARTS=ksecretd hyprswap switch other --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && [ "$(readlink "$HOME/.config/hypr")" != "$T/repo/hypr" ]' "switch goes ahead once starting the service brings up ksecretd"
check '[ "$(HYPRSWAP_SECRETS_OWNER= HYPRSWAP_SECRETS_STARTS=ksecretd hyprswap secrets 2>&1)" = "saved logins: ksecretd" ]' "hyprswap secrets starts ksecretd when nobody answers"
HYPRSWAP_SECRETS_OWNER= HYPRSWAP_SECRETS_STARTS=gnome-keyring-d hyprswap secrets >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "starting the service still refuses when gnome-keyring comes up"
out=$(HYPRSWAP_SECRETS_OWNER= HYPRSWAP_SECRETS_STARTS= hyprswap secrets 2>&1); rc=$?
check '[ $rc -ne 0 ] && [[ $out == *"nobody (not answering)"* ]]' "still refused when the start brings up nobody"
# Between two Hyprland runs ksecretd is gone (it exits with the compositor), so nobody answering is normal there.
setup
put_pending() { mkdir -p "$(S)"; printf '%s\n' "$1" > "$(S)/pending"; }
put_pending other; HYPRSWAP_SECRETS_OWNER= hyprswap apply-pending >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && [ "$(readlink "$HOME/.config/hypr")" != "$T/repo/hypr" ]' "apply-pending switches while nobody answers for secrets (between runs)"
setup
put_pending other; HYPRSWAP_SECRETS_OWNER= HYPRSWAP_SECRETS_STARTS=gnome-keyring-d hyprswap apply-pending >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ]' "apply-pending doesn't start the service between runs (no compositor for ksecretd)"
setup
put_pending other; HYPRSWAP_SECRETS_OWNER=gnome-keyring-d hyprswap apply-pending >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "apply-pending still refuses while gnome-keyring serves secrets"

# --- refusals change nothing ---
setup
hyprswap switch broken --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "missing requirement refused"
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "refused switch left hypr"
hyprswap switch missing --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "missing source refused"
check '[ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "missing source left hypr"
hyprswap switch nosuch --now >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "unknown profile refused"
unset HYPRSWAP_SESSION
hyprswap switch other >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ ! -e "$(S)/pending" ] && [ "$(hyprswap status --name)" = yomichi ]' "switch outside the loop is refused, never a silent logout"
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
  switch-other)   "$Y/bin/hyprswap" switch other ;;
  switch-yomichi) "$Y/bin/hyprswap" switch yomichi ;;
  crash)          exit 1 ;;
  logout)         exit 0 ;;
  quit)           exit 0 ;;
esac
exit 0
EOF
chmod +x "$T/bin/start-hyprland"
export T Y PATH="$T/bin:$PATH" HYPRSWAP_CRASH_WINDOW=30 HYPRSWAP_QUICK=0   # fake runs take no time; quick-exit tests set it
printf '%s\n' switch-other switch-yomichi logout > "$T/script"
"$Y/bin/hyprswap-session" >/dev/null 2>&1
check '[ "$(cat "$T/runs")" = 3 ]' "loop ran Hyprland three times"
check '[ "$(sed -n 2p "$T/hypr-seen")" = "$T/src/hypr" ]' "second run saw the other profile"
check '[ "$(sed -n 3p "$T/hypr-seen")" = "$T/repo/hypr" ]' "third run back on yomichi"
check '[ "$(hyprswap status --name)" = yomichi ]' "ended on yomichi"

setup
printf '%s\n' switch-other crash logout > "$T/script"
"$Y/bin/hyprswap-session" >/dev/null 2>&1
check '[ "$(cat "$T/runs")" = 3 ]' "crash after switch restarted Hyprland"
check '[ "$(sed -n 3p "$T/hypr-seen")" = "$T/repo/hypr" ]' "crash fell back to yomichi"
check '[ "$(hyprswap status --name)" = yomichi ]' "fallback recorded"

setup
printf '%s\n' logout > "$T/script"
"$Y/bin/hyprswap-session" >/dev/null 2>&1
check '[ "$(cat "$T/runs")" = 1 ]' "plain logout ends the loop"

# a clean exit right after a switch (the new profile's Hyprland quit at once) also goes back
setup
printf '%s\n' switch-other quit > "$T/script"
HYPRSWAP_QUICK=5 "$Y/bin/hyprswap-session" >/dev/null 2>&1
check '[ "$(sed -n 3p "$T/hypr-seen")" = "$T/repo/hypr" ] && [ "$(hyprswap status --name)" = yomichi ]' "quick clean exit after switch falls back"

# Hyprland dying at once over and over ends the loop instead of spinning
setup
printf '%s\n' quit quit quit quit quit > "$T/script"
HYPRSWAP_QUICK=5 "$Y/bin/hyprswap-session" >/dev/null 2>&1; rc=$?
check '[ "$(cat "$T/runs")" = 3 ] && [ $rc -ne 0 ]' "three quick exits give up with an error"

# A check= that hangs between two runs (no compositor there) times out, and Hyprland still starts
hang_profile() { printf '%s\n' 'check=sleep 600; true' '.config/foot   $HYPRSWAP_HOME/foot' > "$T/profiles/hang"; put_pending hang; }
setup; hang_profile; printf '%s\n' logout > "$T/script"
t0=$(date +%s); HYPRSWAP_CHECK_TIMEOUT=1 timeout 60 "$Y/bin/hyprswap-session" >/dev/null 2>&1; dt=$(( $(date +%s) - t0 ))
check '[ "$(cat "$T/runs" 2>/dev/null)" = 1 ] && [ $dt -lt 20 ]' "a hanging check= times out at apply-pending and Hyprland starts (${dt}s)"
check '[ "$(hyprswap status --name)" = yomichi ] && [ ! -e "$(S)/pending" ]' "the timed-out switch is dropped: still on the base"
t0=$(date +%s); HYPRSWAP_CHECK_TIMEOUT=1 timeout 60 "$Y/bin/hyprswap" check hang >/dev/null 2>&1; rc=$?; dt=$(( $(date +%s) - t0 ))
check '[ $rc -ne 0 ] && [ $dt -lt 20 ]' "hyprswap check gives up on a hanging check= (${dt}s)"
# and the loop's own timeout around every hyprswap call, should hyprswap itself hang
setup; hang_profile; printf '%s\n' logout > "$T/script"
t0=$(date +%s); HYPRSWAP_CHECK_TIMEOUT=600 HYPRSWAP_STEP_TIMEOUT=2 HYPRSWAP_STEP_KILL=1 timeout 60 "$Y/bin/hyprswap-session" >/dev/null 2>&1
dt=$(( $(date +%s) - t0 ))
check '[ "$(cat "$T/runs" 2>/dev/null)" = 1 ] && [ $dt -lt 30 ]' "the loop times out a hanging hyprswap call and Hyprland starts (${dt}s)"
check '[ "$(hyprswap status --name)" = yomichi ] && ! hyprswap status | grep -q UNFINISHED' "after the loop's timeout, still on the base"

# The base's own profile file is never validated on the way back (an unknown key there can't trap you elsewhere)
setup
hyprswap switch other --now >/dev/null 2>&1
echo 'colour=blue' >> "$T/profiles/yomichi"
hyprswap switch yomichi --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && [ "$(hyprswap status --name)" = yomichi ] && [ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "switching back to a base with an unknown key works"

# A config written with CRLF line ends still works (values are trimmed)
setup
printf 'base=yomichi\r\nsecrets=ksecretd  \r\n' > "$HOME/.config/hyprswap/config"
check '[ "$(hyprswap status --base 2>/dev/null)" = yomichi ]' "a CRLF config: base= is read without the \\r"
check 'hyprswap switch other --now >/dev/null 2>&1 && hyprswap switch yomichi --now >/dev/null 2>&1' "a CRLF config: switching (secrets gate included) works"

# hyprctl's exit reports failure: what counts is whether Hyprland still answers afterwards
fake_hyprctl() {  # fake_hyprctl <version's exit code>: dispatch always fails
  mkdir -p "$T/failbin"
  printf '#!/bin/sh\ncase $1 in version) exit %s ;; esac\nexit 1\n' "$1" > "$T/failbin/hyprctl"; chmod +x "$T/failbin/hyprctl"
}
setup; fake_hyprctl 0   # still alive: no pending left behind for the next logout
PATH="$T/failbin:$PATH" HYPRSWAP_SESSION=1 HYPRSWAP_NO_EXIT= hyprswap switch other >/dev/null 2>"$T/err"; rc=$?
check '[ $rc -ne 0 ] && [ ! -e "$(S)/pending" ] && grep -q "exit" "$T/err"' "exit failed and Hyprland still answers: pending removed, an error"
setup; fake_hyprctl 1   # gone anyway (the socket closed before the reply): the switch stays pending
PATH="$T/failbin:$PATH" HYPRSWAP_SESSION=1 HYPRSWAP_NO_EXIT= hyprswap switch other >/dev/null 2>&1
check '[ "$(cat "$(S)/pending" 2>/dev/null)" = other ]' "exit reported failure but Hyprland is gone: pending kept"

# a TERM during an atomic write leaves its temp file; the next locked run removes them
setup; mkdir -p "$(S)"; echo x > "$(S)/txn.Ab3xYz"; echo x > "$(S)/pending.Qw9rTu"; mkdir "$(S)/pending.dirAB"
hyprswap repair --quiet >/dev/null 2>&1
check '[ ! -e "$(S)/txn.Ab3xYz" ] && [ ! -e "$(S)/pending.Qw9rTu" ] && [ -d "$(S)/pending.dirAB" ]' "the next locked run removes leftover txn/pending temp files (files only)"

# The escape from a text console (README, Login): no compositor, no loop, hyprswap switch <base> --now still goes back
setup
hyprswap switch other --now >/dev/null 2>&1; : > "$SANDBOX_CALLS"
env -u HYPRSWAP_SESSION -u HYPRLAND_INSTANCE_SIGNATURE -u WAYLAND_DISPLAY HYPRSWAP_NO_EXIT= "$Y/bin/hyprswap" switch yomichi --now >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && [ "$(hyprswap status --name)" = yomichi ] && [ "$(readlink "$HOME/.config/hypr")" = "$T/repo/hypr" ]' "from a console with no compositor, switch <base> --now goes back"
check '! grep -q "^hyprctl" "$SANDBOX_CALLS"' "the console escape doesn't call hyprctl"

# hyprswap install passes its arguments on (install=other.install: the script sits in the profile's root, $T/profiles)
printf '#!/bin/sh\necho "args: $*"\n' > "$T/profiles/other.install"; chmod +x "$T/profiles/other.install"
check '[ "$(hyprswap install other --rebuild-qs)" = "args: --rebuild-qs" ]' "hyprswap install passes arguments to the install script"
# hyprswap sandbox: a throwaway home with the profile's links
mkdir -p "$T/sb"
hyprswap sandbox other "$T/sb"
check '[ "$(readlink "$T/sb/.config/hypr")" = "$T/src/hypr" ] && [ "$(readlink "$T/sb/.config/foot")" = "$T/src/foot" ]' "hyprswap sandbox links the profile's paths"
echo "hyprswap: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
