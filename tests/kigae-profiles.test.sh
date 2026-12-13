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
kigae() { "$K/bin/kigae" "$@"; }

fresh() {  # a home with a base config, a desktop repo (git) holding a profile, and an empty profiles folder
  rm -rf "$T/home" "$T/desk" "$T/khome"
  mkdir -p "$T/home/.config/kigae/profiles" "$T/home/.local/state" "$T/desk/config/foot" "$T/desk/kigae" "$T/khome/extra"
  export HOME=$T/home XDG_STATE_HOME=$T/home/.local/state KIGAE_HOME=$T/khome
  export KIGAE_NO_SPLASH=1 KIGAE_NO_EXIT=1 KIGAE_NO_NOTIFY=1 KIGAE_NO_CHECKS=1 KIGAE_YES=1
  unset KIGAE_PROFILES KIGAE_SECRETS_OWNER
  printf 'base=home\n' > "$HOME/.config/kigae/config"
  echo 'font=x' > "$T/desk/config/foot/foot.ini"
  git -C "$T/desk" init -q
  cat > "$T/desk/kigae.profile" <<'EOF'
name=Desk
ready=^desk$
.config/foot   config/foot
.local/share/extra   $KIGAE_HOME/extra
EOF
}
link_profile() { ln -s "$T/desk/kigae.profile" "$HOME/.config/kigae/profiles/${1:-desk}"; }

# --- roots and sources ---
fresh; link_profile
check '[ "$(kigae which desk | cut -f2)" = "$T/desk" ]' "root is the git toplevel of the linked file"
check 'kigae switch desk --now >/dev/null 2>&1' "a profile with a relative source switches"
check '[ "$(readlink "$HOME/.config/foot")" = "$T/desk/config/foot" ]' "relative source resolved against the root"
check '[ "$(readlink "$HOME/.local/share/extra")" = "$T/khome/extra" ]' "\$KIGAE_HOME source expanded"
kigae switch home --now >/dev/null 2>&1
check '[ ! -e "$HOME/.config/foot" ] && [ ! -L "$HOME/.config/foot" ]' "back to the base"

refused() {  # refused <label> <profile body>: the switch is refused and nothing in the home changed
  local label=$1 before; fresh; printf '%s\n' "$2" > "$T/desk/kigae.profile"; link_profile
  before=$(cd "$HOME" && find . -path ./.local/state -prune -o -print | sort)
  kigae switch desk --now >/dev/null 2>&1 && { bad "not refused: $label"; return; }
  [ "$(cd "$HOME" && find . -path ./.local/state -prune -o -print | sort)" = "$before" ] && ok || bad "home changed: $label"
}
refused "a source climbing out of the root"   '.config/foot   ../outside'
refused "an absolute source"                  ".config/foot   $T/desk/config/foot"
refused "a \$HOME source"                     '.config/foot   $HOME/x'
refused "an unknown variable"                 '.config/foot   $YOMICHI/config/foot'
refused "a missing relative source"           '.config/foot   config/nope'
refused "an unknown key"                      $'nmae=typo\n.config/foot   config/foot'
fresh; ln -s /etc "$T/desk/config/escape"; printf '.config/foot   config/escape\n' > "$T/desk/kigae.profile"; link_profile
kigae switch desk --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a source that is a link out of the root"
out=$(kigae check desk 2>&1); check 'grep -q "outside the profile.s root" <<<"$out"' "the link out of the root is named as the reason"
fresh; printf '.config/foot   /etc\n' > "$T/desk/kigae.profile"; link_profile
out=$(kigae check desk 2>&1); check 'grep -q "must be relative to the profile.s root" <<<"$out"' "an absolute source is refused for its form"

