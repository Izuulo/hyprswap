#!/usr/bin/env bash
# Profiles that live in their desktops' repos: roots, sources, keys, install=, add/remove/which, the secrets gate.
# Runs in the sandbox (tests/lib/sandbox.sh): real home hidden and read-only, nothing live reachable.
set -uo pipefail
. "$(dirname "$0")/lib/sandbox.sh"
K=$SANDBOX_REPO
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $*"; }
check() { if eval "$1"; then ok; else bad "$2"; fi; }
hyprswap() { "$K/bin/hyprswap" "$@"; }

fresh() {  # a home with a base config, a desktop repo (git) holding a profile, and an empty profiles folder
  rm -rf "$T/home" "$T/desk" "$T/khome"
  mkdir -p "$T/home/.config/hyprswap/profiles" "$T/home/.local/state" "$T/desk/config/foot" "$T/desk/hyprswap" "$T/khome/extra"
  export HOME=$T/home XDG_STATE_HOME=$T/home/.local/state HYPRSWAP_HOME=$T/khome
  export HYPRSWAP_NO_SPLASH=1 HYPRSWAP_NO_EXIT=1 HYPRSWAP_NO_NOTIFY=1 HYPRSWAP_NO_CHECKS=1 HYPRSWAP_YES=1
  unset HYPRSWAP_PROFILES HYPRSWAP_SECRETS_OWNER
  printf 'base=home\n' > "$HOME/.config/hyprswap/config"
  echo 'font=x' > "$T/desk/config/foot/foot.ini"
  git -C "$T/desk" init -q
  cat > "$T/desk/hyprswap.profile" <<'EOF'
name=Desk
ready=^desk$
.config/foot   config/foot
.local/share/extra   $HYPRSWAP_HOME/extra
EOF
}
link_profile() { ln -s "$T/desk/hyprswap.profile" "$HOME/.config/hyprswap/profiles/${1:-desk}"; }

# --- roots and sources ---
fresh; link_profile
check '[ "$(hyprswap which desk | cut -f2)" = "$T/desk" ]' "root is the git toplevel of the linked file"
mkdir -p "$T/desk/hyprswap" "$T/elsewhere"; git -C "$T/elsewhere" init -q; cp "$T/desk/hyprswap.profile" "$T/desk/hyprswap/sub.profile"
ln -s "$T/desk/hyprswap/sub.profile" "$HOME/.config/hyprswap/profiles/sub"
check '[ "$(GIT_DIR=$T/elsewhere/.git GIT_WORK_TREE=$T/elsewhere hyprswap which sub | cut -f2)" = "$T/desk" ]' "the root ignores GIT_DIR/GIT_WORK_TREE from the environment"
rm "$HOME/.config/hyprswap/profiles/sub"
check 'hyprswap switch desk --now >/dev/null 2>&1' "a profile with a relative source switches"
check '[ "$(readlink "$HOME/.config/foot")" = "$T/desk/config/foot" ]' "relative source resolved against the root"
check '[ "$(readlink "$HOME/.local/share/extra")" = "$T/khome/extra" ]' "\$HYPRSWAP_HOME source expanded"
hyprswap switch home --now >/dev/null 2>&1
check '[ ! -e "$HOME/.config/foot" ] && [ ! -L "$HOME/.config/foot" ]' "back to the base"