# a relative source with .. that stays inside the root is fine; one that is a link out of the root is not
fresh; printf '.config/foot   config/../config/foot\n' > "$T/desk/kigae.profile"; link_profile
check 'kigae check desk >/dev/null 2>&1' "a .. source that stays inside the root is allowed"
fresh; ln -s "$T/khome/extra" "$T/desk/config/tokhome"; printf '.config/foot   config/tokhome\n' > "$T/desk/kigae.profile"; link_profile
check 'kigae check desk >/dev/null 2>&1' "a source linking into \$KIGAE_HOME is allowed"
fresh; mkdir -p "$T/outside"; ln -s "$T/outside" "$T/desk/config/out"; printf '.config/foot   config/out\n' > "$T/desk/kigae.profile"; link_profile
kigae check desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a source linking to a folder beside the root"
fresh; mkdir -p "$T/outside"; printf '.config/foot   $KIGAE_HOME/../outside\n' > "$T/desk/kigae.profile"; link_profile
kigae check desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a \$KIGAE_HOME source climbing out of it"
fresh; printf 'foo-bar=1\n.config/foot   config/foot\n' > "$T/desk/kigae.profile"; link_profile
kigae check desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a key that isn't a plain word"

# which: the base without a profile file
fresh
check '[ "$(kigae which home)" = "$(printf "/dev/null\t-")" ]' "which of a base with no file prints /dev/null and -"

# unknown key names its line
fresh; printf 'name=Desk\nnmae=typo\n' > "$T/desk/kigae.profile"; link_profile
out=$(kigae check desk 2>&1); check 'grep -q "line 2: unknown key .nmae." <<<"$out"' "unknown key reported with its line"

# root= override, relative to the profile file
fresh; mkdir -p "$T/elsewhere"; mv "$T/desk/kigae.profile" "$T/elsewhere/desk.profile"
printf 'root=../desk\n.config/foot   config/foot\n' > "$T/elsewhere/desk.profile"
ln -s "$T/elsewhere/desk.profile" "$HOME/.config/kigae/profiles/desk"
check '[ "$(kigae which desk | cut -f2)" = "$T/desk" ]' "root= overrides the toplevel"
check 'kigae switch desk --now >/dev/null 2>&1 && [ "$(readlink "$HOME/.config/foot")" = "$T/desk/config/foot" ]' "root= sources resolve"
kigae switch home --now >/dev/null 2>&1

# a plain file (no repo): its root is its own folder
fresh; mkdir -p "$HOME/.config/kigae/profiles/../plainsrc"
printf '.config/foot   ../plainsrc\n' > "$HOME/.config/kigae/profiles/plain"
check '[ "$(kigae which plain | cut -f2)" = "$HOME/.config/kigae/profiles" ]' "a plain profile's root is its folder"
kigae switch plain --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "a plain profile can't reach outside its folder"

# a profile path overlapping any profile's root is refused
fresh; mkdir -p "$HOME/.config/deskrepo"; git -C "$HOME/.config/deskrepo" init -q; mkdir -p "$HOME/.config/deskrepo/x"
printf '.config/foot   x\n' > "$HOME/.config/deskrepo/kigae.profile"
ln -s "$HOME/.config/deskrepo/kigae.profile" "$HOME/.config/kigae/profiles/inner"
printf '.config/deskrepo/y   config/foot\n' > "$T/desk/kigae.profile"; link_profile
kigae switch desk --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a path inside another profile's root"
out=$(kigae check desk 2>&1); check 'grep -q "overlaps $HOME/.config/deskrepo" <<<"$out"' "the other profile's root is named as the reason"

# a profile path overlapping its own root is refused (the root is in the home here)
fresh; mkdir -p "$HOME/.config/own/sub"; git -C "$HOME/.config/own" init -q
printf '.config/own/x   sub\n' > "$HOME/.config/own/kigae.profile"
ln -s "$HOME/.config/own/kigae.profile" "$HOME/.config/kigae/profiles/own"
kigae check own >/dev/null 2>&1; check '[ $? -ne 0 ]' "refused: a path inside its own root"

# install= runs from the root; a script outside the root is refused
fresh; printf '#!/bin/sh\npwd > "%s/ran"\n' "$T" > "$T/desk/get.sh"; chmod +x "$T/desk/get.sh"
printf 'install=get.sh\n.config/foot   config/foot\n' > "$T/desk/kigae.profile"; link_profile
check 'kigae install desk >/dev/null 2>&1 && [ "$(cat "$T/ran")" = "$T/desk" ]' "install= runs from the root"
printf 'install=../evil.sh\n' > "$T/desk/kigae.profile"
kigae install desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "install= outside the root refused"
printf '#!/bin/sh\ntouch "%s/evil-ran"\n' "$T" > "$T/evil.sh"; chmod +x "$T/evil.sh"; ln -s "$T/evil.sh" "$T/desk/link.sh"
printf 'install=link.sh\n' > "$T/desk/kigae.profile"
kigae install desk >/dev/null 2>&1; check '[ $? -ne 0 ] && [ ! -e "$T/evil-ran" ]' "install= that is a link out of the root refused"
printf 'install=/bin/true\n' > "$T/desk/kigae.profile"
kigae install desk >/dev/null 2>&1; check '[ $? -ne 0 ]' "an absolute install= refused"

# check= runs from the root with KIGAE_ROOT set
fresh; printf 'check=[ "$(pwd)" = "$KIGAE_ROOT" ] && [ -f kigae.profile ]\n.config/foot   config/foot\n' > "$T/desk/kigae.profile"; link_profile
check 'KIGAE_NO_CHECKS= kigae check desk >/dev/null 2>&1' "check= runs from the root"

# --- add / remove / list ---
fresh
check 'kigae add "$T/desk" >/dev/null 2>&1' "add a repo folder"
check '[ "$(readlink "$HOME/.config/kigae/profiles/desk")" = "$T/desk/kigae.profile" ]' "add links kigae.profile under the repo's name"
check '[ "$(kigae list --names | tr "\n" " ")" = "home desk " ]' "list --names: base first, then profiles"
kigae add "$T/desk" >/dev/null 2>&1; check '[ $? -ne 0 ]' "adding the same name twice refused"
check 'kigae add "$T/desk/kigae.profile" --as desk2 >/dev/null 2>&1 && [ -L "$HOME/.config/kigae/profiles/desk2" ]' "add a file under another name"
fresh; mkdir -p "$T/multi/kigae"; git -C "$T/multi" init -q; mkdir -p "$T/multi/a"
printf '.config/a   a\n' > "$T/multi/kigae/one.profile"; printf '.config/b   a\n' > "$T/multi/kigae/two.profile"
kigae add "$T/multi" >/dev/null 2>&1; check '[ $? -ne 0 ]' "a folder with several profiles needs a file"
check 'kigae add "$T/multi/kigae/two.profile" >/dev/null 2>&1 && [ -L "$HOME/.config/kigae/profiles/two" ]' "kigae/<n>.profile is added as <n>"
fresh; printf 'nmae=typo\n' > "$T/desk/kigae.profile"
kigae add "$T/desk" >/dev/null 2>&1; check '[ $? -ne 0 ] && [ ! -e "$HOME/.config/kigae/profiles/desk" ]' "add refuses an invalid profile"
fresh; kigae add "$T/desk" >/dev/null 2>&1; kigae switch desk --now >/dev/null 2>&1
kigae remove desk >/dev/null 2>&1; check '[ $? -ne 0 ] && [ -L "$HOME/.config/kigae/profiles/desk" ]' "remove refused while the profile is active"
kigae switch home --now >/dev/null 2>&1
out=$(kigae remove desk 2>&1); check '[ ! -e "$HOME/.config/kigae/profiles/desk" ] && [ ! -L "$HOME/.config/kigae/profiles/desk" ] && [ -f "$T/desk/kigae.profile" ]' "remove drops the link, keeps the file"
check 'grep -q "its file stays: $T/desk/kigae.profile" <<<"$out"' "remove says where the file stays"
fresh; printf 'name=x\n' > "$HOME/.config/kigae/profiles/plain"
kigae remove plain >/dev/null 2>&1; check '[ $? -ne 0 ] && [ -f "$HOME/.config/kigae/profiles/plain" ]' "remove never deletes a plain profile file"