refused() {  # refused <label> <profile body>: the switch is refused and nothing in the home changed
  local label=$1 before; fresh; printf '%s\n' "$2" > "$T/desk/hyprswap.profile"; link_profile
  before=$(cd "$HOME" && find . -path ./.local/state -prune -o -print | sort)
  hyprswap switch desk --now >/dev/null 2>&1 && { bad "not refused: $label"; return; }
  [ "$(cd "$HOME" && find . -path ./.local/state -prune -o -print | sort)" = "$before" ] && ok || bad "home changed: $label"
}
refused "a source climbing out of the root"   '.config/foot   ../outside'
refused "an absolute source"                  ".config/foot   $T/desk/config/foot"
refused "a \$HOME source"                     '.config/foot   $HOME/x'
refused "an unknown variable"                 '.config/foot   $YOMICHI/config/foot'
refused "a missing relative source"           '.config/foot   config/nope'
refused "an unknown key"                      $'nmae=typo\n.config/foot   config/foot'
fresh; ln -s /etc "$T/desk/config/escape"; printf '.config/foot   config/escape\n' > "$T/desk/hyprswap.profile"; link_profile
hyprswap switch desk --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a source that is a link out of the root"
out=$(hyprswap check desk 2>&1); check 'grep -q "outside the profile.s root" <<<"$out"' "the link out of the root is named as the reason"
fresh; printf '.config/foot   /etc\n' > "$T/desk/hyprswap.profile"; link_profile
out=$(hyprswap check desk 2>&1); check 'grep -q "must be relative to the profile.s root" <<<"$out"' "an absolute source is refused for its form"

# a relative source with .. that stays inside the root is fine; one that is a link out of the root is not
fresh; printf '.config/foot   config/../config/foot\n' > "$T/desk/hyprswap.profile"; link_profile
check 'hyprswap check desk >/dev/null 2>&1' "a .. source that stays inside the root is allowed"
fresh; ln -s "$T/khome/extra" "$T/desk/config/tokhome"; printf '.config/foot   config/tokhome\n' > "$T/desk/hyprswap.profile"; link_profile
check 'hyprswap check desk >/dev/null 2>&1' "a source linking into \$HYPRSWAP_HOME is allowed"
fresh; mkdir -p "$T/outside"; ln -s "$T/outside" "$T/desk/config/out"; printf '.config/foot   config/out\n' > "$T/desk/hyprswap.profile"; link_profile
hyprswap check desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a source linking to a folder beside the root"
fresh; mkdir -p "$T/outside"; printf '.config/foot   $HYPRSWAP_HOME/../outside\n' > "$T/desk/hyprswap.profile"; link_profile
hyprswap check desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a \$HYPRSWAP_HOME source climbing out of it"
fresh; printf 'foo-bar=1\n.config/foot   config/foot\n' > "$T/desk/hyprswap.profile"; link_profile
hyprswap check desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a key that isn't a plain word"

# which: the base without a profile file
fresh
check '[ "$(hyprswap which home)" = "$(printf "/dev/null\t-")" ]' "which of a base with no file prints /dev/null and -"

# unknown key names its line
fresh; printf 'name=Desk\nnmae=typo\n' > "$T/desk/hyprswap.profile"; link_profile
out=$(hyprswap check desk 2>&1); check 'grep -q "line 2: unknown key .nmae." <<<"$out"' "unknown key reported with its line"

# root= override, relative to the profile file
fresh; mkdir -p "$T/elsewhere"; mv "$T/desk/hyprswap.profile" "$T/elsewhere/desk.profile"
printf 'root=../desk\n.config/foot   config/foot\n' > "$T/elsewhere/desk.profile"
ln -s "$T/elsewhere/desk.profile" "$HOME/.config/hyprswap/profiles/desk"
check '[ "$(hyprswap which desk | cut -f2)" = "$T/desk" ]' "root= overrides the toplevel"
check 'hyprswap switch desk --now >/dev/null 2>&1 && [ "$(readlink "$HOME/.config/foot")" = "$T/desk/config/foot" ]' "root= sources resolve"
hyprswap switch home --now >/dev/null 2>&1

# a plain file (no repo): its root is its own folder
fresh; mkdir -p "$HOME/.config/hyprswap/profiles/../plainsrc"
printf '.config/foot   ../plainsrc\n' > "$HOME/.config/hyprswap/profiles/plain"
check '[ "$(hyprswap which plain | cut -f2)" = "$HOME/.config/hyprswap/profiles" ]' "a plain profile's root is its folder"
hyprswap switch plain --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "a plain profile can't reach outside its folder"