# add checks the new profile against every root, its own included (the roots were read before the link existed)
fresh; mkdir -p "$HOME/.config/own/sub"; git -C "$HOME/.config/own" init -q
printf '.config/own/x   sub\n' > "$HOME/.config/own/kigae.profile"
out=$(kigae add "$HOME/.config/own" 2>&1); rc=$?
check '[ $rc -ne 0 ] && [ ! -e "$HOME/.config/kigae/profiles/own" ] && [ ! -L "$HOME/.config/kigae/profiles/own" ]' "add refuses a path inside the profile's own root, and leaves no link"
check 'grep -q "overlaps $HOME/.config/own" <<<"$out"' "add names the overlapped root"
fresh; mkdir -p "$HOME/.config/deskrepo/x"; git -C "$HOME/.config/deskrepo" init -q
printf '.config/foot   x\n' > "$HOME/.config/deskrepo/kigae.profile"; kigae add "$HOME/.config/deskrepo" --as inner >/dev/null 2>&1
printf '.config/deskrepo/y   config/foot\n' > "$T/desk/kigae.profile"
kigae add "$T/desk" >/dev/null 2>&1; check '[ $? -ne 0 ] && [ ! -L "$HOME/.config/kigae/profiles/desk" ]' "add refuses a path inside another profile's root"
check '[ -z "$(ls -A "$HOME/.config/kigae/profiles" | grep -v "^inner$")" ]' "a refused add leaves nothing (not even a temp link) in the profiles folder"

# list: the table shows each profile's root
fresh; kigae add "$T/desk" >/dev/null 2>&1
out=$(kigae list); check 'grep -q "desk .*Desk .*$T/desk" <<<"$out"' "list shows each profile's root"

# the example profile in this checkout is addable in place and passes its checks (the checkout is read-only here, which
# is fine: add only links it into the home)
fresh; out=$(kigae add "$K/examples/minimal" --as minimal 2>&1); rc=$?
check '[ $rc -eq 0 ] && [ "$(readlink "$HOME/.config/kigae/profiles/minimal")" = "$K/examples/minimal/kigae.profile" ]' "kigae add examples/minimal works in place: $out"
check '[ "$(kigae which minimal | cut -f2)" = "$K/examples/minimal" ]' "the example's root is its own folder (root=.), not the checkout"
check 'kigae check minimal >/dev/null 2>&1' "kigae check passes for the example profile"

# --- secrets gate: off unless the config names an owner ---
fresh; link_profile
check 'KIGAE_NO_CHECKS= KIGAE_SECRETS_OWNER=gnome-keyring-d kigae switch desk --now >/dev/null 2>&1' "no secrets= line: gnome-keyring doesn't block a switch"
kigae switch home --now >/dev/null 2>&1
check '[ "$(kigae secrets 2>&1)" = "saved-logins check: off (set secrets=<owner> in ~/.config/kigae/config to turn it on)" ]' "kigae secrets says the check is off"
check '[ -z "$(KIGAE_SECRETS_OWNER=gnome-keyring-d kigae confirm 2>&1)" ]' "kigae confirm stays silent with the check off"
printf 'base=home\nsecrets=ksecretd\n' > "$HOME/.config/kigae/config"
KIGAE_NO_CHECKS= KIGAE_SECRETS_OWNER=gnome-keyring-d kigae switch desk --now >/dev/null 2>&1; check '[ $? -ne 0 ]' "secrets=ksecretd: gnome-keyring blocks a switch"
check 'KIGAE_NO_CHECKS= KIGAE_SECRETS_OWNER=ksecretd kigae switch desk --now >/dev/null 2>&1' "secrets=ksecretd: ksecretd lets it through"
kigae switch home --now >/dev/null 2>&1
check '[ "$(KIGAE_SECRETS_OWNER=ksecretd kigae secrets 2>&1)" = "saved logins: ksecretd" ]' "kigae secrets names the owner it found"
printf 'base=home\nsecrets=other-owner\n' > "$HOME/.config/kigae/config"
check 'KIGAE_NO_CHECKS= KIGAE_SECRETS_OWNER=other-owner kigae switch desk --now >/dev/null 2>&1' "secrets=other-owner: that owner lets a switch through"
kigae switch home --now >/dev/null 2>&1
KIGAE_SECRETS_OWNER=x kigae secrets --fix >/dev/null 2>&1; check '[ $? -ne 0 ]' "secrets --fix only knows how to hand back to ksecretd"

echo "profiles: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