# a profile path overlapping any profile's root is refused
fresh; mkdir -p "$HOME/.config/deskrepo"; git -C "$HOME/.config/deskrepo" init -q; mkdir -p "$HOME/.config/deskrepo/x"
printf '.config/foot   x\n' > "$HOME/.config/deskrepo/hyprswap.profile"
ln -s "$HOME/.config/deskrepo/hyprswap.profile" "$HOME/.config/hyprswap/profiles/inner"
printf '.config/deskrepo/y   config/foot\n' > "$T/desk/hyprswap.profile"; link_profile
hyprswap switch desk --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a path inside another profile's root"
out=$(hyprswap check desk 2>&1); check 'grep -q "overlaps $HOME/.config/deskrepo" <<<"$out"' "the other profile's root is named as the reason"

# a profile path overlapping its own root is refused (the root is in the home here)
fresh; mkdir -p "$HOME/.config/own/sub"; git -C "$HOME/.config/own" init -q
printf '.config/own/x   sub\n' > "$HOME/.config/own/hyprswap.profile"
ln -s "$HOME/.config/own/hyprswap.profile" "$HOME/.config/hyprswap/profiles/own"
hyprswap check own >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a path inside its own root"

# install= runs from the root; a script outside the root is refused
fresh; printf '#!/bin/sh\npwd > "%s/ran"\n' "$T" > "$T/desk/get.sh"; chmod +x "$T/desk/get.sh"
printf 'install=get.sh\n.config/foot   config/foot\n' > "$T/desk/hyprswap.profile"; link_profile
check 'hyprswap install desk >/dev/null 2>&1 && [ "$(cat "$T/ran")" = "$T/desk" ]' "install= runs from the root"
printf 'install=../evil.sh\n' > "$T/desk/hyprswap.profile"
hyprswap install desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "install= outside the root refused"
printf '#!/bin/sh\ntouch "%s/evil-ran"\n' "$T" > "$T/evil.sh"; chmod +x "$T/evil.sh"; ln -s "$T/evil.sh" "$T/desk/link.sh"
printf 'install=link.sh\n' > "$T/desk/hyprswap.profile"
hyprswap install desk >/dev/null 2>&1; check '[ $? -ne 0 ] && [ ! -e "$T/evil-ran" ]' "install= that is a link out of the root refused"
printf 'install=/bin/true\n' > "$T/desk/hyprswap.profile"
hyprswap install desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "an absolute install= refused"

# check= runs from the root with HYPRSWAP_ROOT set
fresh; printf 'check=[ "$(pwd)" = "$HYPRSWAP_ROOT" ] && [ -f hyprswap.profile ]\n.config/foot   config/foot\n' > "$T/desk/hyprswap.profile"; link_profile
check 'HYPRSWAP_NO_CHECKS= hyprswap check desk >/dev/null 2>&1' "check= runs from the root"

# --- add / remove / list ---
fresh
check 'hyprswap add "$T/desk" >/dev/null 2>&1' "add a repo folder"
check '[ "$(readlink "$HOME/.config/hyprswap/profiles/desk")" = "$T/desk/hyprswap.profile" ]' "add links hyprswap.profile under the repo's name"
check '[ "$(hyprswap list --names | tr "\n" " ")" = "home desk " ]' "list --names: base first, then profiles"
hyprswap add "$T/desk" >/dev/null 2>&1; check '[ $? -ne 0 ]' "adding the same name twice refused"
check 'hyprswap add "$T/desk/hyprswap.profile" --as desk2 >/dev/null 2>&1 && [ -L "$HOME/.config/hyprswap/profiles/desk2" ]' "add a file under another name"
fresh; mkdir -p "$T/multi/hyprswap"; git -C "$T/multi" init -q; mkdir -p "$T/multi/a"
printf '.config/a   a\n' > "$T/multi/hyprswap/one.profile"; printf '.config/b   a\n' > "$T/multi/hyprswap/two.profile"
hyprswap add "$T/multi" >/dev/null 2>&1; check '[ $? -ne 0 ]' "a folder with several profiles needs a file"
check 'hyprswap add "$T/multi/hyprswap/two.profile" >/dev/null 2>&1 && [ -L "$HOME/.config/hyprswap/profiles/two" ]' "hyprswap/<n>.profile is added as <n>"
fresh; printf 'nmae=typo\n' > "$T/desk/hyprswap.profile"
hyprswap add "$T/desk" >/dev/null 2>&1; check '[ $? -ne 0 ] && [ ! -e "$HOME/.config/hyprswap/profiles/desk" ]' "add refuses an invalid profile"
fresh; hyprswap add "$T/desk" >/dev/null 2>&1; hyprswap switch desk --now >/dev/null 2>&1
hyprswap remove desk >/dev/null 2>&1; check '[ $? -ne 0 ] && [ -L "$HOME/.config/hyprswap/profiles/desk" ]' "remove refused while the profile is active"
hyprswap switch home --now >/dev/null 2>&1
out=$(hyprswap remove desk 2>&1); check '[ ! -e "$HOME/.config/hyprswap/profiles/desk" ] && [ ! -L "$HOME/.config/hyprswap/profiles/desk" ] && [ -f "$T/desk/hyprswap.profile" ]' "remove drops the link, keeps the file"
check 'grep -q "its file stays: $T/desk/hyprswap.profile" <<<"$out"' "remove says where the file stays"
fresh; printf 'name=x\n' > "$HOME/.config/hyprswap/profiles/plain"
hyprswap remove plain >/dev/null 2>&1; check '[ $? -ne 0 ] && [ -f "$HOME/.config/hyprswap/profiles/plain" ]' "remove never deletes a plain profile file"

# add checks the new profile against every root, its own included (the roots were read before the link existed)
fresh; mkdir -p "$HOME/.config/own/sub"; git -C "$HOME/.config/own" init -q
printf '.config/own/x   sub\n' > "$HOME/.config/own/hyprswap.profile"
out=$(hyprswap add "$HOME/.config/own" 2>&1); rc=$?
check '[ $rc -ne 0 ] && [ ! -e "$HOME/.config/hyprswap/profiles/own" ] && [ ! -L "$HOME/.config/hyprswap/profiles/own" ]' "add refuses a path inside the profile's own root, and leaves no link"
check 'grep -q "overlaps $HOME/.config/own" <<<"$out"' "add names the overlapped root"
fresh; mkdir -p "$HOME/.config/deskrepo/x"; git -C "$HOME/.config/deskrepo" init -q
printf '.config/foot   x\n' > "$HOME/.config/deskrepo/hyprswap.profile"; hyprswap add "$HOME/.config/deskrepo" --as inner >/dev/null 2>&1
printf '.config/deskrepo/y   config/foot\n' > "$T/desk/hyprswap.profile"
hyprswap add "$T/desk" >/dev/null 2>&1; check '[ $? -ne 0 ] && [ ! -L "$HOME/.config/hyprswap/profiles/desk" ]' "add refuses a path inside another profile's root"
check '[ -z "$(ls -A "$HOME/.config/hyprswap/profiles" | grep -v "^inner$")" ]' "a refused add leaves nothing (not even a temp link) in the profiles folder"

# add takes the lock: while another hyprswap run holds it, add waits, then gives up without linking anything
fresh; mkdir -p "$HOME/.local/state/hyprswap"
( exec 9>>"$HOME/.local/state/hyprswap/lock"; flock 9; sleep 4 ) & holder=$!; sleep 0.3
HYPRSWAP_LOCK_WAIT=1 hyprswap add "$T/desk" >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ ! -L "$HOME/.config/hyprswap/profiles/desk" ]' "add waits for the lock and links nothing without it"
kill $holder 2>/dev/null; wait $holder 2>/dev/null
# a new root may not make an existing profile's paths invalid
fresh; hyprswap add "$T/desk" >/dev/null 2>&1
mkdir -p "$HOME/.config/foot/newrepo/x"; printf '.local/share/newthing   x\n' > "$HOME/.config/foot/newrepo/hyprswap.profile"
out=$(hyprswap add "$HOME/.config/foot/newrepo" 2>&1); rc=$?
check '[ $rc -ne 0 ] && [ ! -L "$HOME/.config/hyprswap/profiles/newrepo" ]' "add refuses a root that would make another profile's path invalid"
check 'grep -q "desk" <<<"$out"' "the refusal names the profile it would break: $out"
check 'hyprswap check desk >/dev/null 2>&1' "the existing profile still passes"

# restore-backup checks a manifest's paths by their shape and hyprswap's own folders, not today's roots: a later profile
# whose root sits on a backed-up path doesn't make the last-resort tool refuse
fresh; hyprswap add "$T/desk" >/dev/null 2>&1; hyprswap init >/dev/null 2>&1
bk=$(ls "$HOME"/.local/state/hyprswap/backups/*-init.tar | head -1)
mkdir -p "$HOME/.config/foot/later"; printf 'name=Later\n' > "$HOME/.config/foot/later/hyprswap.profile"
ln -s "$HOME/.config/foot/later/hyprswap.profile" "$HOME/.config/hyprswap/profiles/later"   # by hand: add would refuse it
out=$(hyprswap restore-backup "$bk" --yes 2>&1); rc=$?
check '[ $rc -eq 0 ]' "restore-backup still works when a root now covers a backed-up path: $out"

# --- installed layout: make install PREFIX=~/.local, run from there ---
fresh; inst=$HOME/.local
make -s -C "$K" install PREFIX="$inst" >/dev/null 2>&1
check '[ -x "$inst/bin/hyprswap" ] && [ -f "$inst/lib/hyprswap/profiles.sh" ]' "make install copies hyprswap into PREFIX"
out=$("$inst/bin/hyprswap" add "$T/desk" 2>&1); rc=$?
check '[ $rc -eq 0 ]' "the installed hyprswap adds a profile with a .local/share path: $out"
out=$("$inst/bin/hyprswap" switch desk --now 2>&1); rc=$?
check '[ $rc -eq 0 ] && [ "$(readlink "$HOME/.local/share/extra")" = "$T/khome/extra" ]' "the installed hyprswap switches it: $out"
"$inst/bin/hyprswap" switch home --now >/dev/null 2>&1
printf '.local/share/hyprswap/switcher   config/foot\n' > "$T/desk/hyprswap.profile"
"$inst/bin/hyprswap" check desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "the installed hyprswap still refuses a path over its own files"
check '[ "$(grep "^S=" "$inst/share/hyprswap/session/user-session.sh")" = "S=\"$inst/bin/hyprswap-session\"" ]' "make install points the login hook at PREFIX/bin (quoted)"
check '! make -s -C "$K" install PREFIX="$T/a|b" >/dev/null 2>&1 && ! make -s -C "$K" install PREFIX="$T/a&b" >/dev/null 2>&1' "make install refuses a PREFIX with | or &"
fresh; inst=$T/with\ space; make -s -C "$K" install PREFIX="$inst" >/dev/null 2>&1
check 'sh -n "$inst/share/hyprswap/session/user-session.sh" && [ "$(sh -c ". /dev/stdin; echo \"\$S\"" <<<"$(grep "^S=" "$inst/share/hyprswap/session/user-session.sh")")" = "$inst/bin/hyprswap-session" ]' "a PREFIX with a space gives a working S= line"
# with no $HYPRSWAP_HOME, fetched sources default to ~/.local/share/hyprswap/sources (not next to the installed share files)
fresh; mkdir -p "$HOME/.local/share/hyprswap/sources/extra"
printf '.local/share/extra   $HYPRSWAP_HOME/extra\n' > "$T/desk/hyprswap.profile"; link_profile
env -u HYPRSWAP_HOME "$K/bin/hyprswap" switch desk --now >/dev/null 2>&1
check '[ "$(readlink "$HOME/.local/share/extra")" = "$HOME/.local/share/hyprswap/sources/extra" ]' "HYPRSWAP_HOME defaults to ~/.local/share/hyprswap/sources"

# list: the table shows each profile's root
fresh; hyprswap add "$T/desk" >/dev/null 2>&1
out=$(hyprswap list); check 'grep -q "desk .*Desk .*$T/desk" <<<"$out"' "list shows each profile's root"

# ls: name with its shell (shell= wins, else caelestia/noctalia from ready=/requires=), * = current
fresh; printf 'ready=^noctalia-bar-\n.config/foot   config/foot\n' > "$T/desk/hyprswap.profile"; link_profile
out=$(hyprswap ls); check '[ "$out" = "$(printf "* home\n  desk (noctalia)")" ]' "ls shows the shell from ready="
printf 'shell=quickshell\nready=^caelestia-\n.config/foot   config/foot\n' > "$T/desk/hyprswap.profile"
check 'grep -qx "  desk (quickshell)" <<<"$(hyprswap ls)"' "ls: shell= wins over ready="
printf '.config/foot   config/foot\n' > "$T/desk/hyprswap.profile"
check 'grep -qx "  desk" <<<"$(hyprswap ls)"' "ls: no shell, no brackets"
hyprswap ls extra >/dev/null 2>&1; check '[ $? -ne 0 ]' "ls takes no arguments"

# the example profile in this checkout is addable in place and passes its checks (the checkout is read-only here, which
# is fine: add only links it into the home)
fresh; out=$(hyprswap add "$K/examples/minimal" --as minimal 2>&1); rc=$?
check '[ $rc -eq 0 ] && [ "$(readlink "$HOME/.config/hyprswap/profiles/minimal")" = "$K/examples/minimal/hyprswap.profile" ]' "hyprswap add examples/minimal works in place: $out"
check '[ "$(hyprswap which minimal | cut -f2)" = "$K/examples/minimal" ]' "the example's root is its own folder (root=.), not the checkout"
check 'hyprswap check minimal >/dev/null 2>&1' "hyprswap check passes for the example profile"

# --- secrets gate: off unless the config names an owner ---
fresh; link_profile
check 'HYPRSWAP_NO_CHECKS= HYPRSWAP_SECRETS_OWNER=gnome-keyring-d hyprswap switch desk --now >/dev/null 2>&1' "no secrets= line: gnome-keyring doesn't block a switch"
hyprswap switch home --now >/dev/null 2>&1
check '[ "$(hyprswap secrets 2>&1)" = "saved-logins check: off (set secrets=<owner> in ~/.config/hyprswap/config to turn it on)" ]' "hyprswap secrets says the check is off"
check '[ -z "$(HYPRSWAP_SECRETS_OWNER=gnome-keyring-d hyprswap confirm 2>&1)" ]' "hyprswap confirm stays silent with the check off"
printf 'base=home\nsecrets=ksecretd\n' > "$HOME/.config/hyprswap/config"
HYPRSWAP_NO_CHECKS= HYPRSWAP_SECRETS_OWNER=gnome-keyring-d hyprswap switch desk --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "secrets=ksecretd: gnome-keyring blocks a switch"
check 'HYPRSWAP_NO_CHECKS= HYPRSWAP_SECRETS_OWNER=ksecretd hyprswap switch desk --now >/dev/null 2>&1' "secrets=ksecretd: ksecretd lets it through"
hyprswap switch home --now >/dev/null 2>&1
check '[ "$(HYPRSWAP_SECRETS_OWNER=ksecretd hyprswap secrets 2>&1)" = "saved logins: ksecretd" ]' "hyprswap secrets names the owner it found"
printf 'base=home\nsecrets=other-owner\n' > "$HOME/.config/hyprswap/config"
check 'HYPRSWAP_NO_CHECKS= HYPRSWAP_SECRETS_OWNER=other-owner hyprswap switch desk --now >/dev/null 2>&1' "secrets=other-owner: that owner lets a switch through"
hyprswap switch home --now >/dev/null 2>&1
HYPRSWAP_SECRETS_OWNER=x hyprswap secrets --fix >/dev/null 2>&1; check '[ $? -ne 0 ]' "secrets --fix only knows how to hand back to ksecretd"

echo "profiles: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
